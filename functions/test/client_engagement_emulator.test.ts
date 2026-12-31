import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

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
const requestId = (label: string) => `request-${label}`.padEnd(24, "0");

suite("Water, daily goals, streak and badges with Firestore transactions", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  let today = "";

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }, "client-engagement");
    auth = getAuth(app);
    db = getFirestore(app);
  });
  after(async () => { await deleteApp(app); });

  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/${project}/accounts`, { method: "DELETE" });
    assert.ok(reset.ok);
    await resetFirestoreEmulator(dbHost!, project);
    const dependencies = createFitnepDependencies(auth, db);
    api = createNotificationApp(dependencies);
    tokens = {};
    const users: [string, UserRole][] = [["ceo", "admin"], ["staff", "staff"], ["dietitian", "dietitian"],
      ["other-dietitian", "dietitian"], ["client", "client"], ["other-client", "client"]];
    for (const [uid, role] of users) {
      const email = `${uid}@fitnep.test`;
      await auth.createUser({ uid, email, password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await dependencies.accounts.provision(await auth.getUser(uid));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid,
          { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
        await db.doc(`customer_purchases/${uid}/purchases/active-package`).set({ is_active: true,
          purchased_at: Timestamp.fromMillis(Date.now() - 30 * dayMillis),
          expires_at: Timestamp.fromMillis(Date.now() + 30 * dayMillis) });
      }
      const signedIn = await fetch(
        `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
        { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ email, password: "Password!123", returnSecureToken: true }) });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await setSharing(true);
    today = nepalCalendarDate(Date.now());
  });

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const setSharing = (share_nutrition_records: boolean) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_nutrition_records }).expect(200);

  const water = (amount_ml: number, id: string, uid = "client", clientId = "client") => request(api)
    .post(`/clients/${clientId}/water-intake`).set(bearer(uid)).send({ amount_ml, request_id: requestId(id) });
  const undo = (entry_id: string, uid = "client") => request(api).post("/clients/client/water-intake/undo")
    .set(bearer(uid)).send({ entry_id });
  const entries = (date = today) => db.collection(`client_water_intake/client/days/${date}/entries`).get();

  // These records are private to the client, whatever they share. Badges are written by the server only, so
  // nobody can award one directly.
  it("keeps water, goals and badges to their own client", async () => {
    const saved = await water(250, "own").expect(201);
    for (const uid of ["other-client", "staff", "dietitian", "ceo"]) {
      await request(api).get("/clients/client/water-intake").set(bearer(uid)).expect(403);
      await request(api).get("/clients/client/engagement").set(bearer(uid)).expect(403);
      await water(250, "foreign", uid).expect(403);
      await undo("any-entry", uid).expect(403);
    }
    await request(api).get("/clients/client/engagement").expect(401);
    const base = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/`;
    for (const path of ["client_engagement/client", "client_engagement/client/badges/hydration_hero",
      `client_engagement/client/days/${today}`, "client_water_targets/client", "client_water_targets/client/history/1",
      `client_water_intake/client/days/${today}`, `client_water_intake/client/requests/${saved.body.data.entry.id}`]) {
      for (const uid of ["client", "dietitian", "staff", "ceo"]) {
        assert.equal((await fetch(base + path, { headers: bearer(uid) })).status, 403, `${uid} read ${path}`);
        assert.equal((await fetch(base + path, { method: "PATCH",
          headers: { ...bearer(uid), "Content-Type": "application/json" },
          body: JSON.stringify({ fields: { status: { stringValue: "earned" } } }) })).status, 403, `${uid} wrote ${path}`);
      }
    }
    // Recording needs the current privacy acceptance, like meals.
    await db.doc("privacy_acceptances/client").delete();
    await water(250, "no-privacy").expect(403);
    assert.equal((await entries()).size, 1);
  });
});
