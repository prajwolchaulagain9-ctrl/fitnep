import assert from "node:assert/strict";
import { it } from "node:test";
import { Auth } from "firebase-admin/auth";
import { FieldValue, Firestore } from "firebase-admin/firestore";
import { BrevoMailer } from "../src/brevo_mailer";
import { GooglePasswordService } from "../src/google_password_service";
import { AuthenticatedUser } from "../src/domain";

function fixture() {
  let now = 1_800_000_000_000;
  let claims: Record<string, unknown> = {};
  let providers = [{ providerId: "google.com" }];
  let password = "";
  let installs = 0;
  let revocations = 0;
  let deliveryFails = false;
  const mails: string[] = [];
  let stored: Record<string, unknown> | undefined;
  const reference = {
    get: async () => ({ data: () => stored && { ...stored } }),
    update: async (changes: Record<string, unknown>) => {
      for (const [key, value] of Object.entries(changes)) {
        if (value instanceof FieldValue && value.isEqual(FieldValue.delete())) delete stored![key];
        else stored![key] = value;
      }
    },
  };
  const db = { collection: () => ({ doc: () => reference }),
    runTransaction: async (action: (transaction: unknown) => unknown) => action({
      get: async () => reference.get(), set: (_reference: unknown, data: Record<string, unknown>) => { stored = { ...data }; },
    }),
  } as unknown as Firestore;
  const auth = {
    getUser: async () => ({ uid: "google-client", email: "client@fitnep.test", emailVerified: true, disabled: false,
      providerData: [...providers], customClaims: { ...claims } }),
    updateUser: async (_uid: string, changes: { password: string }) => { password = changes.password; installs++; providers = [{ providerId: "google.com" }, { providerId: "password" }]; },
    setCustomUserClaims: async (_uid: string, value: Record<string, unknown>) => { claims = { ...value }; },
    revokeRefreshTokens: async () => { revocations++; },
  } as unknown as Auth;
  const mailer = new BrevoMailer({ BREVO_API_KEY: "synthetic-key", BREVO_SENDER_EMAIL: "sender@fitnep.test" }, async (_url, options) => {
    const body = JSON.parse(options!.body as string);
    mails.push(body.textContent);
    return deliveryFails ? new Response("{}", { status: 503 })
      : new Response(JSON.stringify({ messageId: "synthetic-message" }), { status: 201 });
  });
  const actor: AuthenticatedUser = { uid: "google-client", role: "client", email: "client@fitnep.test", emailVerified: true,
    signInProvider: "google.com", authTime: now / 1000 };
  return { service: new GooglePasswordService(auth, db, mailer, "synthetic-secret".repeat(4), () => now), actor,
    state: () => ({ stored, claims, password, installs, revocations, mails }),
    setExistingPassword: () => { providers.push({ providerId: "password" }); password = "ExistingPassword!123"; },
    failDelivery: (value: boolean) => { deliveryFails = value; },
    advance: (milliseconds: number) => { now += milliseconds; actor.authTime = now / 1000; },
  };
}

// A temporary password travels by e-mail, so it expires after a day and must be replaced by a different one.
// An expired one cannot set a password until a new one was requested.
it("Given a temporary password, when access is requested, then recent email login, replacement and bounded expiry are required", async () => {
  const test = fixture();
  await test.service.send(test.actor);
  const emailActor = { ...test.actor, signInProvider: "password", passwordAuthenticatedAt: test.actor.authTime, googleTemporaryPassword: true };
  await assert.rejects(test.service.change(emailActor, test.state().password));
  await assert.rejects(test.service.change({ ...test.actor, signInProvider: "custom" }, "NewPassword!123"));
  await test.service.change(emailActor, "NewPassword!123");
  assert.equal(test.state().password, "NewPassword!123");
  assert.equal(test.state().claims.googlePasswordSetupId, undefined);
  assert.equal(test.state().revocations, 1);
  assert.equal(test.state().stored!.status, "completed");
  const expired = fixture();
  await expired.service.send(expired.actor);
  expired.advance(86_400_001);
  await assert.rejects(expired.service.change({ ...expired.actor, signInProvider: "password", passwordAuthenticatedAt: expired.actor.authTime, googleTemporaryPassword: true }, "NewPassword!123"));
  const oldPassword = expired.state().password;
  await expired.service.send(expired.actor);
  assert.equal(expired.state().password, oldPassword);
  await expired.service.change({ ...expired.actor, googleTemporaryPassword: true }, "RecoveredPassword!123");
  assert.equal(expired.state().password, "RecoveredPassword!123");
});
