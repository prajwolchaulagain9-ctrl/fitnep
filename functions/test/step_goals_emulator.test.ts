import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore } from "firebase-admin/firestore";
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
const path = "/clients/client/step-goal";

suite("Given a private step goal, when activity sharing changes, then only the owner retains access", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }, "step-goals");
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
      ["client", "client"], ["other-client", "client"]];
    for (const [uid, role] of users) {
      const email = `${uid}@fitnep.test`;
      await auth.createUser({ uid, email, password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await dependencies.accounts.provision(await auth.getUser(uid));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid,
          { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
      }
      const signedIn = await fetch(
        `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
        { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ email, password: "Password!123", returnSecureToken: true }) });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
  });

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const read = (uid = "client", target = path) => request(api).get(target).set(bearer(uid));
  const save = (goal_steps: unknown, revision: number, uid = "client", target = path) =>
    request(api).put(target).set(bearer(uid)).send({ goal_steps, revision } as object);
  const shareActivity = (share_activity_data: boolean) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_activity_data }).expect(200);

  // Sharing activity shares the steps, never the goal: that is private even from the care team.
  it("Given shared activity, when another account requests step goals, then only the client has access", async () => {
    await save(8000, 0).expect(200);
    for (const shared of [true, false]) {
      await shareActivity(shared);
      for (const uid of ["other-client", "dietitian", "staff", "ceo"]) {
        await read(uid).expect(403);
        await save(1000, 1, uid).expect(403);
      }
    }
    await request(api).get(path).expect(401);
    await request(api).put(path).send({ goal_steps: 1000, revision: 1 }).expect(401);
    // Another client's own goal is separate.
    await save(3000, 0, "other-client", "/clients/other-client/step-goal").expect(200);
    await read("client", "/clients/other-client/step-goal").expect(403);
    assert.equal((await read().expect(200)).body.data.goal_steps, 8000);

    const base = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/client_step_goals/client`;
    const today = nepalCalendarDate(Date.now());
    for (const url of [base, `${base}/history/${today}`]) {
      for (const uid of ["client", "other-client", "dietitian", "staff", "ceo"]) {
        assert.equal((await fetch(url, { headers: bearer(uid) })).status, 403);
        assert.equal((await fetch(url, { method: "PATCH", headers: { ...bearer(uid), "Content-Type": "application/json" },
          body: JSON.stringify({ fields: { goal_steps: { integerValue: "1" } } }) })).status, 403);
      }
    }
  });
});
