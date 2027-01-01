import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { createFitnepDependencies } from "../src/api_factory";
import { FirestoreAuditWriter } from "../src/audit";
import { UserRole } from "../src/domain";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate } from "../src/nepal_time";
import { deletionSessionHeader, FirestorePlatformSessionService } from "../src/platform_sessions";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
const dayMillis = 86_400_000;
const path = "/clients/client/activity-days";
const phone = "phone-aaaa";
const careTeam = ["dietitian", "staff"];

suite("Given a client step history, when activity is saved, shared or deleted, then ownership and consent govern access", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }, "activity-days");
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
    const users: [string, UserRole][] = [["ceo", "admin"], ["staff", "staff"], ["other-staff", "staff"],
      ["dietitian", "dietitian"], ["other-dietitian", "dietitian"], ["client", "client"], ["other-client", "client"]];
    for (const [uid, role] of users) {
      const email = `${uid}@fitnep.test`;
      await auth.createUser({ uid, email, password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await dependencies.accounts.provision(await auth.getUser(uid));
      if (role === "client") await accept(uid);
      await signIn(uid);
    }
    await assign("dietitian", ["staff", "ceo"]);
  });

  async function signIn(uid: string) {
    const signedIn = await fetch(
      `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
      { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: `${uid}@fitnep.test`, password: "Password!123", returnSecureToken: true }) });
    tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
  }
  const accept = (uid: string) => new FirestorePrivacyAcceptanceStore(db).recordForClient(uid,
    { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const assign = (dietitian_id: string, staff_ids: string[]) => request(api)
    .put("/admin/clients/client/assignment").set(bearer("ceo")).send({ dietitian_id, staff_ids }).expect(200);
  const share = (share_activity_data: boolean) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_activity_data }).expect(200);
  /** The Nepal date `back` days ago. */
  const ago = (back: number) => nepalCalendarDate(Date.now() - back * dayMillis);
  const reading = (date: string, steps: unknown, observed = Date.now()) =>
    ({ date, steps, observed_at: new Date(observed).toISOString() });
  const save = (days: unknown[], uid = "client", installation_id = phone, target = path) =>
    request(api).put(target).set(bearer(uid)).send({ installation_id, days });
  const read = (uid = "client", from = ago(2), to = ago(0), target = path) =>
    request(api).get(target).query({ from, to }).set(bearer(uid));
  const remove = (uid = "client", target = path) => request(api).delete(target).set(bearer(uid));
  const steps = async (from = ago(2), to = ago(0)) => ((await read("client", from, to).expect(200)).body.data.days as
    { steps: number | null }[]).map(day => day.steps);
  const statuses = (response: { body: { data: { days: { status: string }[] } } }) =>
    response.body.data.days.map(day => day.status);
  const documents = async (uid = "client") => (await db.collection(`client_activity_days/${uid}/days`).get()).docs;
  const audits = async (action: string) => (await db.collection("audit_events").where("action", "==", action).get())
    .docs.map(event => event.data());

  // Saving is the client's own record and does not depend on sharing. A real 0 and a missing day (null) are
  // different answers.
  it("Given sharing is off, when activity is saved, then each Nepal day has one total and missing days are null", async () => {
    const saved = await save([reading(ago(2), 7420), reading(ago(0), 0)]).expect(200);
    assert.equal(saved.headers["cache-control"], "no-store");
    assert.deepEqual(saved.body.data, { today: ago(0), days: [
      { date: ago(2), steps: 7420, in_progress: false, complete: true, status: "saved" },
      { date: ago(0), steps: 0, in_progress: true, complete: false, status: "saved" }] });
    const own = await read().expect(200);
    assert.equal(own.headers["cache-control"], "no-store");
    // Exactly these fields: no installation, source, revision or reading time.
    assert.deepEqual(own.body.data, { today: ago(0), from: ago(2), to: ago(0), days: [
      { date: ago(2), steps: 7420, in_progress: false, complete: true },
      { date: ago(1), steps: null, in_progress: false, complete: false },
      { date: ago(0), steps: 0, in_progress: true, complete: false }] });

    const [stored] = await documents();
    assert.equal(stored!.id, ago(2));
    assert.deepEqual(Object.keys(stored!.data()).sort(), ["client_id", "date", "generation", "observed_at", "readings",
      "revision", "source", "steps", "updated_at"]);
    assert(stored!.get("observed_at") instanceof Timestamp);
    assert(stored!.get("updated_at") instanceof Timestamp);
    assert.equal((await db.collection("client_records/client/activity-data").get()).size, 0);
  });

  // Sharing opens the history to the assigned care team only. Admins are refused even when they are on that
  // team.
  it("Given activity history, when the care team requests access, then only assigned staff and dietitians can read shared data", async () => {
    await save([reading(ago(1), 7420)]).expect(200);
    for (const uid of [...careTeam, "ceo", "other-staff", "other-dietitian", "other-client"]) await read(uid).expect(403);
    assert.equal((await read("dietitian").expect(403)).body.code, "activity-sharing-required");

    await share(true);
    for (const uid of careTeam) {
      const seen = await read(uid).expect(200);
      assert.equal(seen.headers["cache-control"], "no-store");
      // Sharing shows the history from before it was turned on.
      assert.deepEqual(seen.body.data, (await read().expect(200)).body.data);
    }
    // The admin is on this care team, and still refused without learning why.
    for (const uid of ["ceo", "other-staff", "other-dietitian", "other-client"]) {
      assert.equal((await read(uid).expect(403)).body.code, "permission-denied");
    }
    for (const uid of ["dietitian", "staff", "ceo", "other-client"]) {
      await save([reading(ago(1), 1, Date.now())], uid).expect(403);
      await remove(uid).expect(403);
    }
    await request(api).get(path).expect(401);
    await request(api).put(path).send({}).expect(401);
    await request(api).delete(path).expect(401);

    // Withdrawal applies to the very next read, and keeps the history and uploads.
    await share(false);
    for (const uid of careTeam) assert.equal((await read(uid).expect(403)).body.code, "activity-sharing-required");
    await save([reading(ago(0), 300)]).expect(200);
    assert.deepEqual(await steps(), [null, 7420, 300]);
    // The step goal stays private whatever is shared.
    await share(true);
    await request(api).get("/clients/client/step-goal").set(bearer("dietitian")).expect(403);

    const reads = (await audits("health.read")).filter(event => event.target_id === "client/activity-days");
    assert.deepEqual(reads.map(event => event.actor_id).sort(), ["client", "client", "client", "dietitian", "staff"]);
    assert(reads.every(event => event.client_id === "client" && !("record_ids" in event)));
    assert(!reads.some(event => Object.values(event).some(value => Number(value) === 7420)));
    const denied = (await audits("access.denied")).filter(event => event.target_id === "client/activity-days");
    assert(denied.some(event => event.actor_id === "ceo"));
  });

  // A client's deletion is permanent. Stopping after one batch, or an old upload bringing days back, would
  // break that promise.
  it("Given multiple batches of activity, when the owner deletes history, then all their records stay deleted", async () => {
    // 650 days: three pages of the deletion.
    const writer = db.bulkWriter();
    const old = Date.now() - 40 * dayMillis;
    for (let index = 0; index < 650; index++) {
      const date = nepalCalendarDate(old - index * dayMillis);
      void writer.set(db.doc(`client_activity_days/client/days/${date}`), { client_id: "client", date, generation: 0,
        steps: 1000, observed_at: Timestamp.fromMillis(old), readings: {}, revision: 1, updated_at: Timestamp.now() });
    }
    await writer.close();
    await save([reading(ago(1), 7420), reading(ago(0), 10)]).expect(200);
    await save([reading(ago(1), 555)], "other-client", phone, "/clients/other-client/activity-days").expect(200);
    await share(true);
    // Old records without a date belong to the earlier feature and are not part of this history.
    await db.doc("client_records/client/activity-data/old").set({ details: { steps: 5, active_minutes: 1 },
      recorded_at: Timestamp.now() });
    await request(api).put("/clients/client/step-goal").set(bearer("client"))
      .send({ goal_steps: 8000, revision: 0 }).expect(200);

    const beforeDelete = Date.now() - 1;
    const deleted = await remove().expect(200);
    assert.deepEqual(deleted.body.data, { deleted: true, deleted_days: 652 });
    assert.equal((await documents()).length, 0);
    assert.deepEqual(await steps(), [null, null, null]);
    assert.deepEqual((await read("dietitian").expect(200)).body.data.days.map((day: { steps: unknown }) => day.steps),
      [null, null, null]);
    assert.deepEqual(Object.keys((await db.doc("client_activity_days/client").get()).data()!).sort(),
      ["client_id", "deleted_at", "generation"]);
    // Nothing else was touched.
    assert.equal((await documents("other-client")).length, 1);
    assert.equal((await db.doc("client_records/client/activity-data/old").get()).exists, true);
    assert.equal((await db.doc("client_step_goals/client").get()).get("goal_steps"), 8000);

    assert.deepEqual((await remove().expect(200)).body.data, { deleted: true, deleted_days: 0 });
    const events = await audits("activity_days.deleted");
    assert.deepEqual(events.map(event => [event.actor_id, event.client_id]), [["client", "client"], ["client", "client"]]);

    // The phone offers its own copy again: earlier days stay deleted, today starts from a new reading.
    const delayed = await save([reading(ago(1), 7420), reading(ago(0), 10, beforeDelete)]).expect(200);
    assert.deepEqual(statuses(delayed), ["ignored_deleted", "ignored_deleted"]);
    assert.equal((await documents()).length, 0);
    await save([reading(ago(0), 25, Date.now() + 1000)]).expect(200);
    assert.deepEqual(await steps(), [null, null, 25]);
  });

  describe("Given a deletion-only session, when the client declines the policy, then they can still erase their own history", () => {
    let hosted: ReturnType<typeof createNotificationApp>;
    /** Moves only the session clock, so sign-in tokens stay valid. */
    let ahead: number;
    const minute = 60_000;
    const refuse = (uid = "client") => db.doc(`privacy_acceptances/${uid}`).update({ policy_version: "2" });
    const open = (uid = "client") => request(hosted).post("/sessions/step-history-deletion").set(bearer(uid)).send({});
    const erase = (session: string, uid = "client", target = path) =>
      request(hosted).delete(target).set({ ...bearer(uid), [deletionSessionHeader]: session });

    beforeEach(async () => {
      ahead = 0;
      hosted = createNotificationApp({ ...createFitnepDependencies(auth, db),
        platformSessions: new FirestorePlatformSessionService(db, new FirestoreAuditWriter(db), undefined,
          () => new Date(Date.now() + ahead)) });
      await save([reading(ago(1), 7420), reading(ago(0), 10)]).expect(200);
      await save([reading(ago(1), 555)], "other-client", phone, "/clients/other-client/activity-days").expect(200);
    });

    // Refusing the policy must not take away the right to delete. This short session may do that one thing
    // and nothing else.
    it("Given a client who declined the policy, when they delete activity, then only their history is removed", async () => {
      await refuse();
      await request(hosted).post("/sessions/start").set(bearer("client")).send({}).expect(403);
      const opened = await open().expect(200);
      assert.equal(opened.headers["cache-control"], "no-store");
      assert.deepEqual(Object.keys(opened.body.data).sort(), ["expires_at", "scope", "session_id", "uid"]);
      assert.deepEqual([opened.body.data.uid, opened.body.data.scope], ["client", "delete_step_history"]);
      const left = Date.parse(opened.body.data.expires_at) - Date.now();
      assert(left > 4 * minute && left <= 5 * minute);

      const session = opened.body.data.session_id as string;
      await erase(session, "client", "/clients/other-client/activity-days").expect(403);
      assert.deepEqual((await erase(session).expect(200)).body.data, { deleted: true, deleted_days: 2 });
      // Safe to send again after a lost answer.
      assert.deepEqual((await erase(session).expect(200)).body.data, { deleted: true, deleted_days: 0 });
      assert.equal((await documents()).length, 0);
      assert.equal((await documents("other-client")).length, 1);
      // The policy is still not accepted, and deleted days stay deleted once it is.
      assert.equal((await db.doc("privacy_acceptances/client").get()).get("policy_version"), "2");
      await accept("client");
      assert.deepEqual(statuses(await save([reading(ago(1), 7420)]).expect(200)), ["ignored_deleted"]);

      const started = (await audits("session.started")).filter(event => event.status === "deletion_only");
      assert.deepEqual(started.map(event => [event.actor_id, event.target_id]), [["client", "client"]]);
      assert(!JSON.stringify(await audits("session.started")).includes(session));
    });
  });

});
