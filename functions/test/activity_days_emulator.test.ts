import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { nepalDayStart } from "../src/activity_days";
import { createFitnepDependencies } from "../src/api_factory";
import { FirestoreAuditWriter } from "../src/audit";
import { acceptCurrentPolicyForDemoClient } from "../src/demo_consent";
import { UserRole } from "../src/domain";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate } from "../src/nepal_time";
import { deletionSessionHeader, FirestorePlatformSessionService, platformSessionHeader } from "../src/platform_sessions";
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

suite("A client's daily step history with Firestore transactions", () => {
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
  /** Runs one step at another time of the backend's clock. */
  async function at<T>(instant: number, run: () => Promise<T>): Promise<T> {
    const previous = Date.now;
    Date.now = () => instant;
    try { return await run(); } finally { Date.now = previous; }
  }

  it("stores one total per Nepal day while sharing is off, and lists missing days as null", async () => {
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

  it("refuses a whole request when one day is invalid", async () => {
    for (const bad of [reading(ago(1), -1), reading(ago(1), "5"), reading(ago(-1), 5), reading(ago(31), 5),
      reading(ago(0), 5), { ...reading(ago(1), 5), source: "MOCK_FIXTURE" },
      reading(ago(1), 5, Date.now() + 10 * 60_000), reading(ago(0), 5, nepalDayStart(ago(0)) - 1)]) {
      assert.equal((await save([reading(ago(0), 100), bad]).expect(400)).body.code, "invalid-argument");
    }
    await save(Array.from({ length: 32 }, (_, index) => reading(ago(index), 1))).expect(400);
    await request(api).put(path).set(bearer("client")).send([]).expect(400);
    assert.equal((await documents()).length, 0);
    assert.equal((await audits("activity_days.updated")).length, 0);

    const month = await save(Array.from({ length: 31 }, (_, index) => reading(ago(index), index))).expect(200);
    assert(statuses(month).every(status => status === "saved"));
    assert.equal((await documents()).length, 31);
    assert.equal((await read("client", ago(89), ago(0)).expect(200)).body.data.days.length, 90);
    await read("client", ago(90), ago(0)).expect(400);
    await read("client", ago(0), ago(-1)).expect(400);
    await request(api).get(path).set(bearer("client")).expect(400);
  });

  it("repeats, orders and corrects readings without inflating a day", async () => {
    const now = Date.now();
    const send = async (total: number, observed: number, id = phone) => {
      const response = await save([reading(ago(1), total, observed)], "client", id).expect(200);
      return [statuses(response)[0], response.body.data.days[0].steps];
    };
    assert.deepEqual(await send(5000, now - 5000), ["saved", 5000]);
    for (let repeat = 0; repeat < 3; repeat++) assert.deepEqual(await send(5000, now - 5000), ["unchanged", 5000]);
    assert.deepEqual(await send(9000, now - 6000), ["ignored_older", 5000]);
    assert.deepEqual(await send(5200, now - 5000), ["saved", 5200]);
    assert.deepEqual(await send(4800, now - 4000), ["saved", 4800]);
    // Another phone counted the same day: the higher total, not 11,000.
    assert.deepEqual(await send(6200, now - 9000, "phone-bbbb"), ["saved", 6200]);
    assert.deepEqual(await send(5000, now - 3000), ["saved", 6200]);
    assert.deepEqual(await steps(), [null, 6200, null]);
    const [stored, ...rest] = await documents();
    assert.equal(rest.length, 0);
    assert.equal(stored!.get("revision"), 5);
    // Unchanged and ignored uploads write no audit entry; saved ones name no date or number.
    const events = await audits("activity_days.updated");
    assert.equal(events.length, 5);
    for (const event of events) {
      assert.deepEqual([event.actor_id, event.client_id, event.target_id], ["client", "client", "client/activity-days"]);
      assert.equal("record_ids" in event, false);
      assert(!Object.values(event).some(value => [5000, 5200, 4800, 6200].includes(Number(value))));
    }
  });

  it("agrees on the newest reading when uploads run at the same time", async () => {
    const now = Date.now();
    const send = (offset: number, id = phone) => save([reading(ago(1), 1000 + offset, now - 10_000 + offset),
      reading(ago(0), 100 + offset, now - 10_000 + offset)], "client", id);
    const results = await Promise.all([3, 1, 5, 2, 4].map(offset => send(offset)));
    // A collision that outlasts the retries is a clean 503, and the same upload can be sent again.
    for (const [index, result] of results.entries()) {
      assert([200, 503].includes(result.status), JSON.stringify(result.body));
      if (result.status === 503) {
        assert.equal(result.body.code, "activity-busy");
        await send([3, 1, 5, 2, 4][index]!).expect(200);
      }
    }
    assert.deepEqual(await steps(ago(1)), [1005, 105]);
    for (const result of await Promise.all([send(5), send(5)])) assert([200, 503].includes(result.status));
    assert.deepEqual(await steps(ago(1)), [1005, 105]);
    assert.equal((await documents()).length, 2);
  });

  it("moves to a new day at midnight in Nepal and finishes the old one", async () => {
    // Ten days back, so moving the clock forward never outlives the sign-in tokens.
    const midnight = nepalDayStart(ago(10));
    const [yesterday, today] = [ago(11), ago(10)];
    await at(midnight - 1, async () => {
      const evening = await save([reading(yesterday, 8000, midnight - 1)]).expect(200);
      assert.deepEqual([evening.body.data.today, evening.body.data.days[0].in_progress], [yesterday, true]);
      await save([reading(today, 1, midnight - 1)]).expect(400);
    });
    await at(midnight, async () => {
      // The last reading came before midnight, so the day is over but not complete.
      const before = (await read("client", yesterday, today).expect(200)).body.data;
      assert.deepEqual([before.today, before.days], [today, [
        { date: yesterday, steps: 8000, in_progress: false, complete: false },
        { date: today, steps: null, in_progress: true, complete: false }]]);
      await save([reading(yesterday, 8150, midnight), reading(today, 0, midnight)]).expect(200);
      assert.deepEqual((await read("client", yesterday, today).expect(200)).body.data.days, [
        { date: yesterday, steps: 8150, in_progress: false, complete: true },
        { date: today, steps: 0, in_progress: true, complete: false }]);
    });
  });

  it("opens to the assigned dietitian and staff only while shared, and never to an admin", async () => {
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

  it("follows reassignment, inactive accounts and the current policy", async () => {
    await save([reading(ago(1), 7420)]).expect(200);
    await share(true);
    await assign("other-dietitian", ["other-staff"]);
    for (const uid of careTeam) await read(uid).expect(403);
    for (const uid of ["other-dietitian", "other-staff"]) await read(uid).expect(200);

    // An acceptance of version 2 no longer counts, for uploads or for the care team.
    await db.doc("privacy_acceptances/client").set({ policy_version: "2", accepted_at: Timestamp.now(),
      guardian_consent_confirmed: false, age_at_acceptance: 21 });
    await save([reading(ago(0), 100)]).expect(403);
    await read("other-dietitian").expect(403);
    assert.deepEqual(await steps(), [null, 7420, null]);
    await assert.rejects(new FirestorePrivacyAcceptanceStore(db).recordForClient("client",
      { age: 21, privacy_policy_accepted: true, privacy_policy_version: "2" }));
    await accept("client");
    await save([reading(ago(0), 100)]).expect(200);
    await read("other-dietitian").expect(200);

    await db.doc("users/other-staff").update({ account_status: "inactive" });
    await read("other-staff").expect(403);
    await db.doc("users/client").update({ account_status: "inactive" });
    await read().expect(403);
    await save([reading(ago(0), 200)]).expect(403);
    await remove().expect(403);
    await read("other-dietitian").expect(403);
    assert.equal((await documents()).length, 2);
  });

  it("denies every direct Firestore request", async () => {
    await save([reading(ago(1), 7420)]).expect(200);
    await share(true);
    const base = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/client_activity_days/client`;
    for (const uid of ["client", "other-client", ...careTeam, "ceo"]) {
      for (const url of [base, `${base}/days`, `${base}/days/${ago(1)}`]) {
        assert.equal((await fetch(url, { headers: bearer(uid) })).status, 403);
      }
      const day = `${base}/days/${ago(1)}`;
      assert.equal((await fetch(day, { method: "PATCH", headers: { ...bearer(uid), "Content-Type": "application/json" },
        body: JSON.stringify({ fields: { steps: { integerValue: "1" } } }) })).status, 403);
      assert.equal((await fetch(day, { method: "DELETE", headers: bearer(uid) })).status, 403);
    }
    assert.deepEqual(await steps(), [null, 7420, null]);
  });

  it("deletes a history larger than one batch, for its owner alone and for good", async () => {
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

  it("hides a half-finished deletion, finishes it on the next try and spares new days", async () => {
    await save([reading(ago(1), 7420), reading(ago(0), 10)]).expect(200);
    // As if the server stopped right after the first commit, before removing any document.
    await db.doc("client_activity_days/client").set({ client_id: "client", generation: 1,
      deleted_at: Timestamp.fromMillis(Date.now() - 1) });
    assert.equal((await documents()).length, 2);
    assert.deepEqual(await steps(), [null, null, null]);
    // A new reading replaces the leftover day instead of merging with it.
    await save([reading(ago(0), 5, Date.now() + 1000)]).expect(200);
    assert.deepEqual(await steps(), [null, null, 5]);
    assert.deepEqual((await remove().expect(200)).body.data, { deleted: true, deleted_days: 2 });
    assert.equal((await documents()).length, 0);

    // Deletion against uploads and another deletion: afterwards every day still there is a new one.
    await save([reading(ago(0), 6, Date.now() + 2000)]).expect(200);
    const results = await Promise.all([remove(), save([reading(ago(1), 1), reading(ago(0), 7, Date.now() + 3000)]), remove()]);
    for (const result of results) assert([200, 503].includes(result.status), JSON.stringify(result.body));
    const generation = (await db.doc("client_activity_days/client").get()).get("generation");
    assert((await documents()).every(doc => doc.get("generation") === generation && doc.get("steps") === 7));
    assert.equal((await steps())[1], null);
  });

  it("saves again once an older policy version is renewed, without changing what is shared", async () => {
    await share(false);
    for (const uid of ["client", "other-client"]) {
      await db.doc(`privacy_acceptances/${uid}`).update({ policy_version: "2" });
    }
    const sharing = (await db.doc("privacy_preferences/client").get()).data();
    await read().expect(200);
    await save([reading(ago(0), 3000)]).expect(403);

    await acceptCurrentPolicyForDemoClient(db, "client");
    await save([reading(ago(0), 3000)]).expect(200);
    assert.deepEqual(await steps(ago(0)), [3000]);
    assert.deepEqual((await db.doc("privacy_preferences/client").get()).data(), sharing);
    for (const uid of careTeam) await read(uid).expect(403);
    // Another client is neither renewed nor readable or writable.
    const others = "/clients/other-client/activity-days";
    await save([reading(ago(0), 3000)], "other-client", phone, others).expect(403);
    await read("client", ago(0), ago(0), others).expect(403);
    await save([reading(ago(0), 3000)], "client", phone, others).expect(403);
  });

  it("allows deletion without accepting a new policy", async () => {
    await save([reading(ago(1), 7420)]).expect(200);
    await db.doc("privacy_acceptances/client").update({ policy_version: "2" });
    await save([reading(ago(1), 7500)]).expect(403);
    assert.deepEqual((await remove().expect(200)).body.data, { deleted: true, deleted_days: 1 });
  });

  describe("on the hosted server, which checks every request's session", () => {
    let hosted: ReturnType<typeof createNotificationApp>;
    let headers: Record<string, Record<string, string>>;
    const outdated = [
      ["version 2", () => db.doc("privacy_acceptances/client").update({ policy_version: "2" })],
      ["no acceptance", () => db.doc("privacy_acceptances/client").delete()],
    ] as const;

    beforeEach(async () => {
      hosted = createNotificationApp({ ...createFitnepDependencies(auth, db),
        platformSessions: new FirestorePlatformSessionService(db, new FirestoreAuditWriter(db)) });
      headers = {};
      for (const uid of Object.keys(tokens)) {
        const session = await request(hosted).post("/sessions/start").set(bearer(uid)).send({}).expect(200);
        headers[uid] = { ...bearer(uid), [platformSessionHeader]: session.body.data.session_id };
      }
    });
    const hostedSave = (uid = "client", steps = 7420) => request(hosted).put(`/clients/${uid}/activity-days`)
      .set(headers[uid]!).send({ installation_id: phone, days: [reading(ago(1), steps)] });
    const hostedRead = () => request(hosted).get(path).query({ from: ago(1), to: ago(0) }).set(headers.client!);
    const hostedRemove = (uid = "client", target = path) => request(hosted).delete(target).set(headers[uid]!);

    it("deletes the client's own history with the current policy, an old one or none", async () => {
      await hostedSave().expect(200);
      assert.deepEqual((await hostedRemove().expect(200)).body.data, { deleted: true, deleted_days: 1 });
      for (const [name, outdate] of outdated) {
        await accept("client");
        // Yesterday was deleted for good, so today is stored now.
        await request(hosted).put(path).set(headers.client!).send({ installation_id: phone,
          days: [reading(ago(0), 25, Date.now() + 1000)] }).expect(200);
        assert.equal((await documents()).length, 1, name);
        await outdate();
        assert.deepEqual((await hostedRemove().expect(200)).body.data, { deleted: true, deleted_days: 1 }, name);
        assert.equal((await documents()).length, 0);
      }
      // The deletion holds after the client accepts again.
      await accept("client");
      assert.equal((await hostedSave().expect(200)).body.data.days[0].status, "ignored_deleted");
      assert.equal((await db.doc("client_activity_days/client").get()).get("generation"), 3);
    });

    it("still refuses reading, uploading and everything else without the current policy", async () => {
      await hostedSave().expect(200);
      for (const [, outdate] of outdated) {
        await accept("client");
        await outdate();
        await hostedRead().expect(403);
        await hostedSave("client", 9000).expect(403);
        await request(hosted).get("/clients/client/step-goal").set(headers.client!).expect(403);
        await request(hosted).get("/privacy/preferences").set(headers.client!).expect(403);
        // No other method or path borrows the exemption.
        await request(hosted).delete(`${path}/${ago(1)}`).set(headers.client!).expect(403);
        await request(hosted).post(path).set({ ...headers.client!, "X-HTTP-Method-Override": "DELETE" })
          .send({}).expect(403);
      }
      assert.deepEqual((await documents()).map(doc => doc.get("steps")), [7420]);
      await accept("client");
      assert.equal((await hostedRead().expect(200)).body.data.days[0].steps, 7420);
    });

    it("refuses every other account, whatever the client accepted or shares", async () => {
      await hostedSave().expect(200);
      await hostedSave("other-client", 555).expect(200);
      await share(true);
      for (const change of [async () => {}, outdated[0][1]]) {
        await change();
        for (const uid of ["other-client", "dietitian", "staff", "ceo", "other-dietitian", "other-staff"]) {
          await hostedRemove(uid).expect(403);
        }
        await hostedRemove("client", "/clients/other-client/activity-days").expect(403);
      }
      assert.equal((await documents()).length, 1);
      assert.equal((await documents("other-client")).length, 1);
      assert.equal((await audits("activity_days.deleted")).length, 0);
    });

    it("keeps sign-in, session, lock and active-account checks", async () => {
      await hostedSave().expect(200);
      await outdated[0][1]();
      await request(hosted).delete(path).expect(401);
      await request(hosted).delete(path).set(bearer("client")).expect(401);
      await request(hosted).delete(path)
        .set({ ...bearer("client"), [platformSessionHeader]: headers["other-client"]![platformSessionHeader]! }).expect(401);
      const lock = db.doc("platform_login_state/client");
      await lock.set({ locked_until: Timestamp.fromMillis(Date.now() + 60_000) });
      await hostedRemove().expect(403);
      await lock.delete();
      await db.doc("users/client").update({ account_status: "inactive" });
      await hostedRemove().expect(403);
      await db.doc("users/client").update({ account_status: "active" });

      // The exemption covers this route only: a session cannot be extended or started without the policy.
      await request(hosted).post("/sessions/activity").set(headers.client!).send({}).expect(403);
      await request(hosted).post("/sessions/start").set(bearer("client")).send({}).expect(403);
      await db.doc(`platform_sessions/${headers.client![platformSessionHeader]}`)
        .update({ expires_at: Timestamp.fromMillis(Date.now() - 1) });
      await hostedRemove().expect(401);
      assert.equal((await documents()).length, 1);
      assert.equal((await audits("activity_days.deleted")).length, 0);
    });
  });

  describe("with a deletion-only session on the hosted server", () => {
    let hosted: ReturnType<typeof createNotificationApp>;
    /** Moves only the session clock, so sign-in tokens stay valid. */
    let ahead: number;
    const minute = 60_000;
    const refuse = (uid = "client") => db.doc(`privacy_acceptances/${uid}`).update({ policy_version: "2" });
    const open = (uid = "client") => request(hosted).post("/sessions/step-history-deletion").set(bearer(uid)).send({});
    const restricted = async (uid = "client") => (await open(uid).expect(200)).body.data.session_id as string;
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

    it("lets a client who refuses the policy delete only their own history", async () => {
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

    it("opens nothing else, whichever header carries it", async () => {
      await db.doc("privacy_acceptances/client").delete();
      const session = await restricted();
      const day = `from=${ago(1)}&to=${ago(0)}`;
      const others: [string, string][] = [["get", `${path}?${day}`], ["put", path], ["post", path], ["patch", path],
        ["delete", `${path}/${ago(1)}`], ["get", "/clients/client/step-goal"], ["put", "/clients/client/step-goal"],
        ["delete", "/clients/client/step-goal"], ["get", "/clients/client/water-intake"], ["post", "/clients/client/water-intake"],
        ["get", "/clients/client/engagement"], ["get", "/clients/client/daily-meals"], ["put", "/clients/client/daily-meals"],
        ["get", "/clients/client/diet-plans"], ["get", "/clients/client/consultations"], ["get", "/clients/client/weight-history"],
        ["get", `/clients/client/meal-adherence?${day}`], ["get", "/clients/client/records/activity-data"],
        ["post", "/clients/client/records/nutrition-records"], ["get", "/clients/client/intake"], ["get", "/intakes/me"],
        ["put", "/intakes/me/draft"], ["get", "/support-chat/client"], ["get", "/support-chat/client/messages"],
        ["post", "/support-chat/client/messages"], ["get", "/profile/me"], ["patch", "/profile/me"], ["get", "/notifications"],
        ["get", "/privacy/preferences"], ["patch", "/privacy/preferences"], ["get", "/packages"], ["get", "/memberships/me"],
        ["get", "/payments/me"], ["get", "/authorization/check"], ["post", "/authorization/check"],
        ["get", "/sessions/me"], ["post", "/sessions/activity"], ["post", "/sessions/end"],
        ["get", "/admin/audit-events"], ["get", "/clients/other-client/activity-days"]];
      for (const headers of [{ [deletionSessionHeader]: session }, { [platformSessionHeader]: session },
        { [deletionSessionHeader]: session, [platformSessionHeader]: session,
          "X-HTTP-Method-Override": "DELETE", "X-Original-URL": path }]) {
        for (const [method, target] of others) {
          const response = await request(hosted)[method as "get"](target).set({ ...bearer("client"), ...headers });
          assert([401, 403].includes(response.status), `${method} ${target}: ${response.status}`);
        }
      }
      // In the normal session header it does not even delete.
      await request(hosted).delete(path).set({ ...bearer("client"), [platformSessionHeader]: session }).expect(401);
      assert.equal((await documents()).length, 2);
      assert.equal((await db.collection("platform_sessions").get()).size, 0);
      // None of those attempts ended or changed it.
      await erase(session).expect(200);
    });

    it("expires after five minutes and is never renewed or turned into a normal session", async () => {
      await refuse();
      const first = (await open().expect(200)).body.data;
      ahead = 4 * minute;
      assert.deepEqual((await open().expect(200)).body.data, first);
      await request(hosted).post("/sessions/start").set({ ...bearer("client"), [deletionSessionHeader]: first.session_id })
        .send({}).expect(403);
      ahead = 5 * minute;
      await erase(first.session_id).expect(401);
      // The same sign-in gets no second one, even inside its fifteen minutes.
      await open().expect(401);
      assert.equal((await documents()).length, 2);
      // After accepting, the normal session is a separate, new one.
      await accept("client");
      await erase(first.session_id).expect(401);
      const normal = (await request(hosted).post("/sessions/start").set(bearer("client")).send({}).expect(200)).body.data;
      assert.notEqual(normal.session_id, first.session_id);
      await request(hosted).get("/privacy/preferences")
        .set({ ...bearer("client"), [platformSessionHeader]: normal.session_id }).expect(200);
    });

    it("needs a recent sign-in, and works again after the normal session expired", async () => {
      const normal = (await request(hosted).post("/sessions/start").set(bearer("client")).send({}).expect(200)).body.data;
      await refuse();
      ahead = 16 * minute;
      await request(hosted).delete(path).set({ ...bearer("client"), [platformSessionHeader]: normal.session_id }).expect(401);
      assert.equal((await open().expect(401)).body.code, "recent-sign-in-required");
      ahead = 0;
      await db.doc(`platform_sessions/${normal.session_id}`).update({ expires_at: Timestamp.fromMillis(Date.now() - 1) });
      const old = tokens.client;
      // Sign-in times have whole seconds.
      await new Promise(resolve => setTimeout(resolve, 1100));
      await signIn("client");
      const session = await restricted();
      // It belongs to the sign-in that opened it.
      await request(hosted).delete(path).set({ Authorization: `Bearer ${old}`, [deletionSessionHeader]: session }).expect(401);
      await erase(session).expect(200);
    });

    it("refuses other roles, borrowed or made-up sessions and invalid sign-ins", async () => {
      await refuse();
      await refuse("other-client");
      const session = await restricted();
      for (const uid of ["dietitian", "staff", "ceo"]) {
        await open(uid).expect(403);
        await erase(session, uid).expect(403);
        await erase(session, uid, `/clients/${uid}/activity-days`).expect(403);
      }
      await erase(session, "other-client").expect(401);
      await erase(session, "other-client", "/clients/other-client/activity-days").expect(401);
      await erase(await restricted("other-client"), "other-client").expect(403);
      for (const bad of ["", "x", "A".repeat(43)]) await erase(bad).expect(401);
      const route = "/sessions/step-history-deletion";
      await request(hosted).post(route).send({}).expect(401);
      await request(hosted).post(route).set({ Authorization: "Bearer invalid" }).send({}).expect(401);
      await request(hosted).post(route).set(bearer("client")).send({ uid: "other-client" }).expect(403);
      await request(hosted).delete(path).set({ [deletionSessionHeader]: session }).expect(401);
      assert.equal((await documents()).length, 2);
      assert.equal((await documents("other-client")).length, 1);
      assert.equal((await audits("activity_days.deleted")).length, 0);
    });

    it("keeps account, lock and sign-out checks, and is not offered once the policy is accepted", async () => {
      await open().expect(403);
      await refuse();
      const lock = db.doc("platform_login_state/client");
      const blocked = async (status: number) => { await open().expect(status); await erase(session).expect(status); };
      const session = await restricted();
      await lock.set({ locked_until: Timestamp.fromMillis(Date.now() + minute) });
      await blocked(403);
      await lock.delete();
      await db.doc("users/client").update({ account_status: "inactive" });
      await blocked(403);
      await db.doc("users/client").update({ account_status: "active" });
      await auth.updateUser("client", { emailVerified: false });
      await blocked(403);
      await auth.updateUser("client", { emailVerified: true });
      await erase(session).expect(200);

      // Signing out of the normal session closes that sign-in for deletion too.
      const other = { ...bearer("other-client") };
      const normal = (await request(hosted).post("/sessions/start").set(other).send({}).expect(200)).body.data.session_id;
      await refuse("other-client");
      const otherSession = await restricted("other-client");
      await accept("other-client");
      await request(hosted).post("/sessions/end").set({ ...other, [platformSessionHeader]: normal }).send({}).expect(204);
      await refuse("other-client");
      await erase(otherSession, "other-client", "/clients/other-client/activity-days").expect(401);
      await open("other-client").expect(401);
      assert.equal((await documents("other-client")).length, 1);
    });

    it("keeps the session documents away from direct Firestore access", async () => {
      await refuse();
      await restricted();
      const [stored] = (await db.collection("platform_deletion_sessions").get()).docs;
      const url = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/platform_deletion_sessions/${stored!.id}`;
      for (const uid of ["client", "dietitian", "staff", "ceo"]) {
        assert.equal((await fetch(url, { headers: bearer(uid) })).status, 403);
        assert.equal((await fetch(url, { method: "DELETE", headers: bearer(uid) })).status, 403);
      }
    });

    it("keeps uploads made during the deletion from restoring it", async () => {
      await refuse();
      const session = await restricted();
      await accept("client");
      const results = await Promise.all([erase(session), save([reading(ago(1), 9000), reading(ago(0), 7, Date.now() + 3000)]),
        erase(session)]);
      for (const result of results) assert([200, 503].includes(result.status), JSON.stringify(result.body));
      await erase(session).expect(200);
      assert.deepEqual(await steps(), [null, null, null]);
    });
  });

  it("closes the old upload and never mixes old records into daily totals", async () => {
    await db.doc("client_records/client/activity-data/old").set({ details: { steps: 4321, active_minutes: 9 },
      recorded_at: Timestamp.now() });
    await share(true);
    const old = "/clients/client/records/activity-data";
    const refused = await request(api).post(old).set(bearer("client")).send({ steps: 1, active_minutes: 1 }).expect(410);
    assert.equal(refused.body.code, "activity-upload-closed");
    for (const uid of ["other-client", "dietitian", "staff", "ceo"]) {
      await request(api).post(old).set(bearer(uid)).send({ steps: 1, active_minutes: 1 }).expect(403);
    }
    assert.equal((await db.collection("client_records/client/activity-data").get()).size, 1);
    for (const uid of ["client", ...careTeam]) {
      assert.equal((await request(api).get(old).set(bearer(uid)).expect(200)).body.data.records[0].details.steps, 4321);
    }
    await request(api).get(old).set(bearer("ceo")).expect(403);
    await request(api).get(`${old}/old`).set(bearer("ceo")).expect(403);
    assert.deepEqual(await steps(), [null, null, null]);
    // Nutrition records still use the shared endpoint.
    await request(api).post("/clients/client/records/nutrition-records").set(bearer("client"))
      .send({ food_name: "Dal", calories: 200 }).expect(201);
  });
});
