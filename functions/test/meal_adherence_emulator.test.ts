import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { getAuth, Auth } from "firebase-admin/auth";
import { initializeApp, deleteApp, App } from "firebase-admin/app";
import { getFirestore, Firestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { FirestoreAccountService } from "../src/account_service";
import { createFitnepDependencies } from "../src/api_factory";
import { UserRole } from "../src/domain";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate } from "../src/nepal_time";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
const dayMillis = 86_400_000;

suite("Given meal adherence flags, when staff refresh their list, then only unresolved flags within scope appear", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  let today = "";

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project });
    auth = getAuth(app);
    db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  after(async () => {
    await deleteApp(app);
  });

  beforeEach(async () => {
    const reset = await fetch(
      `http://${authHost}/emulator/v1/projects/${project}/accounts`,
      { method: "DELETE" },
    );
    assert.ok(reset.ok, `Could not clear Auth emulator: ${reset.status}`);
    await resetFirestoreEmulator(dbHost!, project);
    tokens = {};
    const users: [string, UserRole][] = [
      ["ceo", "admin"],
      ["staff", "staff"],
      ["dietitian", "dietitian"],
      ["other-dietitian", "dietitian"],
      ["client", "client"],
      ["other-client", "client"],
    ];
    for (const [uid, role] of users) {
      await auth.createUser({
        uid,
        email: uid + "@fitnep.test",
        password: "Password!123",
        emailVerified: true,
      });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
          age: 21,
          privacy_policy_accepted: true,
          privacy_policy_version: privacyPolicyVersion,
        });
      }
      const signedIn = await fetch(
        "http://" + authHost +
          "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo",
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            email: uid + "@fitnep.test",
            password: "Password!123",
            returnSecureToken: true,
          }),
        },
      );
      tokens[uid] = ((await signedIn.json()) as { idToken: string }).idToken;
    }
    await activatePackage("client");
    await activatePackage("other-client");
    await assignClient("client", "dietitian", ["staff"]);
    today = nepalCalendarDate(Date.now());
  });

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });

  // Regression protection: flags are built from shared health data, so each one follows the client's consent
  // and the current assignment, and disappears once the client acted.
  it("Given assigned clients, when staff reload flags after logging or access changes, then each visible unresolved flag appears once", async () => {
    const flags = async () => (await request(api).get("/staff/client-flags").set(bearer("staff"))
      .expect(200)).body.data.clients;
    await request(api).get("/staff/client-flags").set(bearer("client")).expect(403);
    await setSharing({ share_meal_adherence: true, share_nutrition_records: true,
      share_activity_data: true, share_support_chat: true });
    const old = Timestamp.fromMillis(Date.now() - 10 * dayMillis);
    await db.doc("users/client").update({ created_at: old, last_activity_at: old });
    await db.doc("settings/client_flags").set({ inactive_days: 10, meal_days: 2 });
    const initial = await flags();
    assert.equal(initial.length, 1);
    assert.deepEqual(await flags(), initial);
    assert.equal(initial[0].days_inactive, 10);
    assert.equal(initial[0].missing_meals, true);
    assert.equal(initial[0].overdue_weight, true);
    assert.equal(initial[0].can_chat, true);
    await assignClient("other-client", "dietitian", ["staff"]);
    await db.doc("privacy_preferences/other-client").set({ share_activity_data: true });
    await db.doc("users/other-client").update({ last_activity_at: Timestamp.fromMillis(Date.now() - 14 * dayMillis) });
    assert.deepEqual((await flags()).map((row: { days_inactive: number }) => row.days_inactive), [14, 10]);
    await assignClient("other-client", "dietitian", []);
    await setSharing({ meal_adherence_excluded_member_ids: ["staff"], share_support_chat: false });
    assert.equal((await flags())[0].missing_meals, false);
    assert.equal((await flags())[0].can_chat, false);
    await setSharing({ meal_adherence_excluded_member_ids: [] });
    await db.doc(`client_meal_logs/client/days/${today}/plans/p:1`).set({
      client_id: "client", scheduled_date: today, statuses: { lunch: "logged" },
    });
    assert.equal((await flags())[0].missing_meals, false);
    await db.doc(`clients/client/weight_records/${today}`).set({ measurement_date: today, weight_kg: 60 });
    await db.doc("users/client").update({ last_activity_at: Timestamp.now() });
    assert.deepEqual(await flags(), []);
    await db.doc("users/client").update({ last_activity_at: old });
    await assignClient("client", "dietitian", []);
    assert.deepEqual(await flags(), []);
  });

  async function activatePackage(clientId: string) {
    await db
      .collection("customer_purchases")
      .doc(clientId)
      .collection("purchases")
      .doc("active-package")
      .set({
        is_active: true,
        purchased_at: Timestamp.fromMillis(Date.now() - 86_400_000),
        expires_at: Timestamp.fromMillis(Date.now() + 86_400_000),
      });
  }

  async function assignClient(
    clientId: string,
    dietitianId: string | null,
    staffIds: string[],
  ) {
    await request(api)
      .put(`/admin/clients/${clientId}/assignment`)
      .set(bearer("ceo"))
      .send({ dietitian_id: dietitianId, staff_ids: staffIds })
      .expect(200);
  }

  async function setSharing(fields: Record<string, unknown>) {
    await request(api)
      .patch("/privacy/preferences")
      .set(bearer("client"))
      .send(fields)
      .expect(200);
  }
});
