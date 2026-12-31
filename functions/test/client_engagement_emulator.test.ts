import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it, TestContext } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { createFitnepDependencies } from "../src/api_factory";
import { UserRole } from "../src/domain";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate, nepalOffsetMinutes } from "../src/nepal_time";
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
  const dateAt = (days: number) => new Date(Date.parse(today) + days * dayMillis).toISOString().slice(0, 10);
  /** A Nepal wall-clock time, `days` from today. */
  const nepal = (days: number, time: string) =>
    Date.parse(`${dateAt(days)}T${time}Z`) - nepalOffsetMinutes * 60_000;
  const setSharing = (share_nutrition_records: boolean) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_nutrition_records }).expect(200);

  /** Runs the whole test ten days ago, so it can move past midnight without its sign-in tokens expiring. */
  function tenDaysAgo(context: TestContext) {
    const real = Date.now.bind(Date);
    context.mock.method(Date, "now", () => real() - 10 * dayMillis);
    today = nepalCalendarDate(Date.now());
  }
  /** Runs one step at another time of the backend's clock. */
  async function at<T>(instant: number, run: () => Promise<T>): Promise<T> {
    const previous = Date.now;
    Date.now = () => instant;
    try { return await run(); } finally { Date.now = previous; }
  }

  const water = (amount_ml: number, id: string, uid = "client", clientId = "client") => request(api)
    .post(`/clients/${clientId}/water-intake`).set(bearer(uid)).send({ amount_ml, request_id: requestId(id) });
  const undo = (entry_id: string, uid = "client") => request(api).post("/clients/client/water-intake/undo")
    .set(bearer(uid)).send({ entry_id });
  const tracker = async () => (await request(api).get("/clients/client/water-intake").set(bearer("client"))
    .expect(200)).body.data;
  const engagement = async () => (await request(api).get("/clients/client/engagement").set(bearer("client"))
    .expect(200)).body.data;
  const badge = async (id: string) =>
    (await engagement()).badges.find((entry: { id: string }) => entry.id === id);
  const target = (target_ml: number, revision: number, uid = "dietitian") => request(api)
    .put("/dietitian/assigned-clients/client/water-target").set(bearer(uid)).send({ target_ml, revision });
  const entries = (date = today) => db.collection(`client_water_intake/client/days/${date}/entries`).get();
  /** A target already in force today, as if it had been set yesterday. */
  const activeTarget = (target_ml: number) => db.doc("client_water_targets/client").set({ client_id: "client",
    revision: 1, targets: [{ target_ml, effective_from: today, set_by: "dietitian", set_at: Timestamp.now() }] });

  async function seedOnboarding(completedAt: number) {
    await db.doc("client_intakes/client").set({ client_id: "client", version: 1, status: "submitted",
      submitted_at: Timestamp.fromMillis(completedAt - 1_800_000) });
    await db.doc("consultations/attended-client").set({ client_id: "client", status: "completed",
      completed_by: "dietitian", scheduled_at: Timestamp.fromMillis(completedAt - 900_000),
      completed_at: Timestamp.fromMillis(completedAt) });
  }
  async function publish(version: number, publishedAt: number, meals: string[], planId = "plan-1", length = 20) {
    const plan = { client_id: "client", status: "published", version, title: "Plan",
      created_at: Timestamp.fromMillis(publishedAt), published_at: Timestamp.fromMillis(publishedAt),
      days: Array.from({ length }, () => ({ meals: meals.map(title =>
        ({ title, items: [{ food_id: "dudh-cow", name: "Dudh", amount: 1, unit: "cup" }] })) })) };
    await db.doc(`diet_plans/${planId}`).set(plan);
    await db.doc(`diet_plans/${planId}/versions/${version}`).set({ ...plan, plan_id: planId });
  }
  const meal = (index: number, version = 1, adherence_status = "followed", date = today, planId = "plan-1") =>
    request(api).put("/clients/client/daily-meals").set(bearer("client")).send({ plan_id: planId,
      plan_version: version, scheduled_date: date, meal_key: `meal-${index}`, tracking_state: "logged",
      status: adherence_status === "skipped" ? "skipped" : "logged", adherence_status });

  it("adds water once per request, on the server's Nepal day, and keeps separate taps apart", async context => {
    tenDaysAgo(context);
    const first = await water(250, "tap-1").expect(201);
    assert.equal(first.body.data.entry.date, today);
    assert.equal(first.body.data.total_ml, 250);
    assert.equal(first.body.data.target_source, "default");
    const replay = await water(250, "tap-1").expect(200);
    assert.deepEqual([replay.body.data.already_recorded, replay.body.data.total_ml], [true, 250]);
    assert.equal(replay.body.data.entry.id, first.body.data.entry.id);
    assert.equal((await water(500, "tap-1").expect(409)).body.code, "request-conflict");
    // Two real taps of the same amount, sent together, both count; one sent twice counts once.
    await Promise.all([water(330, "tap-2"), water(330, "tap-3"), water(330, "tap-3")]);
    const day = await tracker();
    assert.equal(day.total_ml, 910);
    assert.equal(day.entries.length, 3);
    assert.equal((await db.doc(`client_water_intake/client/days/${today}`).get()).get("total_ml"), 910);

    // The app cannot choose the day or the time.
    const send = (body: Record<string, unknown>) =>
      request(api).post("/clients/client/water-intake").set(bearer("client")).send(body);
    for (const date of [dateAt(-1), dateAt(1)]) await send({ amount_ml: 250, date }).expect(400);
    await send({ amount_ml: 250, recorded_at: new Date().toISOString() }).expect(400);
    // An older app version that sends today's date still works.
    await send({ amount_ml: 100, date: today }).expect(201);
    assert.equal((await tracker()).total_ml, 1010);

    // A lost answer retried just after midnight is still the same entry.
    const late = await at(nepal(0, "23:59:59.900"), () => water(500, "late").expect(201));
    assert.equal(late.body.data.entry.date, today);
    const retried = await at(nepal(1, "00:00:01"), () => water(500, "late").expect(200));
    assert.deepEqual([retried.body.data.already_recorded, retried.body.data.date, retried.body.data.total_ml],
      [true, dateAt(1), 0]);
    assert.equal((await entries(dateAt(1))).size, 0);
    const next = await at(nepal(1, "00:00:02"), () => water(250, "next-day").expect(201));
    assert.equal(next.body.data.entry.date, dateAt(1));
  });

  it("replays a voided request after several Nepal days, including one saved before request indexing", async context => {
    tenDaysAgo(context);
    const first = (await water(250, "before-index").expect(201)).body.data.entry;
    const dayRef = db.doc(`client_water_intake/client/days/${today}`);
    await db.doc(`client_water_intake/client/requests/${first.id}`).delete();
    await dayRef.update({ target_source: "default" });
    const second = (await water(500, "after-index").expect(201)).body.data.entry;
    await undo(second.id).expect(200);
    await undo(first.id).expect(200);

    await at(nepal(4, "12:00:00"), async () => {
      for (const [label, entry] of [["before-index", first], ["after-index", second]]) {
        const response = await water(entry.amount_ml, label).expect(200);
        assert.deepEqual(response.body.data, {
          already_recorded: true, undone: true, entry,
          date: dateAt(4), total_ml: 0, target_ml: 2000, target_source: "default", latest_entry_id: null,
        });
        assert.equal((await water(entry.amount_ml + 1, label).expect(409)).body.code, "request-conflict");
      }
    });
    assert.equal((await entries(dateAt(4))).size, 0);
    assert.equal((await db.doc(`client_water_intake/client/requests/${first.id}`).get()).get("date"), today);
  });

  it("undoes only today's latest entry, once, and keeps it in the history", async context => {
    tenDaysAgo(context);
    const first = (await water(250, "one").expect(201)).body.data.entry.id;
    const second = (await water(750, "two").expect(201)).body.data.entry.id;
    assert.equal((await undo(first).expect(409)).body.code, "not-latest");
    const undone = await undo(second).expect(200);
    assert.deepEqual([undone.body.data.total_ml, undone.body.data.latest_entry_id, undone.body.data.already_undone],
      [250, first, false]);
    // A repeated undo and a late retry of the undone entry change nothing.
    assert.equal((await undo(second).expect(200)).body.data.already_undone, true);
    const retry = await water(750, "two").expect(200);
    assert.deepEqual([retry.body.data.undone, retry.body.data.total_ml], [true, 250]);
    const stored = await entries();
    assert.equal(stored.size, 2);
    assert(stored.docs.find(entry => entry.id === second)!.get("voided_at") instanceof Timestamp);
    assert.deepEqual((await tracker()).entries.map((entry: { id: string }) => entry.id), [first]);
    await undo("unknown-entry").expect(404);
    await request(api).post("/clients/client/water-intake/undo").set(bearer("client"))
      .send({ entry_id: first, amount_ml: 5 }).expect(400);
    // Yesterday's entry cannot be undone after midnight.
    await at(nepal(1, "00:00:01"), () => undo(first).expect(404));
    await undo(first).expect(200);
    assert.equal((await tracker()).total_ml, 0);
    const audits = await db.collection("audit_events").where("action", "==", "water_intake.undone").get();
    assert.equal(audits.size, 2);
    assert.equal(audits.docs.some(event => "amount_ml" in event.data()), false);
  });

  it("compares with yesterday at the same Nepal time and returns the last seven days", async context => {
    tenDaysAgo(context);
    const seed = [["08:00", 250], ["10:30", 330], ["10:31", 500], ["21:00", 1000]] as const;
    for (const [time, amount] of seed) {
      await at(nepal(-1, `${time}:00`), () => water(amount, `y-${time.replace(":", "")}`).expect(201));
    }
    await at(nepal(-3, "12:00:00"), () => water(1500, "three-days").expect(201));
    await at(nepal(-7, "12:00:00"), () => water(900, "too-old").expect(201));
    const day = await at(nepal(0, "10:30:00"), async () => { await water(400, "today").expect(201); return tracker(); });
    assert.deepEqual(day.yesterday, { date: dateAt(-1), total_by_now_ml: 580 });
    assert.deepEqual(day.week.map((entry: { date: string; total_ml: number }) => [entry.date, entry.total_ml]), [
      [dateAt(-6), 0], [dateAt(-5), 0], [dateAt(-4), 0], [dateAt(-3), 1500], [dateAt(-2), 0], [dateAt(-1), 2080],
      [today, 400]]);
    // Just after midnight nothing of yesterday counts yet.
    const early = await at(nepal(0, "00:05:00"), tracker);
    assert.equal(early.yesterday.total_by_now_ml, 0);
    const response = await request(api).get("/clients/client/water-intake").set(bearer("client")).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    await request(api).get("/clients/client/water-intake").query({ date: "2026-02-30" }).set(bearer("client")).expect(400);
  });

  it("ignores entries an older version saved under another day", async () => {
    await db.collection(`client_water_intake/client/days/${today}/entries`).doc("forged").set({ client_id: "client",
      date: today, amount_ml: 5000, recorded_at: Timestamp.fromMillis(Date.now() - 5 * dayMillis) });
    await db.doc(`client_water_intake/client/days/${today}`).set({ client_id: "client", date: today, total_ml: 5000 });
    assert.equal((await tracker()).total_ml, 0);
    assert.equal((await engagement()).streak.days.at(-1).tracked, false);
    assert.equal((await water(250, "real").expect(201)).body.data.total_ml, 250);
  });

  it("lets only the assigned dietitian set a target, from the next Nepal day", async context => {
    tenDaysAgo(context);
    const read = (uid: string) => request(api).get("/dietitian/assigned-clients/client/water-target").set(bearer(uid));
    assert.deepEqual((await read("dietitian").expect(200)).body.data, { today, revision: 0,
      current: { target_ml: 2000, source: "default", effective_from: null }, next: null });
    for (const uid of ["other-dietitian", "staff", "ceo", "client", "other-client"]) {
      await read(uid).expect(403);
      await target(3000, 0, uid).expect(403);
    }
    for (const target_ml of [499, 6001, 2500.5, "2500"]) await target(target_ml as number, 0).expect(400);
    const saved = (await target(2600, 0).expect(200)).body.data;
    assert.deepEqual([saved.revision, saved.current.source, saved.next], [1, "default",
      { target_ml: 2600, effective_from: dateAt(1) }]);
    // Two dietitian windows: the older one is refused instead of overwriting.
    assert.equal((await target(3000, 0).expect(409)).body.code, "target-changed");
    assert.equal((await target(2600, 1).expect(200)).body.data.revision, 1);
    assert.equal((await target(2800, 1).expect(200)).body.data.next.target_ml, 2800);

    const now = await tracker();
    assert.deepEqual([now.target_ml, now.target_source, now.next_target.target_ml], [2000, "default", 2800]);
    await water(1000, "before").expect(201);
    const tomorrow = await at(nepal(1, "09:00:00"), async () => {
      await water(500, "after").expect(201); return tracker();
    });
    assert.deepEqual([tomorrow.target_ml, tomorrow.target_source, tomorrow.next_target], [2800, "dietitian", null]);
    // Today keeps the goal it had.
    assert.deepEqual(tomorrow.week.slice(-2).map((day: { target_ml: number }) => day.target_ml), [2000, 2800]);

    assert.equal((await db.collection("client_water_targets/client/history").get()).size, 2);
    const audits = await db.collection("audit_events").where("action", "==", "water_target.updated").get();
    assert.deepEqual(audits.docs.map(event => event.get("actor_id")), ["dietitian", "dietitian"]);
    // Generated IDs and timestamp digits can coincidentally contain a target amount.
    for (const event of audits.docs) {
      const { id, correlation_id, occurred_at, ...payload } = event.data();
      assert.equal(id, event.id);
      assert.match(correlation_id, /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i);
      assert.ok(occurred_at instanceof Timestamp);
      assert.doesNotMatch(JSON.stringify(payload), /2600|2800/);
    }
    // Without nutrition sharing, or once reassigned, the dietitian loses both.
    await setSharing(false);
    await read("dietitian").expect(403);
    await target(3100, 2).expect(403);
    await setSharing(true);
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "other-dietitian", staff_ids: ["staff"] }).expect(200);
    await read("dietitian").expect(403);
    await target(3100, 2).expect(403);
    assert.equal((await read("other-dietitian").expect(200)).body.data.revision, 2);
  });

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

  it("returns the historical target after later changes, even for days without entries", async context => {
    tenDaysAgo(context);
    await target(2400, 0).expect(200);
    await target(2600, 1).expect(200);
    await at(nepal(1, "12:00:00"), () => water(250, "historical-target").expect(201));
    await at(nepal(2, "12:00:00"), () => target(2800, 2).expect(200));
    await at(nepal(3, "12:00:00"), () => target(3000, 3).expect(200));

    await at(nepal(4, "12:00:00"), async () => {
      const week = (await tracker()).week;
      assert.equal(week.find((day: { date: string }) => day.date === dateAt(1)).target_ml, 2600);
      for (const [date, total, amount, source] of [
        [today, 0, 2000, "default"], [dateAt(1), 250, 2600, "dietitian"], [dateAt(2), 0, 2600, "dietitian"],
      ]) {
        const { body: { data } } = await request(api).get("/clients/client/water-intake")
          .query({ date }).set(bearer("client")).expect(200);
        assert.deepEqual([data.date, data.total_ml, data.target_ml, data.target_source], [date, total, amount, source]);
      }
    });
  });

  it("counts every recorded meal, skipped ones too, and leaves an unassigned workout out", async () => {
    await seedOnboarding(nepal(-3, "08:00:00"));
    await publish(1, nepal(-2, "08:00:00"), ["Breakfast", "Lunch", "Dinner", "Snack"]);
    const before = await engagement();
    assert.deepEqual(before.goals.meals, { active: true, planned: 4, recorded: 0, percent: 0 });
    assert.deepEqual(before.goals.workout, { active: false, status: "not_assigned" });
    assert.equal((await db.doc(`client_engagement/client/days/${today}`).get()).exists, false);
    await water(1000, "half").expect(201);
    for (const [index, status] of ["followed", "partly_followed", "replaced"].entries()) await meal(index, 1, status).expect(200);
    const partly = await engagement();
    assert.deepEqual([partly.goals.meals.percent, partly.goals.water.percent, partly.goals.overall_percent], [75, 50, 62]);
    assert.equal(partly.streak.days.at(-1).tracked, false);
    assert.equal((await badge("meal_champion")).earned, false);
    await meal(3, 1, "skipped").expect(200);
    const done = await engagement();
    assert.deepEqual([done.goals.meals.percent, done.streak.current_days, done.streak.days.at(-1).tracked], [100, 1, true]);
    assert.deepEqual(await badge("meal_champion"), { id: "meal_champion", available: true, earned: true, earned_on: today });
    // Tracking is complete although the meals were not all followed.
    const adherence = await request(api).get("/clients/client/meal-adherence").query({ from: today, to: today })
      .set(bearer("client")).expect(200);
    assert.equal(adherence.body.data.days[0].adherence_percent, 75);
    // Saving or editing again awards nothing twice.
    await meal(3, 1, "skipped").expect(200);
    await engagement();
    assert.equal((await db.collection("audit_events").where("action", "==", "achievement.awarded").get()).size, 1);
    assert.equal((await badge("workout_warrior")).available, false);
  });

  it("keeps progress when the plan is republished the same day", async () => {
    await seedOnboarding(nepal(-3, "08:00:00"));
    await publish(1, nepal(-2, "08:00:00"), ["Breakfast", "Lunch", "Snack"]);
    await water(250, "w").expect(201);
    await meal(0, 1).expect(200);
    await meal(1, 1, "skipped").expect(200);
    assert.deepEqual((await engagement()).goals.meals, { active: true, planned: 3, recorded: 2, percent: 66 });
    // The new version starts today, in another order and with other meals.
    await publish(2, Date.now() - 1000, ["Lunch", "breakfast ", "Dinner"]);
    assert.deepEqual((await engagement()).goals.meals, { active: true, planned: 3, recorded: 2, percent: 66 });
    const daily = (await request(api).get("/clients/client/daily-meals").set(bearer("client")).expect(200)).body.data;
    assert.deepEqual([daily.plan.version, daily.statuses], [2, {}]);
    assert.deepEqual(daily.carried_statuses, { "meal-0": "skipped", "meal-1": "logged" });
    const adherence = async () => (await request(api).get("/clients/client/meal-adherence")
      .query({ from: today, to: today }).set(bearer("client")).expect(200)).body.data.days[0];
    assert.deepEqual([(await adherence()).logged, (await adherence()).skipped], [1, 1]);
    // Recording a carried meal again never counts it twice.
    await meal(1, 2).expect(200);
    assert.equal((await engagement()).goals.meals.recorded, 2);
    await meal(2, 2).expect(200);
    const complete = await engagement();
    assert.deepEqual([complete.goals.meals.recorded, complete.streak.days.at(-1).tracked], [3, true]);
    // A third, larger version later that day cannot take the completed day away.
    await publish(3, Date.now() - 500, ["Breakfast", "Lunch", "Dinner", "Snack", "Supper"]);
    const larger = await engagement();
    assert.equal(larger.goals.meals.planned, 5);
    assert.equal(larger.streak.days.at(-1).tracked, true);
    assert.equal(larger.streak.current_days, 1);
  });

  it("keeps meal tracking after the membership expires and past days when plans are hidden", async () => {
    await seedOnboarding(nepal(-6, "08:00:00"));
    await publish(1, nepal(-5, "08:00:00"), ["Breakfast", "Dinner"]);
    // Yesterday: water but only one of two meals, so the day was missed.
    await at(nepal(-1, "20:00:00"), async () => {
      await meal(0, 1, "followed", dateAt(-1)).expect(200);
      await water(500, "yesterday").expect(201);
    });
    await db.doc("customer_purchases/client/purchases/active-package")
      .update({ expires_at: Timestamp.fromMillis(Date.now() - 3_600_000) });
    assert.equal((await engagement()).goals.meals.planned, 2);
    await meal(0).expect(200);
    await meal(1).expect(200);
    await water(250, "expired").expect(201);
    assert.equal((await engagement()).streak.current_days, 1);
    // Staff ask for more intake details, which hides the plan until the client answers.
    await db.doc("client_intakes/client").update({ status: "information_requested" });
    const hidden = await engagement();
    assert.equal(hidden.goals.meals.active, false);
    assert.deepEqual(hidden.streak.days.slice(-2).map((day: { tracked: boolean }) => day.tracked), [false, true]);
    assert.equal(hidden.streak.current_days, 1);
  });

  it("builds a seven-day streak across Nepal midnights and awards Consistency Star once", async context => {
    tenDaysAgo(context);
    for (let day = -6; day < 0; day++) {
      // Alternate the first and last minute of the day.
      await at(nepal(day, day % 2 ? "00:00:30" : "23:59:30"), () => water(250, `day${day}`).expect(201));
    }
    const morning = await engagement();
    assert.equal(morning.streak.current_days, 6);
    assert.deepEqual(morning.streak.days.map((day: { tracked: boolean }) => day.tracked),
      [true, true, true, true, true, true, false]);
    assert.equal((await badge("consistency_star")).earned, false);
    const last = (await water(250, "seventh").expect(201)).body.data.entry.id;
    assert.equal((await engagement()).streak.current_days, 7);
    assert.equal((await badge("consistency_star")).earned_on, today);
    // Undone the same day: streak and badge go back; recorded again: earned again, still one record.
    await undo(last).expect(200);
    assert.equal((await engagement()).streak.current_days, 6);
    assert.equal((await badge("consistency_star")).earned, false);
    await water(250, "seventh-again").expect(201);
    assert.equal((await badge("consistency_star")).earned, true);
    // Kept for good after the day ends, also when the streak breaks.
    const later = await at(nepal(5, "09:00:00"), engagement);
    assert.equal(later.streak.current_days, 0);
    assert.equal(later.badges.find((entry: { id: string }) => entry.id === "consistency_star").earned_on, today);
  });

  it("awards Comeback Champion only after at least three missed days", async () => {
    await at(nepal(-7, "12:00:00"), () => water(250, "start").expect(201));
    // Two missed days.
    await at(nepal(-4, "12:00:00"), () => water(250, "early").expect(201));
    assert.equal((await badge("comeback_champion")).earned, false);
    // Three missed days: -3, -2 and -1.
    await water(250, "comeback").expect(201);
    assert.equal((await badge("comeback_champion")).earned_on, today);
  });

  it("awards Hydration Hero only for a dietitian's target, once under parallel taps, and takes it back on undo", async () => {
    await water(5000, "default-target").expect(201);
    assert.equal((await badge("hydration_hero")).earned, false);
    await activeTarget(5500);
    const taps = await Promise.all([1, 2, 3].map(tap => water(500, `parallel-${tap}`)));
    assert.deepEqual(taps.map(tap => tap.status), [201, 201, 201]);
    assert.equal((await badge("hydration_hero")).earned_on, today);
    const audits = () => db.collection("audit_events").where("target_id", "==", "client/achievements/hydration_hero").get();
    assert.deepEqual((await audits()).docs.map(event => event.get("action")), ["achievement.awarded"]);
    const undoLatest = async () => undo((await tracker()).latest_entry_id).expect(200);
    // 6,500 ml: one undo still leaves the target reached, another two do not.
    await undoLatest();
    assert.equal((await badge("hydration_hero")).earned, true);
    await undoLatest();
    assert.equal((await badge("hydration_hero")).earned, true);
    await undoLatest();
    assert.equal((await badge("hydration_hero")).earned, false);
    assert.deepEqual((await audits()).docs.map(event => event.get("action")).sort(),
      ["achievement.awarded", "achievement.reversed"]);
    assert.equal((await db.doc("client_engagement/client/badges/hydration_hero").get()).get("status"), "reversed");
  });

  it("takes Comeback Champion back on a same-day undo, restores the last tracked date and can earn it again", async () => {
    await at(nepal(-4, "12:00:00"), () => water(250, "start").expect(201));
    const head = async () => (await db.doc("client_engagement/client").get()).get("last_tracked_date");
    const stored = async () => (await db.doc("client_engagement/client/badges/comeback_champion").get()).data()!;
    const entry = (await water(250, "comeback").expect(201)).body.data.entry.id;
    assert.deepEqual([(await badge("comeback_champion")).earned_on, await head()], [today, today]);
    // The stored record holds dates and identifiers only.
    const first = await stored();
    assert.deepEqual(Object.keys(first).sort(), ["badge", "client_id", "earned_at", "earned_on", "status"]);
    assert.deepEqual([first.badge, first.client_id, first.earned_on, first.status],
      ["comeback_champion", "client", today, "earned"]);
    assert.ok(first.earned_at instanceof Timestamp);

    await undo(entry).expect(200);
    // The same undo arriving twice changes nothing more.
    await undo(entry).expect(200);
    assert.deepEqual(await badge("comeback_champion"),
      { id: "comeback_champion", available: true, earned: false, earned_on: null });
    assert.equal(await head(), dateAt(-4));
    const reversed = await stored();
    assert.deepEqual([reversed.status, reversed.earned_on], ["reversed", today]);
    assert.ok(reversed.reversed_at instanceof Timestamp);

    await water(250, "comeback-again").expect(201);
    assert.equal((await badge("comeback_champion")).earned_on, today);
    assert.equal((await stored()).status, "earned");
    const audits = (await db.collection("audit_events")
      .where("target_id", "==", "client/achievements/comeback_champion").get()).docs.map(event => event.data());
    assert.deepEqual(audits.map(event => event.action).sort(),
      ["achievement.awarded", "achievement.awarded", "achievement.reversed"]);
    for (const event of audits) {
      assert.deepEqual([event.actor_id, event.client_id, event.outcome], ["client", "client", "succeeded"]);
      assert.ok(!Object.keys(event).some(key => /amount|total|_ml|water/.test(key)), JSON.stringify(Object.keys(event)));
    }
  });

  it("keeps Meal Champion and its first date through undone water, a larger plan and later days", async context => {
    tenDaysAgo(context);
    await seedOnboarding(nepal(-3, "08:00:00"));
    await publish(1, nepal(-2, "08:00:00"), ["Breakfast", "Dinner"]);
    const entry = (await water(250, "w").expect(201)).body.data.entry.id;
    await meal(0).expect(200);
    assert.equal((await badge("meal_champion")).earned, false);
    await meal(1, 1, "skipped").expect(200);
    const earned = { id: "meal_champion", available: true, earned: true, earned_on: today };
    assert.deepEqual(await badge("meal_champion"), earned);
    await undo(entry).expect(200);
    assert.equal((await engagement()).streak.current_days, 0);
    assert.deepEqual(await badge("meal_champion"), earned);
    await publish(2, Date.now() - 500, ["Breakfast", "Dinner", "Snack"]);
    assert.deepEqual(await badge("meal_champion"), earned);
    // Completing another day neither moves the date nor adds a second record.
    const next = await at(nepal(1, "20:00:00"), async () => {
      for (const index of [0, 1, 2]) await meal(index, 2, "followed", dateAt(1)).expect(200);
      return engagement();
    });
    assert.equal(next.goals.meals.percent, 100);
    assert.equal(next.badges.find((given: { id: string }) => given.id === "meal_champion").earned_on, today);
    assert.equal((await db.collection("audit_events")
      .where("target_id", "==", "client/achievements/meal_champion").get()).size, 1);
  });

  it("awards Meal Champion on the next read when a revised plan leaves every meal recorded", async () => {
    await seedOnboarding(nepal(-3, "08:00:00"));
    await publish(1, nepal(-2, "08:00:00"), ["Breakfast", "Lunch", "Dinner"]);
    await meal(0).expect(200);
    await meal(1).expect(200);
    assert.equal((await badge("meal_champion")).earned, false);
    await publish(2, Date.now() - 500, ["Breakfast", "Lunch"]);
    // Two reads at once still save one badge.
    const reads = await Promise.all([engagement(), engagement()]);
    for (const read of reads) {
      assert.equal(read.badges.find((given: { id: string }) => given.id === "meal_champion").earned_on, today);
    }
    assert.equal((await db.collection("audit_events").where("action", "==", "achievement.awarded").get()).size, 1);
  });

  it("changes no badge for a refused undo or a repeated addition", async () => {
    await activeTarget(500);
    const first = (await water(500, "first").expect(201)).body.data.entry.id;
    await water(250, "second").expect(201);
    await undo(first).expect(409);
    await water(500, "first").expect(200);
    assert.equal((await badge("hydration_hero")).earned_on, today);
    // Undoing the newer entry leaves the target reached.
    await undo((await tracker()).latest_entry_id).expect(200);
    assert.equal((await badge("hydration_hero")).earned_on, today);
    assert.equal((await db.collection("audit_events")
      .where("target_id", "==", "client/achievements/hydration_hero").get()).size, 1);
  });

  it("stops at 100 entries a day", async () => {
    const batch = db.batch();
    for (let index = 0; index < 100; index++) {
      batch.set(db.doc(`client_water_intake/client/days/${today}/entries/seed-${index}`), { client_id: "client",
        date: today, amount_ml: 10, recorded_at: Timestamp.now(), sequence: index + 1 });
    }
    await batch.commit();
    await water(250, "over").expect(400);
    assert.equal((await tracker()).total_ml, 1000);
  });
});
