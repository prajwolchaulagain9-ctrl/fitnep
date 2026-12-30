import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import request from "supertest";

import { createFitnepDependencies } from "../src/api_factory";
import { acceptCurrentPolicyForDemoClient } from "../src/demo_consent";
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
const path = "/clients/client/step-goal";

suite("A client's own daily step goal with Firestore transactions", () => {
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
  const history = async () => (await db.collection("client_step_goals/client/history").orderBy("effective_from").get())
    .docs.map(doc => [doc.id, doc.get("goal_steps")]);
  /** Runs one step at another time of the backend's clock. */
  async function at<T>(instant: number, run: () => Promise<T>): Promise<T> {
    const previous = Date.now;
    Date.now = () => instant;
    try { return await run(); } finally { Date.now = previous; }
  }

  it("has no goal at first, then sets and updates one from today, audited without the number", async () => {
    const today = nepalCalendarDate(Date.now());
    const first = await read().expect(200);
    assert.deepEqual(first.body.data, { today, goal_steps: null, effective_from: null, revision: 0 });
    assert.equal(first.headers["cache-control"], "no-store");
    for (const bad of [499, 50_001, 8000.5, "8000", null]) await save(bad, 0).expect(400);
    assert.deepEqual(await history(), []);

    const saved = { today, goal_steps: 8000, effective_from: today, revision: 1 };
    assert.deepEqual((await save(8000, 0).expect(200)).body.data, saved);
    assert.deepEqual((await read().expect(200)).body.data, saved);
    assert.deepEqual((await save(9500, 1).expect(200)).body.data, { ...saved, goal_steps: 9500, revision: 2 });
    // The day keeps its last goal.
    assert.deepEqual(await history(), [[today, 9500]]);

    const events = (await db.collection("audit_events").get()).docs.map(event => event.data())
      .filter(event => event.target_id === "client/step-goal");
    assert.deepEqual(events.filter(event => event.action === "step_goal.updated")
      .map(event => [event.actor_id, event.revision]).sort(), [["client", 1], ["client", 2]]);
    assert.equal(events.filter(event => event.action === "health.read").length, 2);
    // Exact identifiers and revision only.
    for (const event of events) {
      assert(!Object.values(event).some(value => [8000, 9500, "8000", "9500"].includes(value as never)));
      assert.equal("goal_steps" in event, false);
    }
  });

  it("refuses an older change but accepts the same save sent again", async () => {
    await save(8000, 0).expect(200);
    assert.equal((await save(8000, 0).expect(200)).body.data.revision, 1);
    assert.equal((await save(6000, 0).expect(409)).body.code, "goal-changed");
    assert.equal((await read().expect(200)).body.data.goal_steps, 8000);

    const results = await Promise.all([save(7000, 1), save(9000, 1)]);
    assert.deepEqual(results.map(result => result.status).sort(), [200, 409]);
    assert.equal((await read().expect(200)).body.data.revision, 2);
  });

  it("keeps the goal of earlier Nepal days across midnight", async context => {
    // Ten days back, so moving the clock forward never outlives the sign-in tokens.
    const today = nepalCalendarDate(Date.now() - 10 * dayMillis);
    // 18:15 UTC is midnight in Nepal; the UTC date does not change there.
    const midnight = Date.parse(`${today}T18:15:00.000Z`);
    const dateAt = (days: number) => nepalCalendarDate(midnight - 1 + days * dayMillis);
    context.diagnostic(`Nepal midnight after ${today}`);

    const late = await at(midnight - 1, async () => (await save(8000, 0).expect(200)).body.data);
    assert.deepEqual([late.today, late.effective_from], [dateAt(0), dateAt(0)]);
    // One millisecond later it is a new day with the same goal, still from yesterday.
    const next = await at(midnight, async () => (await read().expect(200)).body.data);
    assert.deepEqual([next.today, next.goal_steps, next.effective_from], [dateAt(1), 8000, dateAt(0)]);
    await at(midnight, () => save(10_000, 1).expect(200));
    await at(midnight + 3 * dayMillis, () => save(6000, 2).expect(200));
    await at(midnight + 3 * dayMillis + 1000, () => save(6500, 3).expect(200));
    assert.deepEqual(await history(), [[dateAt(0), 8000], [dateAt(1), 10_000], [dateAt(4), 6500]]);

    // How a weekly summary can find the goal of any day, days without a change included.
    const goalOn = async (date: string) => (await db.collection("client_step_goals/client/history")
      .where("effective_from", "<=", date).orderBy("effective_from", "desc").limit(1).get()).docs[0]?.get("goal_steps");
    assert.deepEqual(await Promise.all([-1, 0, 1, 2, 3, 4, 5].map(days => goalOn(dateAt(days)))),
      [undefined, 8000, 10_000, 10_000, 10_000, 6500, 6500]);
  });

  it("belongs to its client alone, also while activity is shared", async () => {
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

  it("needs no activity sharing, but the current privacy acceptance and an active account", async () => {
    // Sharing was never enabled, then is switched on and off again.
    await save(8000, 0).expect(200);
    await shareActivity(true);
    await shareActivity(false);
    await save(9000, 1).expect(200);
    assert.equal((await read().expect(200)).body.data.goal_steps, 9000);
    // The old activity upload is closed, whatever is shared (US47 Unit 2A).
    await request(api).post("/clients/client/records/activity-data").set(bearer("client"))
      .send({ steps: 100, active_minutes: 1 }).expect(410);

    await db.doc("privacy_acceptances/client").delete();
    await save(7000, 2).expect(403);
    await db.doc("users/client").update({ account_status: "inactive" });
    await read().expect(403);
    await save(7000, 2).expect(403);
    assert.equal((await db.doc("client_step_goals/client").get()).get("goal_steps"), 9000);
  });

  it("refuses an older policy version until it is accepted again, as the demo restart does for its clients", async () => {
    for (const uid of ["client", "other-client"]) {
      await db.doc(`privacy_acceptances/${uid}`).update({ policy_version: "2" });
    }
    // Reading still works, so the app shows the goal card and only saving fails.
    await read().expect(200);
    await save(6000, 0).expect(403);

    await acceptCurrentPolicyForDemoClient(db, "client");
    assert.equal((await save(6000, 0).expect(200)).body.data.goal_steps, 6000);
    // It renews that client only, and gives no access to anyone else's goal.
    const others = "/clients/other-client/step-goal";
    await save(6000, 0, "other-client", others).expect(403);
    await read("client", others).expect(403);
    await save(6000, 0, "client", others).expect(403);
  });
});
