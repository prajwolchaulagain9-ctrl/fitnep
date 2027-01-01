import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";

import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { AuditWriter, FirestoreAuditWriter } from "../src/audit";
import { FirebaseAuthVerifier } from "../src/auth";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { FirestorePackageRepository } from "../src/firestore_package_repository";
import { FirestorePurchaseRepository } from "../src/firestore_purchase_repository";
import { createNotificationApp } from "../src/http_app";
import { FirestorePackageService } from "../src/package_membership_service";
import { FirestorePlatformSessionService, platformSessionHeader } from "../src/platform_sessions";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestoreAccountService, FirestoreAuditStore } from "../src/account_service";

const projectId = "demo-fitnep";
const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const emulatorDescribe = authHost && firestoreHost ? describe : describe.skip;
const buildSha = "6f0c245a96be24dcc4e3247e46f5a6e4890b41f6";
const password = "SyntheticFitnep123!";

emulatorDescribe("Given verified sessions, when accounts interact with audit records, then the server controls session history", () => {
  let firebase: App;
  let auth: Auth;
  let firestore: Firestore;
  let audit: FirestoreAuditWriter;
  let api: ReturnType<typeof createNotificationApp>;
  let now: number;
  let accounts: FirestoreAccountService;

  function createApi(writer: AuditWriter = audit) {
    return createNotificationApp({
      accounts, audit: new FirestoreAuditStore(firestore),
      authVerifier: new FirebaseAuthVerifier(auth),
      notificationRepository: new FirestoreNotificationRepository(firestore),
      packageService: new FirestorePackageService(firestore),
      packageRepository: new FirestorePackageRepository(firestore),
      purchaseRepository: new FirestorePurchaseRepository(firestore),
      platformSessions: new FirestorePlatformSessionService(firestore, writer, 900, () => new Date(now)),
      auditWriter: writer,
      manualVerificationEnabled: false,
      health: { buildSha, checkReady: async () => { await firestore.doc("_runtime/health").get(); } },
    });
  }

  before(() => {
    assert(/^(127\.0\.0\.1|localhost):\d+$/.test(authHost!));
    assert(/^(127\.0\.0\.1|localhost):\d+$/.test(firestoreHost!));
    firebase = initializeApp({ projectId }, "day1-audit-session-tests");
    auth = getAuth(firebase);
    firestore = getFirestore(firebase);
    audit = new FirestoreAuditWriter(firestore);
    accounts = new FirestoreAccountService(firestore, auth);
  });

  beforeEach(async () => {
    const cleared = await Promise.all([
      fetch("http://" + authHost + "/emulator/v1/projects/" + projectId + "/accounts", { method: "DELETE" }),
      fetch("http://" + firestoreHost + "/emulator/v1/projects/" + projectId + "/databases/(default)/documents", { method: "DELETE" }),
    ]);
    assert(cleared.every(response => response.ok), "synthetic emulator state must be reset");
    for (const [uid, role] of [
      ["day1-client-a", "client"], ["day1-client-b", "client"],
      ["day1-admin", "admin"], ["day1-staff", "staff"],
      ["day1-admin-b", "admin"],
    ]) {
      await auth.createUser({ uid, email: uid + "@fitnep.test", password, emailVerified: true, displayName: uid });
      await auth.setCustomUserClaims(uid!, { role, role_version: 1 });
      await accounts.provision(await auth.getUser(uid!));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(firestore).recordForClient(uid!, {
          age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
        });
      }
    }
    now = Date.parse("2026-11-22T00:00:00Z");
    api = createApi();
  });

  after(async () => { await deleteApp(firebase); });

  async function signIn(uid = "day1-client-a") {
    const response = await fetch("http://" + authHost + "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=synthetic-key", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: uid + "@fitnep.test", password, returnSecureToken: true }),
    });
    assert.equal(response.status, 200);
    return (await response.json() as { idToken: string }).idToken;
  }

  async function start(uid = "day1-client-a", app = api) {
    const token = await signIn(uid);
    const response = await request(app).post("/sessions/start").set("Authorization", "Bearer " + token).send({}).expect(200);
    const sessionId: string = response.body.data.session_id;
    assert(/^[A-Za-z0-9_-]{43}$/.test(sessionId));
    return { token, sessionId, headers: { Authorization: "Bearer " + token, [platformSessionHeader]: sessionId } };
  }

  // A Firebase token alone is not a session. An ended session stays ended until a new sign-in, and the audit
  // log must never hold a token or session ID that could be reused.
  it("Given a verified session, when it starts and ends, then server audit data resists forgery and logout is final", async () => {
    await request(api).get("/healthz").expect(200);
    await request(api).post("/sessions/start").send({}).expect(401);
    const session = await start();
    await request(api).get("/packages").set("Authorization", "Bearer " + session.token).expect(401);
    await request(api).get("/packages").set(session.headers).expect(200);
    const initial = await firestore.collection("audit_events").where("action", "==", "session.started").get();
    assert.equal(initial.size, 1);
    const event = initial.docs[0]!.data();
    assert.equal(event.actor_id, "day1-client-a");
    assert.equal(event.actor_name, "day1-client-a");
    assert.equal(event.actor_role, "client");
    assert.equal(event.action, "session.started");
    assert(event.occurred_at instanceof Timestamp);
    assert(!JSON.stringify(event).includes(session.sessionId));
    assert(!JSON.stringify(event).includes(session.token));
    await request(api).post("/sessions/end").set(session.headers).send({}).expect(204);
    await request(api).post("/sessions/end").set(session.headers).send({}).expect(204);
    await request(api).get("/packages").set(session.headers).expect(401);
    await request(api).post("/sessions/start").set("Authorization", "Bearer " + session.token).send({}).expect(401);
    assert.equal((await firestore.collection("audit_events").where("action", "not-in", ["account.created", "auth.login"]).get()).size, 5);
    // Firebase auth_time has second precision; a fresh authentication must advance it.
    await new Promise(resolve => setTimeout(resolve, 1100));
    const fresh = await start();
    assert(fresh.sessionId !== session.sessionId);
    await request(api).get("/packages").set(fresh.headers).expect(200);
  });

  // Only real use keeps a session alive. Otherwise an unattended phone that refreshes by itself would stay
  // signed in for ever.
  it("Given an idle session, when polling, restart or API reconstruction occurs, then inactivity continues", async () => {
    const session = await start();
    const account = firestore.doc("users/day1-client-a");
    const projectedActivity = async () => ((await account.get()).get("last_activity_at") as Timestamp).toMillis();
    const startedAt = now;
    assert.equal(await projectedActivity(), startedAt);
    const first = await request(api).get("/sessions/me").set(session.headers).expect(200);
    const replay = await request(api).post("/sessions/start").set("Authorization", "Bearer " + session.token).send({}).expect(200);
    assert(replay.body.data.session_id === session.sessionId);
    assert.equal((await firestore.collection("audit_events").where("action", "not-in", ["account.created", "auth.login"]).get()).size, 1);
    now += 30_000;
    const throttled = await request(api).post("/sessions/activity").set(session.headers).send({}).expect(200);
    assert.equal(throttled.body.data.expires_at, first.body.data.expires_at);
    now += 60_000;
    api = createApi();
    const restored = await request(api).get("/sessions/me").set(session.headers).expect(200);
    assert.equal(restored.body.data.expires_at, first.body.data.expires_at);
    assert.equal(await projectedActivity(), startedAt);
    const renewed = await request(api).post("/sessions/activity").set(session.headers).send({}).expect(200);
    assert(Date.parse(renewed.body.data.expires_at) > Date.parse(first.body.data.expires_at));
    assert.equal(await projectedActivity(), now);
    const renewedAt = now;
    now = Date.parse(renewed.body.data.expires_at);
    await request(api).get("/sessions/me").set(session.headers).expect(401);
    await request(api).post("/sessions/activity").set(session.headers).send({}).expect(401);
    await request(api).post("/sessions/start").set("Authorization", "Bearer " + session.token).send({}).expect(401);
    assert.equal(await projectedActivity(), renewedAt);
  });

  // An audit log is only evidence while nobody, not even an admin, can write or change it.
  it("Given an app account, when it accesses audit or session documents through the SDK, then all reads and writes fail", async () => {
    const session = await start();
    const admin = await start("day1-admin");
    const events = await firestore.collection("audit_events").get();
    const eventId = events.docs[0]!.id;
    const original = events.docs[0]!.data();
    for (const token of [session.token, admin.token]) {
      const auditUrl = "http://" + firestoreHost + "/v1/projects/" + projectId +
        "/databases/(default)/documents/audit_events/" + eventId;
      const headers = { Authorization: "Bearer " + token, "Content-Type": "application/json" };
      for (const method of ["GET", "PATCH", "DELETE"]) {
        const response = await fetch(auditUrl, {
          method, headers,
          ...(method === "PATCH" ? { body: JSON.stringify({ fields: { action: { stringValue: "forged" } } }) } : {}),
        });
        assert.equal(response.status, 403);
      }
      const created = await fetch(auditUrl + "-forged", {
        method: "PATCH", headers, body: JSON.stringify({ fields: { actor_id: { stringValue: "forged" } } }),
      });
      assert.equal(created.status, 403);
      for (const collection of ["platform_sessions", "platform_auth_contexts", "platform_login_state",
        "workflow_outbox", "outbox_deliveries"]) {
        const response = await fetch("http://" + firestoreHost + "/v1/projects/" + projectId +
          "/databases/(default)/documents/" + collection + "/forged", {
          method: "PATCH", headers, body: JSON.stringify({ fields: { uid: { stringValue: "day1-admin" } } }),
        });
        assert.equal(response.status, 403);
      }
    }
    for (const method of ["post", "patch", "delete"] as const) {
      await request(api)[method]("/audit-events/" + eventId).set(admin.headers).send({ action: "forged" }).expect(404);
    }
    assert.deepEqual((await firestore.doc("audit_events/" + eventId).get()).data(), original);
  });
});
