import assert from "node:assert/strict";
import { before, beforeEach, after, describe, it } from "node:test";
import { getAuth, Auth } from "firebase-admin/auth";
import { getFirestore, Firestore, Timestamp } from "firebase-admin/firestore";
import { initializeApp, deleteApp, App } from "firebase-admin/app";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestoreAuditWriter } from "../src/audit";
import { UserRole } from "../src/domain";
import { createFitnepDependencies } from "../src/api_factory";
import { maxPhotoBytes, PrivateRecordsError } from "../src/private_records";
import { listAuditEvents } from "../src/audit_reader";
import { nepalOffsetMinutes } from "../src/nepal_time";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { SupportChatService } from "../src/support_chat";
import {
  type SupportChatAttachmentStorage }
  from "../src/support_chat_attachment_storage";
import { mealPhotoMessageRecord, messageFingerprint, SupportChatMessageService, supportChatMessageId,
  supportChatPhotoMessageId }
  from "../src/support_chat_messages";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
const scheduled = (...food_ids: string[]) => Array.from({ length: 15 }, () => ({ meals: [{ food_ids }] }));
suite("Given Firebase identities, when accounts access protected workflows, then current roles and assignments govern access", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }); auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });
  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/${project}/accounts`, { method: "DELETE" });
    assert.ok(reset.ok, `Could not clear Auth emulator: ${reset.status}`);
    await resetFirestoreEmulator(dbHost!, project);
    tokens = {};
    for (const [uid, role] of [["ceo", "admin"], ["staff", "staff"], ["dietitian", "dietitian"],
      ["client", "client"], ["other", "client"]] as [string, UserRole][]) {
      await auth.createUser({ uid, email: uid + "@fitnep.test", password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      if (role === "client") await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
        age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
      });
      const signedIn = await fetch("http://" + authHost + "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: uid + "@fitnep.test", password: "Password!123", returnSecureToken: true }),
      });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await activatePackage();
  });
  async function activatePackage(clientId = "client") {
    await db.collection("customer_purchases").doc(clientId).collection("purchases").doc("active-package").set({
      is_active: true, purchased_at: Timestamp.fromMillis(Date.now() - 86_400_000),
      expires_at: Timestamp.fromMillis(Date.now() + 86_400_000),
    });
  }
  after(async () => { await deleteApp(app); });
  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  // The app's preference repository audits every change, so direct test changes name the client.
  const clientConsent = { actor: { uid: "client", role: "client" as const }, correlationId: "test-consent-change" };
  const denied = (response: { status: number; body: { code?: string } }, code = "permission-denied") => {
    assert.equal(response.status, 403); assert.equal(response.body.code, code);
  };
  // A client's meal answers belong to one plan version and one Nepal day, so they cannot be changed later,
  // moved to another day or read by another client.
  it("Given daily meals, when terminal statuses are saved, then each stays separate by client, plan version and Nepal date", async context => {
    const offset = nepalOffsetMinutes * 60_000;
    const date = new Date(Date.now() + offset).toISOString().slice(0, 10);
    const dateAt = (days: number) => new Date(Date.parse(date) + days * 86_400_000).toISOString().slice(0, 10);
    const midnight = Date.parse(date) - offset;
    const start = Timestamp.fromMillis(midnight - 1);
    const plan = db.doc("diet_plans/tracking-plan");
    const planData = {
      client_id: "client", status: "published", version: 2, title: "Current plan",
      created_at: Timestamp.fromMillis(midnight - 86_400_000 * 5), published_at: start,
      days: [{ day: 1, meals: [
        { type: "dinner", time: "18:00", foods: [{ name: "Chiura", portion: "1 bowl" }] },
      ] }, { day: 2, meals: [
        { type: "dinner", time: "19:00", foods: [{ name: "Rice", portion: "150 g" }] },
        { type: "breakfast", time: "07:30", foods: [{ name: "Oats", portion: "1 bowl" }] },
      ] }, { day: 3, meals: [
        { type: "dinner", time: "19:30", foods: [{ name: "Dal", portion: "1 cup" }] },
      ] }, { day: 4, meals: [] }],
    };
    await plan.set(planData);
    await db.doc("diet_plans/older-plan").set({ client_id: "client", status: "published", version: 1,
      title: "Older plan", created_at: Timestamp.fromMillis(midnight - 86_400_000) });
    await db.doc("diet_plans/future-plan").set({ ...planData,
      published_at: Timestamp.fromMillis(midnight + 3 * 86_400_000) });

    const path = "/clients/client/daily-meals";
    const read = (selectedDate?: string) => request(api).get(path).set(bearer("client"))
      .query(selectedDate ? { date: selectedDate } : {}).expect(200);
    const update = { plan_id: plan.id, plan_version: 2, scheduled_date: date };
    const write = (fields: Record<string, unknown>, uid = "client") =>
      request(api).put(path).set(bearer(uid)).send({ ...update, ...fields });
    assert.equal((await read()).body.data.plan, null);
    await write({ meal_key: "meal-0", status: "logged" }).expect(400);
    await seedPublicationHistory("client", midnight - 60_000);
    const pending = (await read()).body.data;
    assert.equal(pending.plan.id, plan.id);
    assert.equal(pending.day, 2);
    assert.equal(pending.scheduled_date, date);
    assert.equal(pending.today, date);
    const period = { start: dateAt(-1), end: dateAt(2) };
    assert.deepEqual(pending.plan_period, period);
    assert.deepEqual(pending.statuses, {});

    denied(await request(api).get(path).query({ date: dateAt(-1) }).set(bearer("other")));
    for (const query of [{ date: "2026-02-30" }, { date: "2026-12-01T00:00:00Z" }, { date: [date, date] }]) {
      await request(api).get(path).query(query).set(bearer("client")).expect(400);
    }
    for (const offset of [-2, 2, 3]) {
      const noMealsDate = dateAt(offset);
      assert.deepEqual((await read(noMealsDate)).body.data, {
        plan: null, scheduled_date: noMealsDate, today: date, plan_period: period,
        ...(offset === 2 ? { day: 4 } : {}),
      });
    }
    const historicalStatuses = { "meal-0": "logged" };
    const previousDayClock = context.mock.method(Date, "now", () => midnight - 1);
    try {
      const historical = await write({ meal_key: "meal-0", status: "logged", scheduled_date: dateAt(-1) }).expect(200);
      assert.deepEqual(historical.body.data, { status: "logged", already_recorded: false });
    } finally {
      previousDayClock.mock.restore();
    }
    denied(await write({ meal_key: "meal-0", status: "skipped" }, "other"));
    denied(await write({ meal_key: "meal-0", status: "skipped" }, "dietitian"));
    await write({ meal_key: "meal-0", status: "pending" }).expect(400);
    await write({ meal_key: "meal-2", status: "logged" }).expect(400);
    await write({ meal_key: "meal-0", status: "logged", plan_version: 1 }).expect(400);
    await write({ meal_key: "meal-0", status: "skipped", scheduled_date: dateAt(-1) }).expect(400);
    await write({ meal_key: "meal-0", status: "logged", scheduled_date: dateAt(1) }).expect(400);
    await write({ meal_key: "meal-0", status: "logged", plan_id: "older-plan" }).expect(400);

    const actions = [["meal-0", "logged"], ["meal-1", "skipped"]];
    await Promise.all(actions.map(async ([meal_key, status]) => {
      const responses = await Promise.all([
        write({ meal_key, status }).expect(200),
        write({ meal_key, status }).expect(200),
      ]);
      assert.deepEqual(responses.map(response => response.body.data.status), [status, status]);
      assert.deepEqual(responses.map(response => response.body.data.already_recorded).sort(), [false, true]);
    }));

    const recordsOn = (scheduledDate: string) => db.collection(`client_meal_logs/client/days/${scheduledDate}/plans`).get();
    const records = await recordsOn(date);
    assert.equal(records.size, 1);
    const record = records.docs[0]!;
    assert.equal(record.get("client_id"), "client");
    assert.equal(record.get("plan_id"), plan.id);
    assert.equal(record.get("plan_version"), 2);
    assert.equal(record.get("scheduled_date"), date);
    assert(record.get("updated_at") instanceof Timestamp);
    assert.deepEqual(record.get("statuses"), { "meal-0": "logged", "meal-1": "skipped" });
    for (const [meal_key, status] of actions) {
      const opposite = status === "logged" ? "skipped" : "logged";
      const retry = await write({ meal_key, status: opposite }).expect(200);
      assert.deepEqual(retry.body.data, { status, already_recorded: true });
    }
    assert.deepEqual((await record.ref.get()).data(), record.data());
    const history = await recordsOn(dateAt(-1));
    assert.equal(history.size, 1);
    assert.deepEqual(history.docs[0]!.get("statuses"), historicalStatuses);
    const previous = (await read(dateAt(-1))).body.data;
    assert.equal(previous.scheduled_date, dateAt(-1));
    assert.equal(previous.day, 1);
    assert.equal(previous.plan.days[previous.day - 1].meals[0].foods[0].name, "Chiura");
    assert.deepEqual(previous.statuses, historicalStatuses);
    const next = (await read(dateAt(1))).body.data;
    assert.equal(next.scheduled_date, dateAt(1));
    assert.equal(next.day, 3);
    assert.equal(next.plan.days[next.day - 1].meals[0].foods[0].name, "Dal");
    assert.deepEqual(next.statuses, {});
    assert.deepEqual((await read(date)).body.data.statuses, record.get("statuses"));
    assert.deepEqual((await plan.get()).data(), planData);

    const logUrl = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/${record.ref.path}`;
    assert.equal((await fetch(logUrl, { headers: bearer("client") })).status, 403);

    const otherPlan = db.doc("diet_plans/other-tracking-plan");
    await activatePackage("other");
    await seedPublicationHistory("other", midnight - 60_000);
    await otherPlan.set({ ...planData, client_id: "other" });
    const otherPath = "/clients/other/daily-meals";
    const otherMeal = { ...update, meal_key: "meal-0", status: "skipped" };
    assert.deepEqual((await request(api).get(otherPath).set(bearer("other")).expect(200)).body.data.statuses, {});
    await request(api).put(otherPath).set(bearer("other")).send(otherMeal).expect(400);
    otherMeal.plan_id = otherPlan.id;
    denied(await request(api).get(otherPath).set(bearer("client")));
    denied(await request(api).put(otherPath).set(bearer("client")).send(otherMeal));
    const otherSaved = await request(api).put(otherPath).set(bearer("other")).send(otherMeal).expect(200);
    assert.deepEqual(otherSaved.body.data, { status: "skipped", already_recorded: false });

    const restartedApp = initializeApp({ projectId: project }, "daily-meals-restart");
    try {
      const restartedApi = createNotificationApp(createFitnepDependencies(getAuth(restartedApp), getFirestore(restartedApp)));
      const reloaded = await request(restartedApi).get(path).set(bearer("client")).expect(200);
      assert.deepEqual(reloaded.body.data.statuses, record.get("statuses"));
      const other = await request(restartedApi).get(otherPath).set(bearer("other")).expect(200);
      assert.equal(other.body.data.plan.id, otherPlan.id);
      assert.deepEqual(other.body.data.statuses, { "meal-0": "skipped" });
    } finally {
      await deleteApp(restartedApp);
    }
    await plan.update({ version: 3 });
    await write({ meal_key: "meal-0", status: "logged" }).expect(400);
    assert.deepEqual((await read()).body.data.statuses, {});
  });

  async function extraDietitian(uid: string): Promise<string> {
    await auth.createUser({ uid, email: uid + "@fitnep.test", password: "Password!123", emailVerified: true });
    await auth.setCustomUserClaims(uid, { role: "dietitian" });
    await accounts.provision(await auth.getUser(uid));
    const signedIn = await fetch("http://" + authHost +
      "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: uid + "@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    return (await signedIn.json() as { idToken: string }).idToken;
  }
  const videoBody = (scheduledAt: string) => ({ scheduled_at: scheduledAt, duration_minutes: 30,
    mode: "video", location: "https://meet.example.test/room" });
  // A submitted intake is required before a consultation can be scheduled.
  async function seedSubmittedIntake(clientId: string) {
    await db.doc("client_intakes/" + clientId).set({
      client_id: clientId, version: 1, status: "submitted",
      submitted_at: Timestamp.fromMillis(Date.now() - 3_600_000),
    }, { merge: true });
  }
  async function seedPublicationHistory(clientId = "client", completedAt = Date.now() - 1_800_000) {
    await db.doc("client_intakes/" + clientId).set({
      client_id: clientId, version: 1, status: "submitted",
      submitted_at: Timestamp.fromMillis(completedAt - 1_800_000),
    }, { merge: true });
    await db.doc(`consultations/attended-${clientId}`).set({
      client_id: clientId, status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(completedAt - 900_000),
      completed_at: Timestamp.fromMillis(completedAt),
    });
  }
  // US 41 meal adherence: Nepal dates, plan versions in force each day, counts only.
  const adherenceToday = () => new Date(Date.now() + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);
  const adherenceDate = (days: number) =>
    new Date(Date.parse(adherenceToday()) + days * 86_400_000).toISOString().slice(0, 10);
  /** A Nepal wall-clock time, `days` from today. */
  const adherenceTime = (days: number, hour: number) => Timestamp.fromMillis(
    Date.parse(adherenceToday()) - nepalOffsetMinutes * 60_000 + days * 86_400_000 + hour * 3_600_000);
  const adherenceMeal = (type: string, time: string | null, name: string) =>
    ({ type, ...(time === null ? {} : { time }), foods: [{ name, portion: "1 secret bowl" }] });
  const adherencePlan = "adherence-plan";
  /**
   * Version 1 (two meals a day, five days) published ten days ago; version 2
   * (three meals a day, seven days) four days ago; version 3 only submitted.
   * Version 2's breakfast and dinner are at 00:00 (always due today) and its
   * lunch has no time (upcoming all day), so today's counts never depend on
   * when the test runs.
   */
  async function seedAdherencePlans() {
    await seedPublicationHistory("client", adherenceTime(-15, 8).toMillis());
    const v1Days = Array.from({ length: 5 }, (_, index) => ({ day: index + 1, meals: [
      adherenceMeal("breakfast", "07:30", "Secret oats"), adherenceMeal("dinner", "19:00", "Secret dal")] }));
    const v2Days = Array.from({ length: 7 }, (_, index) => ({ day: index + 1, meals: [
      adherenceMeal("breakfast", "00:00", "Hidden chiura"), adherenceMeal("lunch", null, "Hidden rice"),
      adherenceMeal("dinner", "00:00", "Hidden soup")] }));
    const plan = db.doc(`diet_plans/${adherencePlan}`);
    const content = { client_id: "client", title: "Private plan title", description: "Private plan notes",
      dietitian_name: "Dietitian" };
    await plan.set({ ...content, status: "published", version: 2, days: v2Days,
      created_at: adherenceTime(-11, 8), published_at: adherenceTime(-4, 9) });
    const versions = plan.collection("versions");
    await versions.doc("1").set({ ...content, plan_id: plan.id, status: "published", version: 1, days: v1Days,
      created_at: adherenceTime(-10, 8) });
    // Day-wise versions are saved at submission and marked published later (updated_at).
    await versions.doc("2").set({ ...content, plan_id: plan.id, status: "published", version: 2, days: v2Days,
      created_at: adherenceTime(-5, 8), updated_at: adherenceTime(-4, 9) });
    await versions.doc("3").set({ ...content, plan_id: plan.id, status: "submitted", version: 3,
      days: v2Days.map(day => ({ ...day, meals: day.meals.slice(0, 1) })), created_at: adherenceTime(-1, 8) });
    // Another client's plan and logs never count.
    await db.doc("diet_plans/other-adherence-plan").set({ ...content, client_id: "other", status: "published",
      version: 1, days: v2Days, created_at: adherenceTime(-12, 8), published_at: adherenceTime(-12, 8) });
    const log = (clientId: string, date: string, planId: string, version: number, statuses: Record<string, string>) =>
      db.doc(`client_meal_logs/${clientId}/days/${date}/plans/${planId}:${version}`).set({
        client_id: clientId, scheduled_date: date, plan_id: planId, plan_version: version, statuses,
        updated_at: Timestamp.now() });
    await log("client", adherenceDate(-9), plan.id, 1, { "meal-0": "logged", "meal-1": "skipped" });
    await log("client", adherenceDate(-8), plan.id, 1, { "meal-0": "logged" });
    // Version 2 was not in force six days ago, so this log is ignored.
    await log("client", adherenceDate(-6), plan.id, 2, { "meal-0": "logged", "meal-1": "logged" });
    await log("client", adherenceDate(-3), plan.id, 2, { "meal-0": "logged", "meal-1": "logged", "meal-2": "skipped" });
    await log("client", adherenceDate(0), plan.id, 2, { "meal-0": "logged" });
    await log("other", adherenceDate(-2), "other-adherence-plan", 1, { "meal-0": "logged" });
  }
  const adherenceContent = /Secret|Hidden|Private|portion|foods|meals|title|breakfast|07:30|00:00|meal-0/;
  const todayCounts = { date: adherenceDate(0), has_plan: true, in_progress: true, planned: 3, logged: 1,
    skipped: 0, not_recorded: 1, upcoming: 1, adherence_percent: 50 };

  // Adherence must be judged by the plan the client had on that day, not by a newer one. The answer holds
  // counts only, never foods.
  it("Given changing plan versions, when adherence is summarized, then only counts for the plan in force each Nepal day appear", async () => {
    await seedAdherencePlans();
    const path = "/clients/client/meal-adherence";
    const none = (days: number) => ({ date: adherenceDate(days), has_plan: false, in_progress: days === 0,
      planned: 0, logged: 0, skipped: 0, not_recorded: 0, upcoming: 0, adherence_percent: null });
    // Past days: every planned meal counts, whatever its time.
    const day = (days: number, planned: number, logged: number, skipped: number, percent: number) => ({
      date: adherenceDate(days), has_plan: true, in_progress: false, planned, logged, skipped,
      not_recorded: planned - logged - skipped, upcoming: 0, adherence_percent: percent });
    const response = await request(api).get(path).query({ from: adherenceDate(-12), to: adherenceDate(0) })
      .set(bearer("client")).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    assert.deepEqual(response.body.data, {
      from: adherenceDate(-12), to: adherenceDate(0), today: adherenceToday(), time_zone: "Asia/Kathmandu",
      days: [
        // Before the first publication.
        none(-12), none(-11),
        // Version 1: two meals a day for five days.
        day(-10, 2, 0, 0, 0), day(-9, 2, 1, 1, 50), day(-8, 2, 1, 0, 50), day(-7, 2, 0, 0, 0), day(-6, 2, 0, 0, 0),
        // Version 1 ended; version 2 starts the next day.
        none(-5),
        day(-4, 3, 0, 0, 0), day(-3, 3, 2, 1, 67), day(-2, 3, 0, 0, 0), day(-1, 3, 0, 0, 0),
        // Today, in progress: breakfast logged, dinner due but unrecorded, lunch (no time) upcoming.
        todayCounts,
      ],
    });
    assert.doesNotMatch(JSON.stringify(response.body), adherenceContent);

    // A partial week and a single day.
    const partial = await request(api).get(path).query({ from: adherenceDate(-5), to: adherenceDate(-3) })
      .set(bearer("client")).expect(200);
    assert.deepEqual(partial.body.data.days, [none(-5), day(-4, 3, 0, 0, 0), day(-3, 3, 2, 1, 67)]);
    const single = await request(api).get(path).query({ from: adherenceDate(-9), to: adherenceDate(-9) })
      .set(bearer("client")).expect(200);
    assert.deepEqual(single.body.data.days, [day(-9, 2, 1, 1, 50)]);
    // A client with no published plan gets only no-plan days.
    await seedPublicationHistory("other", adherenceTime(-15, 8).toMillis());
    await db.doc("diet_plans/other-adherence-plan").delete();
    const empty = await request(api).get("/clients/other/meal-adherence")
      .query({ from: adherenceDate(-2), to: adherenceDate(0) }).set(bearer("other")).expect(200);
    assert.deepEqual(empty.body.data.days, [none(-2), none(-1), none(0)]);

    // Invalid requests are refused before anything is read, and never cached.
    const reads = (await db.collection("audit_events").where("action", "==", "health.read").get()).size;
    for (const query of [
      {}, { from: adherenceDate(-1) }, { to: adherenceDate(0) },
      { from: "2026-02-30", to: adherenceDate(0) }, { from: `${adherenceDate(-1)}T00:00:00Z`, to: adherenceDate(0) },
      { from: [adherenceDate(-2), adherenceDate(-1)], to: adherenceDate(0) },
      { from: adherenceDate(0), to: adherenceDate(-1) }, { from: adherenceDate(-1), to: adherenceDate(1) },
      { from: adherenceDate(-90), to: adherenceDate(0) },
      { from: adherenceDate(-1), to: adherenceDate(0), client: "other" },
    ]) {
      const invalid = await request(api).get(path).query(query).set(bearer("client")).expect(400);
      assert.equal(invalid.headers["cache-control"], "no-store");
      assert.equal(invalid.body.data, undefined);
    }
    // Exactly 90 days is allowed.
    const longest = await request(api).get(path).query({ from: adherenceDate(-89), to: adherenceDate(0) })
      .set(bearer("client")).expect(200);
    assert.equal(longest.body.data.days.length, 90);
    assert.equal((await db.collection("audit_events").where("action", "==", "health.read").get()).size, reads + 1);
  });

  // Adherence is for the current care team and only while shared. Neither the admin role nor a place on the
  // team opens it to admins.
  it("Given meal adherence, when accounts request access, then only the client and shared assigned care team qualify", async () => {
    await seedAdherencePlans();
    const path = "/clients/client/meal-adherence";
    const range = { from: adherenceDate(-6), to: adherenceDate(0) };
    const allowed = async (uid: string) => {
      const response = await request(api).get(path).query(range).set(bearer(uid)).expect(200);
      assert.equal(response.headers["cache-control"], "no-store");
      assert.equal(response.body.data.days.length, 7);
      assert.deepEqual(response.body.data.days.at(-1), todayCounts);
    };
    const refused = async (uid: string, code?: string) => {
      const response = await request(api).get(path).query(range).set(bearer(uid));
      denied(response, code);
      assert.equal(response.headers["cache-control"], "no-store");
      assert.equal(response.body.data, undefined);
      assert.doesNotMatch(JSON.stringify(response.body), adherenceContent);
    };
    const share = (enabled: boolean) => request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: enabled, share_meal_adherence: enabled }).expect(200);
    const assign = (dietitianId: string, staffIds: string[]) => request(api).put("/admin/clients/client/assignment")
      .set(bearer("ceo")).send({ dietitian_id: dietitianId, staff_ids: staffIds }).expect(200);
    // The admin is on the care team throughout, and is still refused.
    await assign("dietitian", ["staff", "ceo"]);

    await share(false);
    await allowed("client");
    for (const uid of ["staff", "dietitian"]) await refused(uid, "meal-adherence-sharing-required");
    for (const uid of ["ceo", "other"]) await refused(uid);

    await share(true);
    for (const uid of ["client", "staff", "dietitian"]) await allowed(uid);
    for (const uid of ["ceo", "other"]) await refused(uid);

    // Weight history is restricted to the client and the assigned dietitian.
    await db.doc("client_intakes/client/versions/1").set({ client_id: "client", version: 1,
      submitted_at: adherenceTime(-3, 9), health_information: { weight_kg: 71.5 } });
    const weight = (uid: string) => request(api).get("/clients/client/weight-history").set(bearer(uid));
    for (const uid of ["client", "dietitian"]) {
      assert.deepEqual((await weight(uid).expect(200)).body.data.records.map(
        (record: { details: { weight_kg: number } }) => record.details.weight_kg), [71.5]);
    }
    for (const uid of ["staff", "ceo", "other"]) {
      const response = await weight(uid);
      denied(response);
      assert.equal(response.body.data, undefined);
    }
    await share(false);
    for (const uid of ["staff", "ceo"]) denied(await weight(uid));
    denied(await weight("dietitian"), "nutrition-sharing-required");
    await weight("client").expect(200);
    await share(true);
    const weightEvents = (await db.collection("audit_events").where("target_id", "==", "client/weight-history").get())
      .docs.map(event => event.data());
    const weightCount = (action: string, uid: string) =>
      weightEvents.filter(event => event.action === action && event.actor_id === uid).length;
    assert.deepEqual(["client", "staff", "dietitian"].map(uid => weightCount("health.read", uid)), [2, 0, 1]);
    assert.deepEqual([weightCount("health.read", "ceo"), weightCount("access.denied", "ceo")], [0, 2]);
    for (const event of weightEvents) assert.doesNotMatch(JSON.stringify(event), /71\.5|weight_kg/);
    // Intake permissions are unchanged: the admin on the team still reads the intake record.
    assert.notEqual((await request(api).get("/clients/client/intake").set(bearer("ceo"))).status, 403);

    // Staff removed from the team lose access; the dietitian keeps it.
    await assign("dietitian", ["ceo"]);
    await refused("staff");
    await allowed("dietitian");

    // A replaced dietitian loses access at once; the new one reads.
    await auth.createUser({ uid: "new-dietitian", email: "new-dietitian@fitnep.test", password: "Password!123",
      emailVerified: true });
    await auth.setCustomUserClaims("new-dietitian", { role: "dietitian" });
    await accounts.provision(await auth.getUser("new-dietitian"));
    const signedIn = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`, {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: "new-dietitian@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    tokens["new-dietitian"] = (await signedIn.json() as { idToken: string }).idToken;
    await assign("new-dietitian", ["staff", "ceo"]);
    await refused("dietitian");
    for (const uid of ["new-dietitian", "staff"]) await allowed(uid);

    // Without the client's current privacy acceptance the care team is refused.
    await db.doc("privacy_acceptances/client").update({ policy_version: "1" });
    for (const uid of ["new-dietitian", "staff", "ceo"]) await refused(uid);
    await allowed("client");
    await db.doc("privacy_acceptances/client").update({ policy_version: privacyPolicyVersion });
    await allowed("staff");

    // Deactivated accounts are refused, including the client's own.
    await db.doc("users/staff").update({ account_status: "inactive" });
    await refused("staff");
    await allowed("new-dietitian");
    await db.doc("users/client").update({ account_status: "inactive" });
    await refused("client");

    // Every successful read and every refusal is audited, with identifiers only.
    const events = (await db.collection("audit_events").where("target_id", "==", "client/meal-adherence-summary").get())
      .docs.map(event => event.data());
    const count = (action: string, uid?: string) => events.filter(event => event.action === action &&
      (uid === undefined || event.actor_id === uid)).length;
    assert.equal(count("health.read"), 10);
    assert.equal(count("health.read", "ceo"), 0);
    assert.equal(count("access.denied", "ceo"), 3);
    // Deactivated accounts are refused by sign-in checks before the route runs, so their two refusals
    // are audited against the endpoint (below) rather than this health target.
    assert.equal(count("access.denied"), 11);
    for (const uid of ["staff", "client"]) {
      const logs = await db.collection("audit_logs").where("user_id", "==", uid).where("result", "==", "DENIED").get();
      assert(logs.docs.some(log => log.get("resource") === "private_client_records" &&
        log.get("record_id") === "client"), `${uid} refusal audited`);
      for (const log of logs.docs) assert.doesNotMatch(JSON.stringify(log.data()), adherenceContent);
    }
    const read = events.find(event => event.action === "health.read" && event.actor_id === "staff")!;
    assert.deepEqual(read.record_ids, [adherencePlan]);
    assert.equal(read.client_id, "client");
    for (const event of events) assert.doesNotMatch(JSON.stringify(event), adherenceContent);
    // The other client's refused attempt names this client only as the target.
    assert.equal(count("access.denied", "other"), 2);
  });

  // Each protection must be enough on its own, and a refusal must not reveal a weight.
  it("Given weight history, when consent, assignment or account activity is missing, then denials are audited without weights", async () => {
    const path = "/clients/client/weight-history";
    const weights = /71\.5|72\.25|weight_kg/;
    await db.doc("client_intakes/client/versions/1").set({ client_id: "client", version: 1,
      submitted_at: Timestamp.fromMillis(Date.now() - 3 * 86_400_000), health_information: { weight_kg: 71.5 } });
    await db.doc("client_intakes/client/versions/2").set({ client_id: "client", version: 2,
      submitted_at: Timestamp.fromMillis(Date.now() - 86_400_000), health_information: { weight_kg: 72.25 } });
    const allowed = async (uid: string) => {
      const response = await request(api).get(path).set(bearer(uid)).expect(200);
      assert.deepEqual(response.body.data.records.map((record: { details: { weight_kg: number } }) =>
        record.details.weight_kg), [72.25, 71.5]);
    };
    const refused = async (uid: string) => {
      const response = await request(api).get(path).set(bearer(uid));
      denied(response);
      assert.equal(response.body.data, undefined);
      assert.doesNotMatch(JSON.stringify(response.body), weights);
    };
    const assign = (dietitianId: string, staffIds: string[]) => request(api).put("/admin/clients/client/assignment")
      .set(bearer("ceo")).send({ dietitian_id: dietitianId, staff_ids: staffIds }).expect(200);
    const signUp = async (uid: string, role: UserRole) => {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      const signedIn = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: `${uid}@fitnep.test`, password: "Password!123", returnSecureToken: true }),
      });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    };
    await signUp("new-dietitian", "dietitian");
    await signUp("unassigned-staff", "staff");
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await assign("dietitian", ["staff"]);
    await allowed("dietitian");
    await refused("staff");

    // 1. Without the client's current privacy acceptance the care team is refused; the client still reads.
    await db.doc("privacy_acceptances/client").update({ policy_version: "1" });
    for (const uid of ["staff", "dietitian"]) await refused(uid);
    await allowed("client");
    await db.doc("privacy_acceptances/client").update({ policy_version: privacyPolicyVersion });
    await allowed("dietitian");
    await refused("staff");

    // 2. Staff removed from the team, and staff never on it, are refused; the admin on the team too.
    await assign("dietitian", ["ceo"]);
    for (const uid of ["staff", "unassigned-staff", "ceo"]) await refused(uid);
    await allowed("dietitian");

    // 3. A replaced dietitian is refused at once, and the new one can read.
    await assign("new-dietitian", ["staff", "ceo"]);
    await refused("dietitian");
    await allowed("new-dietitian");
    await refused("staff");

    // 4. Deactivated staff and dietitian are refused, while still assigned.
    await db.doc("users/staff").update({ account_status: "inactive" });
    await refused("staff");
    await allowed("new-dietitian");
    await db.doc("users/new-dietitian").update({ account_status: "inactive" });
    await refused("new-dietitian");
    await allowed("client");

    // 5. Every read and refusal is audited, with identifiers only and never a weight.
    const events = (await db.collection("audit_events").where("target_id", "==", "client/weight-history").get())
      .docs.map(event => event.data());
    const count = (action: string, uid: string) =>
      events.filter(event => event.action === action && event.actor_id === uid).length;
    const uids = ["staff", "dietitian", "new-dietitian", "unassigned-staff", "ceo", "client"];
    assert.deepEqual(uids.map(uid => count("health.read", uid)), [0, 3, 2, 0, 0, 2]);
    assert.deepEqual(uids.map(uid => count("access.denied", uid)), [5, 2, 0, 1, 1, 0]);
    for (const event of events.filter(event => event.action === "access.denied")) {
      assert.equal(event.outcome, "denied");
      assert.equal(event.client_id, "client");
    }
    for (const event of events) assert.doesNotMatch(JSON.stringify(event), weights);
    const logs = (await db.collection("audit_logs").where("result", "==", "DENIED").get()).docs.map(log => log.data());
    const refusedLogs = (uid: string) => logs.filter(log => log.user_id === uid &&
      log.resource === "private_client_records" && log.record_id === "client" && log.action === "view_client_records");
    assert.deepEqual(uids.map(uid => refusedLogs(uid).length), [6, 2, 1, 1, 1, 0]);
    for (const log of logs) assert.doesNotMatch(JSON.stringify(log), weights);
  });

  // Anyone can register, so a role sent by the app must be ignored: everyone starts as a client.
  it("Given a Firebase identity, when registration requests a role, then only the default client role is granted", async () => {
    const identity = await auth.createUser({ uid: "new", email: "new@fitnep.test", password: "Password!123" });
    const [first, second] = await Promise.all([accounts.provision(identity), accounts.provision(identity)]);
    assert.equal(first.role, "client"); assert.deepEqual(first, second);
    const data = (await db.collection("users").doc("new").get()).data()!;
    assert.equal(data.role, "client"); assert(data.created_at instanceof Timestamp);
    for (const role of ["", "owner", null, ["client", "admin"]]) {
      await db.collection("users").doc("client").update({ role });
      denied(await request(api).get("/session").set(bearer("client")));
    }
  });

  // Consent can be withdrawn while a photo is on its way, so it is checked again before the photo is saved or
  // returned.
  it("Given private progress photos, when files are uploaded or downloaded, then consent is checked again", async () => {
    const png = Buffer.from("89504e470d0a1a0a", "hex");
    const assets = new Map<string, Buffer>();
    let onRead: (() => Promise<unknown>) | undefined;
    let onWrite: (() => Promise<unknown>) | undefined;
    const deps = createFitnepDependencies(auth, db, {
      async write(id, bytes) { assets.set(id, bytes); await onWrite?.(); },
      async read(id) { await onRead?.(); return assets.get(id)!; },
    });
    const media = request(createNotificationApp(deps));
    const path = "/clients/client/records/progress-photos";
    await media.put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
    await deps.privacyPreferencesRepository.updateSharing("client",
      { shareNutritionRecords: true, shareMealPhotos: true }, clientConsent);
    await media.post(path).set(bearer("client")).type("png").send(png).expect(403);
    assert.equal(assets.size, 0);
    await deps.privacyPreferencesRepository.updateSharing("client",
      { shareProgressPhotos: true, shareNutritionRecords: false, shareMealPhotos: false }, clientConsent);
    const uploaded = await media.post(path).set(bearer("client")).type("png").send(png).expect(201);
    const detail = `${path}/${uploaded.body.data.record.id}`;
    const preview = `${detail}/photo`;
    for (const uid of ["client", "dietitian"]) {
      await media.get(path).set(bearer(uid)).expect(200);
      await media.get(detail).set(bearer(uid)).expect(200);
      const photo = await media.get(preview).set(bearer(uid))
        .expect("Cache-Control", "no-store").expect(200);
      assert.deepEqual(photo.body, png);
      assert.equal(photo.headers.location, undefined);
    }
    for (const uid of ["other", "staff", "ceo"]) {
      for (const url of [path, detail, preview]) await media.get(url).set(bearer(uid)).expect(403);
      await media.post(path).set(bearer(uid)).type("png").send(png).expect(403);
    }
    onRead = () => deps.privacyPreferencesRepository.updateSharing("client", { shareProgressPhotos: false }, clientConsent);
    await media.get(preview).set(bearer("dietitian")).expect(403);
    onRead = undefined;
    await media.get(preview).set(bearer("client")).expect(200);
    for (const url of [path, detail, preview]) await media.get(url).set(bearer("dietitian")).expect(403);

    await deps.privacyPreferencesRepository.updateSharing("client", { shareProgressPhotos: true }, clientConsent);
    const replacement = await extraDietitian("progress-replacement");
    onRead = async () => {
      await db.doc("client_assignments/client").update({ dietitian_id: "progress-replacement" });
    };
    await media.get(preview).set(bearer("dietitian")).expect(403);
    onRead = undefined;
    await media.get(preview).set("Authorization", "Bearer " + replacement).expect(200);

    const records = db.collection("client_records/client/progress-photos");
    onWrite = () => deps.privacyPreferencesRepository.updateSharing("client", { shareProgressPhotos: false }, clientConsent);
    await media.post(path).set(bearer("client")).type("png").send(png).expect(403);
    assert.equal((await records.get()).size, 1);
  });

  async function seedMealPhotoPlan() {
    const today = new Date(Date.now() + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);
    const publishedAt = Date.parse(today) - nepalOffsetMinutes * 60_000;
    await seedPublicationHistory("client", publishedAt - 86_400_000);
    const meal = { plan_id: "meal-photo-plan", plan_version: 1, scheduled_date: today, meal_key: "meal-0" };
    await db.doc(`diet_plans/${meal.plan_id}`).set({
      client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(publishedAt),
      days: [{ day: 1, meals: [
        { type: "lunch", time: "12:00", foods: [{ name: "Rice", portion: "1 bowl" }] },
        { type: "dinner", time: "18:00", foods: [{ name: "Dal", portion: "1 bowl" }] },
      ] }],
    });
    return meal;
  }
  // Nothing may be stored without the client's consent: no photo, no record and no unfinished upload, also
  // when it is withdrawn during the upload.
  it("Given scheduled meal photos, when uploads are submitted, then only valid photos with owner consent are saved", async () => {
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const path = "/clients/client/records/meal-photos/scheduled";
    const upload = (media: ReturnType<typeof request>, uid = "client", metadata = JSON.stringify(meal),
      key = "scheduled-photo-validation-1") =>
      media.post(path).set(bearer(uid)).set("X-FitNep-Scheduled-Meal", metadata).set("X-FitNep-Upload-Id", key);
    const records = db.collection("client_records/client/meal-photos");
    const pending = db.collection("private_photo_uploads");
    const reviews = db.collection("client_records/client/meal-photo-reviews");
    const assets = new Map<string, Buffer>();
    let withdrawConsent = false;
    let deactivateOwner = false;
    const deps = createFitnepDependencies(auth, db, {
      async write(id, bytes) {
        assets.set(id, bytes);
        if (withdrawConsent) {
          await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
        }
        if (deactivateOwner) await db.doc("users/client").update({ account_status: "inactive" });
      },
      async read(id) {
        const bytes = assets.get(id);
        if (!bytes) throw new PrivateRecordsError(404, "Photo not found.");
        return bytes;
      },
    });
    const media = request(createNotificationApp(deps));

    await media.post(path).type("png").send(png).expect(401);
    denied(await upload(media, "dietitian").type("png").send(png));
    denied(await upload(media, "other").type("png").send(png));
    denied(await upload(media).type("png").send(png), "meal-photo-sharing-required");
    assert.equal(assets.size, 0);
    assert.equal((await pending.get()).size, 0);
    const preferences = await media.patch("/privacy/preferences")
      .set(bearer("client")).send({ share_meal_photos: true }).expect(200);
    assert.equal(preferences.body.data.preferences.share_meal_photos, true);

    await upload(media, "client", "not json").type("png").send(png).expect(400);
    await upload(media, "client", JSON.stringify({ ...meal, meal_key: "meal-2" })).type("png").send(png).expect(400);
    await upload(media).unset("X-FitNep-Upload-Id").type("png").send(png).expect(400);
    await upload(media).set("X-FitNep-Upload-Id", "too-short").type("png").send(png).expect(400);
    await upload(media).type("gif").send(png).expect(400);
    await upload(media).type("png").send(Buffer.from("not a photo")).expect(400);
    await upload(media).type("jpeg").send(png).expect(400);
    const oversized = Buffer.alloc(maxPhotoBytes + 1);
    png.copy(oversized);
    assert.match((await upload(media).type("png").send(oversized).expect(413)).body.error, /512 KiB/);
    assert.equal(assets.size, 0);
    assert.equal((await records.get()).size, 0);
    assert.equal((await pending.get()).size, 0);

    const details = { content_type: "image/png", ...meal };
    const storedLocally = (await upload(request(api), "client", JSON.stringify(meal), "scheduled-photo-local-1")
      .type("png").send(png).expect(201)).body.data.record;
    assert.deepEqual(storedLocally.details, details);
    assert.deepEqual((await records.doc(storedLocally.id).get()).get("photo"), png);
    const storedPrivately = (await upload(media).type("png").send(png).expect(201)).body.data.record;
    const hosted = await records.doc(storedPrivately.id).get();
    assert.deepEqual(storedPrivately.details, details);
    assert.deepEqual(hosted.get("details"), details);
    assert.equal(hosted.get("photo_storage"), "cloudinary");
    assert.equal(hosted.get("photo"), undefined);
    assert.deepEqual(assets.get(storedPrivately.id), png);
    for (const photo of [storedLocally, storedPrivately]) {
      const review = await reviews.doc(photo.id).get();
      assert.deepEqual(review.data(), {
        client_id: "client", photo_id: photo.id, recorded_at: Timestamp.fromDate(new Date(photo.recorded_at)),
        meal, status: "pending",
      });
    }

    await upload(media).type("png").send(png).expect(201);
    assert.equal((await reviews.get()).size, 2);

    withdrawConsent = true;
    denied(await upload(media, "client", JSON.stringify(meal), "scheduled-photo-revoked-1")
      .type("png").send(png), "meal-photo-sharing-required");
    assert.equal((await records.get()).size, 2);
    const staged = (await pending.get()).docs[0]!;
    assert.deepEqual(staged.get("meal"), meal);
    await staged.ref.update({ retry_at: Timestamp.fromMillis(Date.now() - 1000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await records.doc(staged.id).get()).exists, false);
    assert.equal((await reviews.doc(staged.id).get()).exists, false);

    withdrawConsent = false;
    deactivateOwner = true;
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);
    denied(await upload(media, "client", JSON.stringify(meal), "scheduled-photo-inactive-1").type("png").send(png));
    assert.equal((await records.get()).size, 2);
    assert.equal((await reviews.get()).size, 2);
  });
  // Consent must be the client's own, recorded choice. Turning on one kind of sharing must not turn on
  // another.
  it("Given default Support Chat consent, when the owner changes it, then it starts off and each independent change is audited once", async () => {
    const path = "/privacy/preferences";
    const preferences = async (uid: string) =>
      (await request(api).get(path).set(bearer(uid)).expect(200)).body.data.preferences;
    const patch = async (body: Record<string, unknown>) =>
      (await request(api).patch(path).set(bearer("client")).send(body).expect(200)).body.data.preferences;
    const audits = async () => (await db.collection("audit_events")
      .where("action", "==", "privacy.updated").where("client_id", "==", "client").get()).docs
      .map(doc => doc.data()).sort((a, b) => a.occurred_at.toMillis() - b.occurred_at.toMillis() ||
        String(a.target_id).localeCompare(String(b.target_id)));

    // New clients have no stored choices; an existing record without the field reads as off.
    assert.equal((await preferences("client")).share_support_chat, false);
    await db.doc("privacy_preferences/other").set({ share_nutrition_records: true, updated_at: Timestamp.now() });
    const existing = await preferences("other");
    assert.equal(existing.share_support_chat, false);
    assert.equal(existing.share_nutrition_records, true);

    let saved = await patch({ share_support_chat: true });
    assert.deepEqual([saved.share_support_chat, saved.share_meal_photos, saved.share_nutrition_records,
      saved.share_progress_photos, saved.share_activity_data], [true, false, false, false, false]);
    let events = await audits();
    assert.equal(events.length, 1);
    assert.deepEqual(Object.keys(events[0]!).sort(), ["action", "actor_id", "actor_name", "actor_role", "client_id",
      "correlation_id", "id", "occurred_at", "outcome", "status", "target_id", "target_type"]);
    assert.equal(events[0]!.target_id, "client/privacy/share_support_chat");
    assert.equal(events[0]!.target_type, "account");
    assert.equal(events[0]!.status, "enabled");
    assert.equal(events[0]!.actor_id, "client");

    // Submitting current values changes nothing and writes no audit entry.
    const before = (await db.doc("privacy_preferences/client").get()).get("updated_at");
    saved = await patch({ share_support_chat: true, share_meal_photos: false });
    assert.equal(saved.share_support_chat, true);
    assert.equal((await audits()).length, 1);
    assert.ok((await db.doc("privacy_preferences/client").get()).get("updated_at").isEqual(before));

    // Each choice changes on its own; only the changed one is audited.
    saved = await patch({ share_nutrition_records: true, share_support_chat: true });
    assert.deepEqual([saved.share_nutrition_records, saved.share_support_chat, saved.share_meal_photos], [true, true, false]);
    saved = await patch({ share_support_chat: false });
    assert.deepEqual([saved.share_nutrition_records, saved.share_support_chat, saved.share_meal_photos], [true, false, false]);
    saved = await patch({ share_meal_photos: true });
    assert.deepEqual([saved.share_nutrition_records, saved.share_support_chat, saved.share_meal_photos], [true, false, true]);
    saved = await patch({ share_nutrition_records: false });
    assert.deepEqual([saved.share_nutrition_records, saved.share_support_chat, saved.share_meal_photos], [false, false, true]);
    events = await audits();
    assert.deepEqual(events.map(event => [event.target_id, event.status]), [
      ["client/privacy/share_support_chat", "enabled"],
      ["client/privacy/share_nutrition_records", "enabled"],
      ["client/privacy/share_support_chat", "disabled"],
      ["client/privacy/share_meal_photos", "enabled"],
      ["client/privacy/share_nutrition_records", "disabled"],
    ]);
    assert.equal(new Set(events.map(event => event.correlation_id)).size, events.length);
    assert.equal((await db.collection("audit_events").where("action", "==", "privacy.updated")
      .where("client_id", "==", "other").get()).size, 0);
  });
  // Regression protection: meal photos are for the client and assigned staff only, never the dietitian or an
  // admin. Withdrawn consent or a new team ends access at once, even during a download.
  it("Given meal photo metadata and previews, when sharing or assignment changes, then access follows current permissions", async () => {
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const assets = new Map<string, Buffer>();
    let downloads = 0;
    let onDownload: (() => Promise<unknown>) | undefined;
    const deps = createFitnepDependencies(auth, db, {
      async write(id, bytes) { assets.set(id, bytes); },
      async read(id) {
        downloads++;
        const bytes = assets.get(id);
        if (!bytes) throw new PrivateRecordsError(404, "Photo not found.");
        await onDownload?.();
        return bytes;
      },
    });
    const media = request(createNotificationApp(deps));
    const path = "/clients/client/records/meal-photos";
    const assignment = "/admin/clients/client/assignment";
    // The admin is on the care team too, but routine meal photos stay staff-only.
    await media.put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
    assert.deepEqual((await db.doc("client_assignments/client").get()).get("team_member_ids"), ["staff", "ceo"]);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);

    const uploaded = (await media.post(`${path}/scheduled`).set(bearer("client"))
      .set("X-FitNep-Upload-Id", "scheduled-photo-read-check")
      .set("X-FitNep-Scheduled-Meal", JSON.stringify(meal)).type("png").send(png).expect(201)).body.data.record;
    const legacy = (await media.post(path).set(bearer("client")).type("png").send(png).expect(201)).body.data.record;
    const records = db.collection("client_records/client/meal-photos");
    await records.doc(uploaded.id).update({ "details.internal_reference": "storage-only" });
    await records.doc(legacy.id).update({ "details.plan_id": meal.plan_id });
    const detail = `${path}/${uploaded.id}`;
    const preview = `${detail}/photo`;
    const reviewPath = `${detail}/review`;
    const get = (url: string, uid: string) => media.get(url).set(bearer(uid));

    for (const uid of ["client", "staff"]) {
      const list = (await get(path, uid).expect("Cache-Control", "no-store").expect(200)).body.data.records;
      assert.deepEqual(list.find((record: { id: string }) => record.id === uploaded.id), uploaded);
      assert.deepEqual(list.find((record: { id: string }) => record.id === legacy.id), legacy);
      assert.deepEqual((await get(detail, uid).expect(200)).body.data.record, uploaded);
      const photo = await get(preview, uid).expect("Cache-Control", "no-store")
        .expect("X-Content-Type-Options", "nosniff").expect("Content-Type", /image\/png/).expect(200);
      assert.deepEqual(photo.body, png);
      assert.equal(photo.headers.location, undefined);
    }
    const review = { client_id: "client", photo_id: uploaded.id, recorded_at: uploaded.recorded_at, meal, status: "pending" };
    assert.deepEqual((await get(reviewPath, "staff").expect("Cache-Control", "no-store").expect(200)).body.data.review, review);
    const reviews = db.collection("client_records/client/meal-photo-reviews");

    // Support photos that predate the review records without creating a record on read.
    await reviews.doc(uploaded.id).delete();
    assert.deepEqual((await get(reviewPath, "staff").expect(200)).body.data.review, review);
    assert.equal((await reviews.doc(uploaded.id).get()).exists, false);
    const legacyReview = await get(`${path}/${legacy.id}/review`, "staff").expect(200);
    assert.equal(legacyReview.body.data.review.meal, null);
    assert.equal(legacyReview.body.data.review.status, "pending");
    await get(`${path}/missing/review`, "staff").expect(404);
    denied(await get(reviewPath, "client"));
    const firestoreReview = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/${reviews.doc(legacy.id).path}`;
    assert.equal((await fetch(firestoreReview, { headers: bearer("staff") })).status, 403);

    // Neither the assigned dietitian nor an admin on the team can list, open or preview them.
    for (const uid of ["other", "dietitian", "ceo"]) {
      for (const url of [path, detail, preview, reviewPath]) denied(await get(url, uid));
    }
    assert.equal(downloads, 2);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
    for (const url of [path, detail, preview, reviewPath]) denied(await get(url, "staff"));
    assert.equal(downloads, 2);
    await get(preview, "client").expect(200);
    assert.equal(downloads, 3);

    // Removing staff from the current assignment revokes access at once.
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);
    await media.put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: [] }).expect(200);
    for (const url of [path, detail, preview, reviewPath]) {
      denied(await get(url, "dietitian"));
      denied(await get(url, "staff"));
    }
    assert.equal(downloads, 3);

    // A replacement dietitian is refused too; staff added back can read again.
    const replacement = await extraDietitian("replacement-photo-dietitian");
    await media.put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "replacement-photo-dietitian", staff_ids: ["staff"] }).expect(200);
    for (const url of [path, detail, preview, reviewPath]) {
      denied(await media.get(url).set("Authorization", "Bearer " + replacement));
    }
    const current = await get(detail, "staff").expect(200);
    assert.deepEqual(current.body.data.record, uploaded);
    await get(preview, "staff").expect(200);
    assert.equal(downloads, 4);
    onDownload = () => deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
    denied(await get(preview, "staff").expect("Content-Type", /json/));
    assert.equal(downloads, 5);
  });

  // Repeated tries at admin pages can be an attack, so each refusal is logged, but never with the token.
  it("Given clients, staff and dietitians, when they call admin endpoints, then every attempt is denied and logged", async () => {
    for (const uid of ["client", "staff", "dietitian"]) {
      denied(await request(api).get("/admin/users").set(bearer(uid)));
      denied(await request(api).patch("/admin/users/other").set(bearer(uid)).send({ role: "admin" }));
      denied(await request(api).get("/admin/audit-logs").set(bearer(uid)));
    }
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 9);
    for (const log of logs.docs) {
      assert.equal(log.get("result"), "DENIED");
      assert(["client", "staff", "dietitian"].includes(log.get("user_id")));
      assert.equal(log.get("current_role"), log.get("user_id"));
      assert(log.get("timestamp") instanceof Timestamp);
      assert(log.get("action")); assert(log.get("resource"));
      assert.equal(JSON.stringify(log.data()).includes(tokens.client!), false);
    }
    await request(api).get("/admin/users").set(bearer("ceo")).expect(200);
    await request(api).get("/admin/audit-logs").set(bearer("ceo")).expect(200);
  });
  // Nobody may raise their own role, and an admin cannot lock themselves out by accident.
  it("Given an ordinary profile, when a user edits role or status, then self-escalation and protected edits fail", async () => {
    denied(await request(api).patch("/profile/me").set(bearer("client")).send({ role: "admin" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ role: "client" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ account_status: "inactive" }));
    await request(api).patch("/profile/me").set(bearer("client")).send({ full_name: "Updated Client" }).expect(200);
    assert.equal((await accounts.get("client")).role, "client");
    for (const role of [null, "", "CEO", ["client", "staff"]]) {
      await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role }).expect(400);
    }
  });
  // A token stays valid for up to an hour. Taking a role away must work at once, not when the token expires.
  it("Given a role change, when the old token is reused, then the next request applies the new role and both states are audited", async () => {
    const tokenBefore = tokens.staff;
    denied(await request(api).get("/admin/users").set(bearer("staff")));
    denied(await request(api).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "admin" }).expect(200);
    assert.equal(tokens.staff, tokenBefore);
    await request(api).get("/admin/users").set(bearer("staff")).expect(200);
    await request(api).get("/ADMIN/USERS/").set(bearer("staff")).expect(200);
    await request(api).head("/ADMIN/USERS/").set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "client" }).expect(200);
    denied(await request(api).get("/admin/users").set(bearer("staff")));
    denied(await request(api).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(api).head("/ADMIN/USERS/").set(bearer("staff")).expect(403);
    const session = await request(api).get("/session").set(bearer("staff")).expect(200);
    assert.equal(session.body.data.account.role, "client");
    assert(session.body.data.permissions.includes("manage_own_membership"));
    assert(!session.body.data.permissions.includes("manage_user_roles"));
    const logs = await db.collection("audit_logs").where("result", "==", "ALLOWED").get();
    assert.equal(logs.size, 2);
    const changes = logs.docs.map(doc => doc.data());
    assert(changes.some(row => row.previous_role === "staff" && row.new_role === "admin"));
    assert(changes.some(row => row.previous_role === "admin" && row.new_role === "client"));
    for (const row of changes) { assert.equal(row.user_id, "ceo"); assert.equal(row.record_id, "staff"); assert(row.timestamp instanceof Timestamp); }
  });
  // Deactivating must also end direct Firestore access, not only the API.
  it("Given an active account, when it is deactivated and restored, then access stops immediately and resumes on activation", async () => {
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "inactive" }).expect(200);
    denied(await request(api).get("/session").set(bearer("staff")));
    denied(await request(api).get("/notifications").set(bearer("staff")));
    await request(api).head("/NOTIFICATIONS/").set(bearer("staff")).expect(403);
    const ownDoc = "http://" + dbHost + "/v1/projects/" + project + "/databases/(default)/documents/users/staff";
    assert.equal((await fetch(ownDoc, { headers: bearer("staff") })).status, 403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "active" }).expect(200);
    await request(api).get("/session").set(bearer("staff")).expect(200);
  });
  // A health record needs all of these together. A dietitian who changes role loses the old assignment as
  // well.
  it("Given private records, when a read is requested, then assignment, role revision, ownership and consent are checked first", async () => {
    const assignment = "/admin/clients/client/assignment";
    await request(api).put(assignment).set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    const assigned = await request(api).get("/clients/assigned").set(bearer("staff")).expect(200);
    assert.deepEqual(assigned.body.data.clients.map((row: { id: string }) => row.id), ["client"]);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    denied(await request(api).get("/clients/other/profile").set(bearer("staff")));
    const path = "/clients/client/records/nutrition-records";
    await request(api).post(path).set(bearer("client")).send({ food_name: "Rice", calories: 250 }).expect(201);
    await request(api).get(path).set(bearer("client")).expect(200);
    for (const uid of ["other", "staff", "ceo", "dietitian"]) denied(await request(api).get(path).set(bearer(uid)));
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_nutrition_records: true }).expect(200);
    await request(api).get(path).set(bearer("dietitian")).expect(200);
    await request(api).get(path).set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian")));
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ role: "dietitian" }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian"))); // old assignment remains revoked
    await request(api).put(assignment).set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).get(path).set(bearer("dietitian")).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_nutrition_records: false }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian")));
  });
  // Restoring must not rewrite what the client was given. Two restores at the same moment may create one
  // draft only.
  it("Given an older plan, when it is restored, then one new draft appears without changing existing versions or publication", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    const share = (enabled: boolean) => request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: enabled }).expect(200);
    await share(true);
    await Promise.all([
      db.doc("client_intakes/client").set({ client_id: "client", status: "submitted", allergies: [], dietary_restrictions: [] }),
      db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] }),
      db.doc("food_catalog/beans").set({ name: "Beans", allergens: [], restriction_conflicts: [] }),
    ]);
    const original = { title: "Original plan", description: "Rice for lunch", meal_days: scheduled("rice") };
    await seedPublicationHistory();
    const second = { title: "Second plan", description: "Rice and beans",
      meal_days: scheduled("rice", "beans").map(day => ({ meals: [...day.meals, { food_ids: ["beans"] }] })) };
    const path = "/clients/client/diet-plans";
    const created = { id: "legacy-published-history", revision: 1 };
    const initialFoods = [{ id: "rice", name: "Rice" }];
    const updated = { foods: [...initialFoods, { id: "beans", name: "Beans" }] };
    const published = { title: "Updated plan", description: "Updated schedule", meal_days: [],
      foods: [], version: 3, revision: 3, status: "published", dietitian_name: "Dietitian" };
    const plan = db.doc(`diet_plans/${created.id}`);
    const timestamp = Timestamp.now();
    const attribution = { plan_id: created.id, client_id: "client", dietitian_id: "dietitian",
      saved_by_id: "dietitian", saved_by_name: "Dietitian", created_at: timestamp };
    const batch = db.batch();
    // Previously published versions remain restorable through today's API.
    batch.create(plan, { ...attribution, ...published, assigned_by_id: "dietitian", published });
    batch.create(plan.collection("versions").doc("1"),
      { ...attribution, ...original, foods: initialFoods, status: "published", version: 1 });
    batch.create(plan.collection("versions").doc("2"),
      { ...attribution, ...second, ...updated, status: "published", version: 2 });
    batch.create(plan.collection("versions").doc("3"), { ...attribution, ...published });
    await batch.commit();
    const detailPath = `/diet-plans/${created.id}`;
    const historyPath = `${detailPath}/versions`;
    const readPlan = async (uid: string) => (await request(api).get(detailPath).set(bearer(uid)).expect(200)).body.data.diet_plan;
    const restore = (version: number, revision: number, uid = "dietitian") =>
      request(api).post(`${historyPath}/${version}/restore`).set(bearer(uid)).send({ revision });
    const clientPlanBefore = await readPlan("client");
    const versions = db.collection(`diet_plans/${created.id}/versions`).orderBy("version");
    const oldSnapshots = (await versions.get()).docs.map(doc => doc.data());

    for (const uid of ["client", "staff", "ceo"]) denied(await restore(1, published.revision, uid));
    await share(false);
    denied(await restore(1, published.revision));
    await share(true);
    await restore(published.version, published.revision).expect(400);
    await restore(1, created.revision).expect(400);

    const attempts = await Promise.all([restore(2, published.revision), restore(2, published.revision)]);
    assert.deepEqual(attempts.map(result => result.status).sort(), [201, 400]);
    assert.equal(attempts.find(result => result.status === 201)!.body.data.version, 4);
    const restoredSecond = await readPlan("dietitian");
    assert.deepEqual(restoredSecond.meal_days, second.meal_days);
    assert.deepEqual(restoredSecond.foods, updated.foods);
    assert.equal((await restore(1, restoredSecond.revision).expect(201)).body.data.version, 5);
    const draft = await readPlan("dietitian");
    assert.equal(draft.status, "draft");
    assert.equal(draft.revision, published.revision + 2);
    assert.equal(draft.title, original.title);
    assert.equal(draft.description, original.description);
    assert.deepEqual(draft.meal_days, original.meal_days);
    assert.deepEqual(draft.foods, [{ id: "rice", name: "Rice" }]);
    assert.deepEqual(await readPlan("client"), clientPlanBefore);
    const snapshots = (await versions.get()).docs.map(doc => doc.data());
    assert.deepEqual(snapshots.slice(0, 3), oldSnapshots);
    assert.equal(snapshots.length, 5);
    assert.deepEqual(snapshots[3]!.meal_days, oldSnapshots[1]!.meal_days);
    assert.deepEqual(snapshots[3]!.foods, oldSnapshots[1]!.foods);
    assert.equal(snapshots[3]!.restored_from_version_id, "2");
    assert.equal(snapshots[4]!.restored_from_version_id, "1");
    assert.equal(snapshots[4]!.saved_by_id, "dietitian");
    assert.equal(snapshots[4]!.client_id, "client");
    assert(snapshots[4]!.created_at instanceof Timestamp);
    const history = (await request(api).get(historyPath).set(bearer("dietitian")).expect(200)).body.data.versions;
    assert.deepEqual(history.map((entry: { version: number }) => entry.version), [5, 4, 3, 2, 1]);
    assert.equal(history[0].restored_from_version, 1);
    assert.equal(history[0].saved_at, snapshots[4]!.created_at.toDate().toISOString());
    const snapshot = (await request(api).get(`${historyPath}/5`).set(bearer("dietitian")).expect(200)).body.data.diet_plan;
    assert.equal(snapshot.status, "draft");
    assert.equal(snapshot.version, 5);
    assert.equal(snapshot.restored_from_version, 1);
    assert.deepEqual(snapshot.meal_days, original.meal_days);
    assert.equal((await db.collection("audit_events").where("action", "==", "plan.restored").get()).size, 2);

    const submitted = (await request(api).patch(`${path}/${created.id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: draft.revision }).expect(200)).body.data.plan;
    assert.equal(submitted.version, 6);
    assert.match((await restore(1, submitted.revision).expect(400)).body.error, /read-only/);
  });
  // Diet plans are professional advice: only the client's own dietitian writes them.
  it("Given client plans, when accounts request access, then only assigned dietitians write and only authorized accounts read", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    const path = "/clients/client/diet-plans";
    const fields = { title: "Week one", description: "Daily nutrition plan." };
    const draftFields = { ...fields, draft: true, meal_days: scheduled("rice") };
    for (const uid of ["client", "staff", "ceo"]) denied(await request(api).post(path).set(bearer(uid)).send(draftFields));
    denied(await request(api).post("/clients/other/diet-plans").set(bearer("dietitian")).send(draftFields));
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await Promise.all([
      db.doc("client_intakes/client").set({ client_id: "client", status: "submitted", allergies: [], dietary_restrictions: [] }),
      db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] }),
    ]);
    await request(api).post(path).set(bearer("dietitian")).send(fields).expect(400);
    await request(api).post(path).set(bearer("dietitian")).send({ ...fields, draft: false }).expect(400);
    const created = (await request(api).post(path).set(bearer("dietitian")).send(draftFields).expect(201)).body.data.plan;
    const id = created.id as string;
    const edit = (input: object) => request(api).patch(`${path}/${id}`).set(bearer("dietitian")).send(input);
    const act = (uid: string, action: string, revision: number) =>
      request(api).patch(`${path}/${id}`).set(bearer(uid)).send({ action, revision });
    const detail = (uid: string) => request(api).get("/diet-plans/" + id).set(bearer(uid));
    const assignTeam = (staffIds: string[]) => request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: staffIds }).expect(200);
    await assignTeam(["staff", "ceo"]);
    await act("staff", "publish", created.revision).expect(400);
    await edit({ ...fields, revision: created.revision }).expect(400);
    await edit(draftFields).expect(400);
    const submitted = (await act("dietitian", "submit", created.revision).expect(200)).body.data.plan;
    denied(await detail("client"));
    for (const uid of ["dietitian", "ceo", "client"]) denied(await act(uid, "publish", submitted.revision));
    await act("staff", "publish", submitted.revision).expect(400);
    await seedPublicationHistory();
    const published = await act("staff", "publish", submitted.revision).expect(200);
    await act("staff", "publish", submitted.revision).expect(400);
    await edit({ ...draftFields, revision: created.revision }).expect(400);
    await detail("client").expect(200);
    await assignTeam(["staff"]);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: false }).expect(200);
    denied(await detail("dietitian"));
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await request(api).get("/DIET-PLANS/" + id + "/").set(bearer("dietitian")).expect(200);
    const versionPath = `/diet-plans/${id}/versions/1`;
    const openVersion = () => request(api).get(versionPath).set(bearer("dietitian")).expect(200);
    const firstVersion = (await openVersion()).body.data.diet_plan;
    assert.equal(firstVersion.title, fields.title);
    const storedVersions = db.collection(`diet_plans/${id}/versions`).orderBy("version");
    const snapshotsBeforeDraft = (await storedVersions.get()).docs.map(doc => doc.data());
    assert.equal(snapshotsBeforeDraft.length, 2);
    await request(api).head(versionPath).set(bearer("dietitian")).expect(200);
    const directVersion = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/diet_plans/${id}/versions/1`;
    await request(api).patch(versionPath).set(bearer("dietitian")).send(draftFields).expect("Allow", "GET, HEAD").expect(405);
    await request(api).delete(versionPath).set(bearer("dietitian")).expect(405);
    assert.equal((await fetch(`${directVersion}?updateMask.fieldPaths=title`, {
      method: "PATCH", headers: { ...bearer("dietitian"), "Content-Type": "application/json" },
      body: JSON.stringify({ fields: { title: { stringValue: "Overwrite version 1" } } }),
    })).status, 403);
    assert.equal((await fetch(directVersion, { method: "DELETE", headers: bearer("dietitian") })).status, 403);
    const draft = await edit({ ...fields, title: "Next draft", draft: true, revision_reason: "Plan update", revision: published.body.data.plan.revision }).expect(200);
    assert.equal(draft.body.data.plan.version, published.body.data.plan.version + 1);
    assert.deepEqual((await storedVersions.get()).docs.slice(0, -1).map(doc => doc.data()), snapshotsBeforeDraft);
    assert.deepEqual((await openVersion()).body.data.diet_plan, firstVersion);
    const customerPlan = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert.equal(customerPlan.body.data.diet_plan.title, fields.title);
    const legacy = db.doc("diet_plans/legacy");
    await legacy.create({ ...fields, client_id: "client", created_at: Timestamp.now() });
    const legacyHistory = "/diet-plans/legacy/versions";
    const original = await request(api).get(`${legacyHistory}/1`).set(bearer("dietitian")).expect(200);
    await request(api).patch(`${path}/legacy`).set(bearer("dietitian"))
      .send({ ...fields, title: "Legacy draft", draft: true, revision_reason: "Plan update", revision: 1 }).expect(200);
    const preserved = await request(api).get(`${legacyHistory}/1`).set(bearer("dietitian")).expect(200);
    assert.deepEqual(preserved.body.data.diet_plan, original.body.data.diet_plan);
    assert.equal((await legacy.collection("versions").get()).size, 2);
    for (const uid of ["other", "ceo"]) denied(await request(api).get("/diet-plans/" + id).set(bearer(uid)));
    for (const path of ["/clients/client/diet-plans", "/CLIENTS/client/DIET-PLANS/", "/DIET-PLANS/" + id + "/"]) {
      await request(api).get(path).set(bearer("staff")).expect(200);
      await request(api).head(path).set(bearer("staff")).expect(200);
      await request(api).get(path).set(bearer("client")).expect(200);
    }
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: false }).expect(200);
    denied(await request(api).get(legacyHistory).set(bearer("dietitian")), "nutrition-sharing-required");
    for (const uid of ["staff", "dietitian"]) {
      denied(await request(api).get("/diet-plans/" + id).set(bearer(uid)));
      denied(await request(api).get(path).set(bearer(uid)),
        uid === "dietitian" ? "nutrition-sharing-required" : "permission-denied");
    }
  });
  // US32: publishing a reviewed plan. Plans are stored in two layouts with
  // separate write paths, so each rule is checked against both.
  const publicationPlans = "/clients/client/diet-plans";
  const planLayouts = [
    { name: "catalogue", token: "revision", content: () => ({ meal_days: scheduled("rice") }) },
    { name: "day-wise", token: "version", content: () => ({
      days: Array.from({ length: 15 }, () => ({
        meals: [{ title: "Lunch", items: [{ food_id: "bhat-cooked", amount: 150 }] }],
      })),
    }) },
  ] as const;
  type PlanLayout = typeof planLayouts[number];
  type SavedPlan = { id: string; revision: number; version: number; status: string };
  const assignCareTeam = (staffIds: string[]) => request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
    .send({ dietitian_id: "dietitian", staff_ids: staffIds }).expect(200);
  async function preparePublication(completedAt?: number) {
    await assignCareTeam(["staff", "ceo"]);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await db.doc("client_intakes/client").set({ allergies: [], dietary_restrictions: [] });
    await db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] });
    await seedPublicationHistory("client", completedAt);
  }
  const planAction = (layout: PlanLayout, plan: SavedPlan, uid: string, action: string, extra: object = {}) =>
    request(api).patch(`${publicationPlans}/${plan.id}`).set(bearer(uid))
      .send({ action, [layout.token]: plan.revision, ...extra });
  const planActors = { submit: "dietitian", publish: "staff" } as const;
  async function advancePlan(layout: PlanLayout, plan: SavedPlan, ...actions: ("submit" | "publish")[]) {
    let current = plan;
    for (const action of actions) {
      const response = await planAction(layout, current, planActors[action], action).expect(200);
      current = response.body.data.plan;
    }
    return current;
  }
  async function createPlan(layout: PlanLayout, title: string): Promise<SavedPlan> {
    return (await request(api).post(publicationPlans).set(bearer("dietitian"))
      .send({ title, description: "Synthetic plan", draft: true, ...layout.content() }).expect(201)).body.data.plan;
  }
  async function revisePlan(layout: PlanLayout, plan: SavedPlan, title: string): Promise<SavedPlan> {
    return (await request(api).patch(`${publicationPlans}/${plan.id}`).set(bearer("dietitian"))
      .send({ title, description: "Synthetic plan", draft: true, [layout.token]: plan.revision,
        ...(plan.status === "draft" ? {} : { revision_reason: "Plan update" }), ...layout.content() })
      .expect(200)).body.data.plan;
  }
  const storedPlan = async (id: string) => (await db.doc(`diet_plans/${id}`).get()).data()!;
  const clientPlanList = async () =>
    (await request(api).get(publicationPlans).set(bearer("client")).expect(200)).body.data.plans;
  async function publicationEvents(id: string) {
    const [audits, outbox] = await Promise.all(["audit_events", "workflow_outbox"].map(name =>
      db.collection(name).where("target_id", "==", id).where("action", "==", "plan.published").get()));
    return [audits!.size, outbox!.size];
  }

  for (const layout of planLayouts) {
    // Clients must only ever get content that was reviewed exactly as it stands.
    it(`Given US32 ${layout.name} plans, when publication is requested, then only submitted plans qualify`, async () => {
      await preparePublication();
      const refusePublication = async (plan: SavedPlan, status: string) => {
        const before = await storedPlan(plan.id);
        assert.equal(before.status, status);
        const refused = await planAction(layout, plan, "staff", "publish").expect(400);
        assert.match(refused.body.error, /plan status changed/);
        assert.deepEqual(await storedPlan(plan.id), before);
        assert.deepEqual(await publicationEvents(plan.id), [0, 0]);
        assert.deepEqual(await clientPlanList(), []);
        denied(await request(api).get(`/diet-plans/${plan.id}`).set(bearer("client")));
      };
      const draft = await createPlan(layout, "Status checks");
      await refusePublication(draft, "draft");
      const submitted = await advancePlan(layout, draft, "submit");
      const returned = (await planAction(layout, submitted, "staff", "return", { reason: "Add a snack." })
        .expect(200)).body.data.plan;
      await refusePublication(returned, "returned");
      const revised = await revisePlan(layout, returned, "Changed after review");
      await refusePublication(revised, "draft");

      const resubmitted = await advancePlan(layout, revised, "submit");
      // A review opened before the changes cannot publish the new content.
      await planAction(layout, submitted, "staff", "publish").expect(400);
      assert.deepEqual(await publicationEvents(draft.id), [0, 0]);
      const published = await advancePlan(layout, resubmitted, "publish");
      assert.equal(published.status, "published");
      assert.deepEqual(await publicationEvents(published.id), [1, 1]);
    });

    // The review is the last check before a client follows the plan, so it belongs to the assigned staff, not
    // to the author or an admin.
    it(`Given a submitted ${layout.name} plan, when a reviewer publishes or returns it, then only assigned staff succeed`, async () => {
      await preparePublication();
      const reason = "Add a snack on day 2.";
      const draft = await createPlan(layout, "Staff review");
      const reviewEvents = async () => (await db.collection("audit_events").where("target_id", "==", draft.id).get())
        .docs.filter(doc => ["plan.returned", "plan.approved", "plan.published"].includes(doc.get("action")))
        .map(doc => [doc.get("action"), doc.get("actor_id"), doc.get("actor_role")]).sort();
      denied(await planAction(layout, draft, "staff", "submit"));
      const submitted = await advancePlan(layout, draft, "submit");
      const detail = (uid: string) => request(api).get(`/diet-plans/${draft.id}`).set(bearer(uid));
      const review = (await detail("staff").expect(200)).body.data.diet_plan;
      const [key, value] = Object.entries(layout.content())[0]!;
      assert.equal(review.status, "submitted");
      assert.equal(review[key].length, value.length);
      // Staff need the client to open the review screen; nobody else is sent it here.
      assert.equal(review.client_id, "client");
      for (const uid of ["dietitian", "ceo"]) {
        assert.equal("client_id" in (await detail(uid).expect(200)).body.data.diet_plan, false);
      }

      const before = await storedPlan(draft.id);
      const refuseReview = async (uid: string) => {
        denied(await planAction(layout, submitted, uid, "publish"));
        denied(await planAction(layout, submitted, uid, "return", { reason }));
      };
      // "ceo" is an admin on this care team, and still cannot decide.
      for (const uid of ["ceo", "dietitian", "client", "other"]) await refuseReview(uid);
      await assignCareTeam(["ceo"]);
      await refuseReview("staff");
      await assignCareTeam(["staff", "ceo"]);
      for (const invalid of [{}, { reason: "" }, { reason: " " }, { reason: "x".repeat(501) }]) {
        const refused = await planAction(layout, submitted, "staff", "return", invalid).expect(400);
        assert.match(refused.body.error, /Enter a reason/);
      }
      // There is no separate approval step.
      await planAction(layout, submitted, "staff", "approve").expect(400);
      await planAction(layout, { ...submitted, revision: submitted.revision + 1 }, "staff", "publish").expect(400);
      assert.deepEqual(await storedPlan(draft.id), before);
      assert.deepEqual(await reviewEvents(), []);

      const returned = (await planAction(layout, submitted, "staff", "return", { reason }).expect(200)).body.data.plan;
      assert.equal(returned.status, "returned");
      assert.equal((await detail("dietitian").expect(200)).body.data.diet_plan.return_reason, reason);
      denied(await detail("client"));

      const resubmitted = await advancePlan(layout, await revisePlan(layout, returned, "Staff review"), "submit");
      const published = await advancePlan(layout, resubmitted, "publish");
      assert.equal(published.status, "published");
      assert.deepEqual(await reviewEvents(), [["plan.approved", "staff", "staff"],
        ["plan.published", "staff", "staff"], ["plan.returned", "staff", "staff"]]);
      assert.equal((await clientPlanList()).length, 1);
      assert.equal("client_id" in (await detail("client").expect(200)).body.data.diet_plan, false);
      await assignCareTeam(["ceo"]);
      denied(await detail("staff"));
    });
  }

  // Patient safety: allergies can change after a plan was written, so conflicts are checked when it is saved,
  // submitted and published. An accepted conflict needs a written reason, which stays out of the general
  // audit list.
  it("Given a conflicting food, when a plan is saved or sent for review, then conflicts block progress even in saved drafts", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    const path = "/clients/client/diet-plans";
    const options = path + "/food-options";
    const intake = db.doc("client_intakes/client");
    await Promise.all([
      db.doc("food_catalog/peanut-bar").set({ name: "Peanut bar", allergens: ["Peanuts", "Milk"], restriction_conflicts: ["Dairy-free"] }),
      db.doc("food_catalog/egg-toast").set({ name: "Egg toast", allergens: ["Eggs", "Wheat"], restriction_conflicts: [] }),
      db.doc("food_catalog/seasoned-side").set({ name: "Seasoned side", allergens: [], restriction_conflicts: ["Low sodium"] }),
      db.doc("food_catalog/untagged").set({ name: "Incomplete tags", allergens: [] }),
    ]);
    denied(await request(api).get(options).set(bearer("dietitian")), "nutrition-sharing-required");
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    denied(await request(api).get(options).set(bearer("staff")));
    await request(api).get(options).set(bearer("dietitian")).expect(400);
    await intake.set({ client_id: "client", status: "submitted", allergies: ["  PEANUTS; milk "],
      restrictions: { dietary_restrictions: "None" } });
    const catalog = await request(api).get(options).set(bearer("dietitian")).expect(200);
    assert.deepEqual(catalog.body.data.foods, [
      { id: "egg-toast", name: "Egg toast", conflicts: [], restriction_conflicts: [] },
      { id: "peanut-bar", name: "Peanut bar", conflicts: ["Peanuts", "Milk"], restriction_conflicts: [] },
      { id: "seasoned-side", name: "Seasoned side", conflicts: [], restriction_conflicts: [] },
    ]);
    const draft = { title: "Week one", description: "Lunch plan.", draft: true };
    const rejected = await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, food_ids: ["peanut-bar"] }).expect(400);
    assert.match(rejected.body.error, /Allergy conflict detected: Peanut bar contains Peanuts, Milk/);
    await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, food_ids: ["untagged"] }).expect(400);
    assert.equal((await db.collection("diet_plans").get()).size, 0);

    const keep = (reason: string, allergens = ["Peanuts", "Milk"]) => ({
      ...draft, meal_days: scheduled("peanut-bar"),
      food_acknowledgements: [{ food_id: "peanut-bar", allergens, reason }],
    });
    await request(api).post(path).set(bearer("dietitian")).send(keep("   ")).expect(400);
    await request(api).post(path).set(bearer("dietitian")).send(keep("Test reason", ["Peanuts"])).expect(400);
    const kept = await request(api).post(path).set(bearer("dietitian"))
      .send(keep("  Synthetic test reason  ")).expect(201);
    const keptPlan = kept.body.data.plan;
    assert.deepEqual(keptPlan.foods[0].acknowledgement, {
      dietitian_id: "dietitian", allergens: ["Peanuts", "Milk"],
    });
    const audit = db.collection("audit_events").where("action", "==", "plan.allergy_acknowledged");
    const events = await audit.get();
    assert.equal(events.size, 1);
    const event = events.docs[0]!.data();
    assert.equal(event.actor_id, "dietitian");
    assert.equal(event.dietitian_id, "dietitian");
    assert.equal(event.target_id, keptPlan.id);
    assert.equal(event.food_id, "peanut-bar");
    assert.equal(event.revision, keptPlan.revision);
    assert.equal(event.acknowledgement_reason, "Synthetic test reason");
    assert(event.occurred_at instanceof Timestamp);
    const auditFeed = await listAuditEvents(db, { action: "plan.allergy_acknowledged" });
    assert.equal(auditFeed.events.length, 1);
    assert(!JSON.stringify(auditFeed).includes("Synthetic test reason"));
    const submitKept = () => request(api).patch(`${path}/${keptPlan.id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: keptPlan.revision });
    await intake.update({ allergies: ["Peanuts"] });
    await submitKept().expect(400);
    await intake.update({ allergies: ["Peanuts", "Milk"], "restrictions.dietary_restrictions": "Dairy-free" });
    const newRestriction = await submitKept().expect(400);
    assert.match(newRestriction.body.error, /Dietary restriction conflict: Peanut bar conflicts with Dairy-free/);
    await intake.update({ "restrictions.dietary_restrictions": "None" });
    const submittedKept = (await submitKept().expect(200)).body.data.plan;
    assert.equal((await audit.get()).size, 1);
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "ceo"], team_member_role_revisions: { staff: 0, ceo: 0 },
    });
    const publishKept = () => request(api).patch(`${path}/${keptPlan.id}`).set(bearer("staff"))
      .send({ action: "publish", revision: submittedKept.revision });
    await intake.update({ allergies: ["Peanuts"] });
    await publishKept().expect(400);
    await intake.update({ allergies: ["Peanuts", "Milk"] });
    await seedPublicationHistory();
    const publishedKept = (await publishKept().expect(200)).body.data.plan;
    assert.equal(publishedKept.status, "published");
    assert.equal(publishedKept.foods[0].acknowledgement.dietitian_id, "dietitian");
    assert.equal((await audit.get()).size, 1);

    const created = await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, meal_days: scheduled("egg-toast", "seasoned-side") }).expect(201);
    const { id, revision, foods } = created.body.data.plan;
    assert.equal(created.body.data.plan.version, null);
    const historyPath = `/diet-plans/${id}/versions`;
    assert.deepEqual((await request(api).get(historyPath).set(bearer("dietitian")).expect(200)).body.data.versions, []);
    assert.deepEqual(foods, [{ id: "egg-toast", name: "Egg toast" }, { id: "seasoned-side", name: "Seasoned side" }]);
    const submit = () => request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision });
    const stored = db.doc(`diet_plans/${id}`);
    await stored.update({ description: " " });
    assert.match((await submit().expect(400)).body.error, /valid title and description/);
    await stored.update({ description: draft.description });
    await intake.set({ client_id: "client", status: "submitted", allergies: ["Eggs"], dietary_restrictions: [" low   SODIUM "] });
    const blocked = await submit().expect(400);
    assert.match(blocked.body.error, /Allergy conflict detected: Egg toast contains Eggs/);
    assert.match(blocked.body.error, /Dietary restriction conflict: Seasoned side conflicts with Low sodium/);
    assert.equal((await stored.get()).get("status"), "draft");
    assert(!(await db.collection("audit_events").where("target_id", "==", id).get())
      .docs.some(doc => doc.get("action") === "plan.submitted"));
    const revised = await request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ ...draft, revision, meal_days: scheduled("seasoned-side"), food_acknowledgements: [
        { food_id: "seasoned-side", allergens: [], restrictions: ["Low sodium"], reason: "Synthetic test reason" },
      ] }).expect(200);
    assert.deepEqual(revised.body.data.plan.foods, [{ id: "seasoned-side", name: "Seasoned side",
      acknowledgement: { dietitian_id: "dietitian", allergens: [], restrictions: ["Low sodium"] } }]);
    const restrictionAudit = await db.collection("audit_events").where("action", "==", "plan.food_conflict_acknowledged").get();
    assert.equal(restrictionAudit.size, 1);
    assert.equal(restrictionAudit.docs[0]?.get("food_id"), "seasoned-side");
    assert.equal(revised.body.data.plan.version, null);
    assert.equal((await stored.collection("versions").get()).size, 0);
    await submit().expect(400);
    const submitted = await request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: revised.body.data.plan.revision }).expect(200);
    assert.equal(submitted.body.data.plan.status, "submitted");
    assert.equal(submitted.body.data.plan.version, 1);
    const history = await request(api).get(`${historyPath}/1`).set(bearer("dietitian")).expect(200);
    assert.deepEqual(history.body.data.diet_plan.foods, revised.body.data.plan.foods);
  });
  // Everyone can reach Firestore without the app, so its rules must refuse what the API refuses.
  it("Given direct Firestore access, when users escalate roles, read other accounts or alter audits, then all attempts fail", async () => {
    const base = "http://" + dbHost + "/v1/projects/" + project + "/databases/(default)/documents/";
    const headers = { ...bearer("client"), "Content-Type": "application/json" };
    assert.equal((await fetch(base + "users/client", { headers })).status, 403);
    const signal = await fetch(base + "account_access/client", { headers });
    assert.equal(signal.status, 200);
    const signalJson = JSON.stringify(await signal.json());
    assert(!signalJson.includes("full_name") && !signalJson.includes("account_status"));
    assert.equal((await fetch(base + "account_access/other", { headers })).status, 403);
    assert.equal((await fetch(base + "users/other", { headers })).status, 403);
    assert.equal((await fetch(base + "users/client?updateMask.fieldPaths=role", { method: "PATCH", headers,
      body: JSON.stringify({ fields: { role: { stringValue: "admin" } } }) })).status, 403);
    const id = (await db.collection("audit_logs").add({ timestamp: Timestamp.now(), result: "DENIED" })).id;
    for (const method of ["GET", "DELETE", "PATCH"]) {
      assert.equal((await fetch(base + "audit_logs/" + id, { method, headers,
        ...(method === "PATCH" ? { body: JSON.stringify({ fields: { result: { stringValue: "ALLOWED" } } }) } : {}) })).status, 403);
    }
    assert.equal((await accounts.get("client")).role, "client");
  });
  // Without a verified address, anyone could register with somebody else's. Setting up the account stays
  // possible.
  it("Given an unverified email, when the account requests access, then provisioning works but protected data stays private", async () => {
    await auth.updateUser("client", { emailVerified: false });
    // Force a new sign-in so this is a genuine unverified Firebase token.
    const response = await fetch("http://" + authHost + "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: "client@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    tokens.client = (await response.json() as { idToken: string }).idToken;
    for (const path of ["/session", "/SESSION/", "/PROFILE/ME/"]) {
      await request(api).get(path).set(bearer("client")).expect(200);
    }
    await request(api).patch("/PROFILE/ME/").set(bearer("client")).send({ full_name: "Unverified Client" }).expect(200);
    await request(api).post("/AUTHORIZATION/CHECK/").set(bearer("client")).send({ permission: "view_dashboard" }).expect(200);
    denied(await request(api).post("/AUTHORIZATION/CHECK/").set(bearer("client")).send({ permission: "manage_user_roles" }));
    for (const path of ["/notifications", "/NOTIFICATIONS/", "/CLIENTS/client/RECORDS/nutrition-records/"]) {
      denied(await request(api).get(path).set(bearer("client")));
      await request(api).head(path).set(bearer("client")).expect(403);
    }
  });
  // Support Chat rules in the service itself; the tests of its HTTP routes follow below.
  const chatUser = (uid: string) => createFitnepDependencies(auth, db).authVerifier.verifyIdToken(tokens[uid]!);
  const chatAudits = async () => (await db.collection("audit_events").get()).docs
    .filter(event => String(event.get("action")).startsWith("chat."));
  async function extraStaff(uid: string) {
    await auth.createUser({ uid, email: uid + "@fitnep.test", password: "Password!123", emailVerified: true });
    await auth.setCustomUserClaims(uid, { role: "staff" });
    await accounts.provision(await auth.getUser(uid));
    const signedIn = await fetch("http://" + authHost +
      "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: uid + "@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
  }

  // The chat is between the client and their assigned staff. The dietitian needs an escalation, and admins
  // never get in.
  it("Given ordinary Support Chat, when accounts open it, then the client and currently assigned staff have access", async () => {
    const chat = new SupportChatService(db, new FirestoreAuditWriter(db));
    const preferences = new FirestorePrivacyPreferencesRepository(db, new FirestoreAuditWriter(db));
    const consent = (shareSupportChat: boolean) => preferences.updateSharing("client", { shareSupportChat }, clientConsent);
    const tryOpen = (user: Awaited<ReturnType<typeof chatUser>>, clientId = "client") => chat.open(user, clientId);
    const send = (user: Awaited<ReturnType<typeof chatUser>>) =>
      db.runTransaction(tx => chat.authorize(tx, user, "client", "send"));
    const refused = (promise: Promise<unknown>) => assert.rejects(promise, PrivateRecordAuthorizationError);
    await seedMealPhotoPlan();
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
    const client = await chatUser("client"), staff = await chatUser("staff");
    const dietitian = await chatUser("dietitian"), admin = await chatUser("ceo"), other = await chatUser("other");

    // Consent off (the default): the client reads their history but cannot send; staff have no access.
    const locked = await tryOpen(client);
    assert(locked.status === "unlocked" && locked.can_send === false);
    await assert.rejects(send(client), (error: PrivateRecordAuthorizationError) =>
      error instanceof PrivateRecordAuthorizationError && error.disabledSharingChoice === "shareSupportChat");
    await refused(tryOpen(staff));

    await consent(true);
    const opened = await tryOpen(client);
    assert(opened.status === "unlocked" && opened.can_send === true);
    assert.equal((await db.runTransaction(tx => chat.authorize(tx, client, "client", "send"))).canSend, true);
    const forStaff = await tryOpen(staff);
    assert(forStaff.status === "unlocked" && forStaff.can_send === true);
    assert.deepEqual(forStaff.conversation, opened.conversation);
    // The assigned dietitian, an admin on the team and another client are refused.
    for (const user of [dietitian, admin, other]) {
      await refused(tryOpen(user));
      await refused(send(user));
    }
    await refused(tryOpen(client, "other"));

    // Turning consent off after unlock: staff lose access at once; the client still reads.
    await consent(false);
    await refused(tryOpen(staff));
    const history = await tryOpen(client);
    assert(history.status === "unlocked" && history.can_send === false);
    await refused(send(client));
    await consent(true);
    await tryOpen(staff);

    // Removed staff lose access immediately; newly assigned staff need no conversation update.
    const before = (await db.doc("conversations/client").get()).data();
    await extraStaff("new-staff");
    const newStaff = await chatUser("new-staff");
    await refused(tryOpen(newStaff));
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["new-staff", "ceo"] }).expect(200);
    await refused(tryOpen(staff));
    await refused(send(staff));
    assert.equal((await tryOpen(newStaff)).status, "unlocked");
    assert.deepEqual((await db.doc("conversations/client").get()).data(), before);

    // Inactive accounts and stale role revisions are refused.
    await db.doc("users/new-staff").update({ account_status: "inactive" });
    await refused(tryOpen(newStaff));
    await db.doc("users/new-staff").update({ account_status: "active" });
    await tryOpen(newStaff);
    await refused(tryOpen({ ...newStaff, roleRevision: (newStaff.roleRevision ?? 0) + 1 }));
    await refused(tryOpen({ ...client, roleRevision: (client.roleRevision ?? 0) + 1 }));
    await db.doc("client_assignments/client").update({ "team_member_role_revisions.new-staff": 7 });
    await refused(tryOpen(newStaff));
    await db.doc("users/client").update({ account_status: "inactive" });
    await refused(tryOpen(client));
    assert.equal((await chatAudits()).length, 1);
  });

  // Support Chat sending (B4 step 3), over HTTP with real identities.
  let chatRequestCounter = 0;
  const newChatRequestId = () => `chat-request-${String(++chatRequestCounter).padStart(8, "0")}`;
  const sendChat = (uid: string, text: unknown, requestId: unknown = newChatRequestId(), clientId = "client") =>
    request(api).post(`/support-chat/${clientId}/messages`).set(bearer(uid)).send({ text, request_id: requestId });
  const storedMessages = async (clientId = "client") =>
    (await db.collection(`conversations/${clientId}/messages`).orderBy("sequence").get()).docs;
  const sentAudits = async () => (await chatAudits()).filter(event => event.get("action") === "chat.message_sent");
  async function openChat(staffIds = ["staff"], shareSupportChat = true) {
    await seedMealPhotoPlan();
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: staffIds }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: shareSupportChat }).expect(200);
  }
  async function assertNoChatWrites(conversationExists: boolean) {
    assert.equal((await db.doc("conversations/client").get()).exists, conversationExists);
    assert.equal((await storedMessages()).length, 0);
    assert.equal((await sentAudits()).length, 0);
  }

  // The sender comes from the signed-in account, so nobody can write in another person's name.
  it("Given a client and assigned staff, when they send chat messages, then the server supplies sender details", async () => {
    await openChat();
    await db.doc("users/staff").update({ full_name: "Sita Staff" });
    const clientRequest = newChatRequestId();
    const first = await sendChat("client", "  Hello, I had lunch.\r\nCall me on +977 9801234567  ", clientRequest)
      .expect(201);
    const message = first.body.data.message;
    assert.deepEqual(Object.keys(message).sort(),
      ["created_at", "id", "sender_id", "sender_name", "sender_role", "text", "type"]);
    assert.equal(message.id, supportChatMessageId("client", "client", clientRequest));
    assert.equal(message.text, "Hello, I had lunch.\nCall me on +977 9801234567");
    assert.deepEqual([message.sender_id, message.sender_role, message.sender_name],
      ["client", "client", "Client"]);   // no stored name: the role, never the e-mail address
    const second = (await sendChat("staff", "Thanks! Write to staff@example.com 😀").expect(201)).body.data.message;
    assert.deepEqual([second.sender_id, second.sender_role, second.sender_name],
      ["staff", "staff", "Sita Staff"]);
    const third = (await sendChat("client", "Dinner was dal bhat.").expect(201)).body.data.message;
    // Sequences stay internal (B5 privacy fix): 1, 2, 3 in Firestore, never in the response.
    for (const sent of [message, second, third]) assert.equal(sent.sequence, undefined);

    const stored = await storedMessages();
    assert.deepEqual(stored.map(doc => doc.id), [message.id, second.id, third.id]);
    for (const [index, doc] of stored.entries()) {
      const data = doc.data();
      assert.deepEqual(Object.keys(data).sort(), ["client_id", "created_at", "kind", "request_fingerprint",
        "sender_id", "sender_name", "sender_role", "sequence", "text", "type"]);
      assert.equal(data.kind, "support_chat_message");
      assert.equal(data.type, "text");
      assert.equal(data.client_id, "client");
      assert.equal(data.sequence, index + 1);
      assert.equal(data.request_fingerprint, messageFingerprint(data.text));
      assert(data.created_at instanceof Timestamp);
    }
    assert.equal(message.created_at, stored[0]!.get("created_at").toDate().toISOString());
    const conversation = (await db.doc("conversations/client").get()).data()!;
    assert.equal(conversation.kind, "support_chat");
    assert.equal(conversation.unlocked_plan_id, "meal-photo-plan");
    assert.equal(conversation.message_count, 3);
    assert(conversation.last_message_at.isEqual(stored[2]!.get("created_at")));
    assert(conversation.last_client_message_at.isEqual(stored[2]!.get("created_at")));
    assert(conversation.last_staff_message_at.isEqual(stored[1]!.get("created_at")));

    // The first message unlocked the conversation in the same commit: one creation event, then one per message.
    const audits = await chatAudits();
    assert.deepEqual(audits.map(event => event.get("action")).sort(),
      ["chat.conversation_created", "chat.message_sent", "chat.message_sent", "chat.message_sent"]);
    const sent = await sentAudits();
    for (const event of sent) {
      assert.deepEqual(Object.keys(event.data()).sort(), ["action", "actor_id", "actor_name", "actor_role", "client_id",
        "correlation_id", "id", "occurred_at", "outcome", "record_ids", "target_id", "target_type"]);
      assert.equal(event.get("target_type"), "support_chat");
      assert.equal(event.get("target_id"), "client");
      assert.equal(event.get("outcome"), "succeeded");
    }
    assert.deepEqual(sent.map(event => event.get("record_ids")[0]).sort(), [message.id, second.id, third.id].sort());
    const allAudits = JSON.stringify((await db.collection("audit_events").get()).docs.map(doc => doc.data()));
    for (const secret of ["Hello", "lunch", "9801234567", "staff@example.com", "dal bhat", clientRequest,
      ...stored.map(doc => doc.get("request_fingerprint"))]) {
      assert(!allAudits.includes(secret), secret);
    }

    // Sender details in the request are refused, never used.
    for (const extra of [{ sender_id: "staff" }, { sender_role: "staff" }, { sender_name: "Admin" }, { sequence: 9 }]) {
      const response = await request(api).post("/support-chat/client/messages").set(bearer("client"))
        .send({ text: "Spoofed", request_id: newChatRequestId(), ...extra }).expect(400);
      assert.equal(response.body.code, "invalid-argument");
    }
    assert.equal((await storedMessages()).length, 3);
  });

  /** A message as the first, removed deletion route stored it. */
  async function storedDeletion(id: string, scope: "me" | "everyone") {
    const ref = db.doc(`conversations/client/messages/${id}`);
    if (scope === "me") return void await ref.update({ hidden_by_sender: true });
    const { kind, client_id, sender_id, sequence } = (await ref.get()).data()!;
    await ref.set({ kind, client_id, sender_id, sequence, deleted_for_everyone: true });
  }

  // Dietitian escalation (team decisions of 2026-12-24).
  const shareChat = (body: Record<string, unknown> = {}) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_support_chat: true, support_chat_consent_version: 2, ...body });
  const withdrawChat = () => request(api).patch("/privacy/preferences").set(bearer("client"))
    .send({ share_support_chat: false }).expect(200);
  async function openEscalationChat() {
    await openChat();
    await shareChat().expect(200);
  }
  const escalate = (body: Record<string, unknown> = {}, uid = "staff") =>
    request(api).post("/support-chat/client/escalation/escalate").set(bearer(uid))
      .send({ reason: "Trouble with breakfast.", ...body });
  const resolveEscalation = () => request(api).post("/support-chat/client/escalation/resolve")
    .set(bearer("dietitian")).send({ summary: "Reviewed." });
  const markOpened = (uid: string) => request(api).post("/support-chat/client/escalation/in-progress").set(bearer(uid));
  const readThread = (uid: string) => request(api).get("/support-chat/client/messages").set(bearer(uid))
    .query({ include_attachments: "true" });
  const chatIds = async (uid: string) => (await readThread(uid).expect(200)).body.data.messages
    .map((message: { id: string }) => message.id) as string[];
  const escalationOf = async (uid: string) => (await request(api).get("/support-chat/client/escalation")
    .set(bearer(uid)).expect(200)).body.data.escalation;
  const openRequests = async () => (await request(api).get("/support-chat-escalations")
    .set(bearer("dietitian")).expect(200)).body.data.escalations;
  const escalationEvents = async () => (await chatAudits()).filter(event =>
    String(event.get("action")).startsWith("chat.escalat")).map(event => event.data());
  const say = async (uid: string, text: string, replyTo?: string) => (await request(api)
    .post("/support-chat/client/messages").set(bearer(uid)).send({ text, request_id: newChatRequestId(),
      ...(replyTo ? { reply_to_message_id: replyTo } : {}) }).expect(201)).body.data.message.id as string;
  /** Every route that could return or change chat content refuses, and nothing is listed. */
  async function assertDietitianShutOut(messageId: string, uid = "dietitian") {
    const chat = "/support-chat/client";
    for (const response of await Promise.all([
      readThread(uid),
      request(api).get(chat).set(bearer(uid)),
      request(api).get(chat + "/escalation").set(bearer(uid)),
      request(api).get(chat + "/escalation/audit").set(bearer(uid)),
      request(api).get(chat + "/attachments/" + messageId).set(bearer(uid)),
      request(api).get("/conversations/client").set(bearer(uid)),
      request(api).get("/messages/" + messageId).set(bearer(uid)),
      sendChat(uid, "Still here?"),
      request(api).post(chat + "/receipts").set(bearer(uid)).send({ read_ids: [messageId], outgoing_ids: [] }),
      request(api).post(chat + "/escalation/resolve").set(bearer(uid)).send({ summary: "Late." }),
      markOpened(uid),
      escalate({}, uid),
    ])) denied(response);
    const listed = await request(api).get("/support-chat-escalations").set(bearer(uid));
    if (uid === "dietitian") assert.deepEqual(listed.body.data.escalations, []);
    else denied(listed);
  }

  // Clients agreed to share chosen messages with their dietitian, not the whole conversation, so quotes and
  // staff messages must stay hidden too.
  it("Given a chat escalation, when the dietitian opens it, then only selected client messages, direct replies and their own messages appear", async () => {
    await openEscalationChat();
    const routine = await say("client", "Routine message");
    const staffText = await say("staff", "Staff only note");
    const chosen = await say("client", "Breakfast makes me unwell", staffText);
    const second = await say("client", "Can I swap the oats?");
    const messages = db.collection("conversations/client/messages");
    // A photo and a file the client sent, as stored records.
    const base = { kind: "support_chat_message", client_id: "client", sender_id: "client", sender_role: "client",
      sender_name: "Client", created_at: Timestamp.now() };
    const photo = "a".repeat(64), file = "b".repeat(64), deleted = "c".repeat(64);
    await messages.doc(photo).set(mealPhotoMessageRecord({ clientId: "client", sequence: 5, senderName: "Client",
      photoRecordId: "9".repeat(64), contentType: "image/png", meal: null, photoRecordedAt: Timestamp.now(),
      createdAt: Timestamp.now() }));
    await messages.doc(file).set({ ...base, sequence: 6, type: "attachment", attachment: { file_name: "Report.pdf",
      content_type: "application/pdf", size_bytes: 10 }, attachment_asset_id: "d".repeat(64), request_fingerprint: "e".repeat(64) });
    await messages.doc(deleted).set({ kind: "support_chat_message", client_id: "client", sender_id: "client",
      sequence: 7, deleted_for_everyone: true });
    await db.doc("conversations/client").update({ message_count: 7 });

    // Anything but the client's own texts is refused, and a refusal opens nothing.
    for (const message_ids of [[staffText], [photo], [file], [deleted], ["f".repeat(64)], [chosen, staffText],
      [chosen, chosen], "all", ["not-an-id"], [7], Array.from({ length: 21 }, (_, n) => String(n).padStart(64, "0"))]) {
      await escalate({ message_ids }).expect(400);
    }
    await escalate({ include_everything: true }).expect(400);
    assert.deepEqual(await openRequests(), []);
    denied(await readThread("dietitian"));
    assert.equal((await db.collection("notifications").where("type", "==", "support_chat_escalation").get()).size, 0);

    await escalate({ message_ids: [chosen, second] }).expect(200);
    const page = (await readThread("dietitian").expect(200)).body.data.messages;
    assert.deepEqual(page.map((message: { id: string }) => message.id), [chosen, second]);
    // The chosen message answered a staff message: that quote stays hidden.
    for (const secret of ["Routine message", "Staff only note", "Report.pdf", "9".repeat(64)]) {
      assert(!JSON.stringify(page).includes(secret), secret);
    }
    const reply = await say("dietitian", "Try a smaller portion.", chosen);
    const direct = await say("client", "Thank you, I will.", reply);
    await say("client", "Unrelated question");
    await say("client", "Answer for staff", staffText);
    assert.deepEqual(await chatIds("dietitian"), [chosen, second, reply, direct]);
    for (const hidden of [routine, staffText, photo, file]) {
      await request(api).get("/support-chat/client/messages").set(bearer("dietitian")).query({ before: hidden }).expect(400);
      const receipts = await request(api).post("/support-chat/client/receipts").set(bearer("dietitian"))
        .send({ read_ids: [hidden], outgoing_ids: [] }).expect(200);
      assert.deepEqual(receipts.body.data.read_ids, []);
      denied(await request(api).get("/support-chat/client/attachments/" + hidden).set(bearer("dietitian")));
    }
    const state = (await request(api).get("/support-chat/client").set(bearer("dietitian")).expect(200)).body.data.support_chat;
    assert.deepEqual([state.conversation.message_count, state.conversation.last_message_at], [0, null]);
    // The client and staff keep the whole thread; the client reads the reason and how much was shared.
    assert.equal((await chatIds("client")).length, 10);
    const shown = await escalationOf("client");
    assert.deepEqual([shown.reason, shown.shared_message_count, shown.status], ["Trouble with breakfast.", 2, "in_progress"]);

    // The audit log names the messages, never their text or the reason.
    const [event] = await escalationEvents();
    assert.deepEqual([event!.action, event!.actor_id, event!.dietitian_id, event!.record_ids],
      ["chat.escalated", "staff", "dietitian", [chosen, second]]);
    assert(!JSON.stringify(event).includes("breakfast"));

    // Even a wrongly tagged staff message, photo or file is never returned.
    const { escalation_id } = (await db.doc("conversations/client").get()).data()!;
    for (const id of [staffText, photo, file]) await messages.doc(id).update({ escalation_id });
    assert.deepEqual(await chatIds("dietitian"), [chosen, second, reply, direct]);
  });

  // Consent covers only what the client was told. The earlier wording never mentioned the dietitian.
  it("Given outdated consent wording, when a dietitian requests chat history, then fresh consent is required first", async () => {
    // Sharing turned on by an older app, or before versions existed, never named the dietitian.
    await openChat();
    const text = await say("client", "Breakfast makes me unwell");
    const state = async () => (await request(api).get("/support-chat/client").set(bearer("client")).expect(200))
      .body.data.support_chat;
    assert.equal((await state()).consent_update_required, true);
    assert.equal((await escalate({ message_ids: [text] }).expect(409)).body.code, "escalation-consent-required");
    // An escalation opened before the new wording stays shut too.
    await db.doc("conversations/client").update({ dietitian_id: "dietitian", escalation_id: "earlier-escalation",
      escalation_status: "in_progress", escalated_at: Timestamp.now(), escalation_reason: "Earlier concern",
      escalating_staff_uid: "staff" });
    await db.doc(`conversations/client/messages/${text}`).update({ escalation_id: "earlier-escalation" });
    await assertDietitianShutOut(text);
    assert.equal((await chatIds("staff")).length, 1);   // the earlier wording covered support staff

    // Repeating the old choice, another version or a version without sharing is not agreement.
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_support_chat: true }).expect(200);
    for (const body of [{ support_chat_consent_version: 1 }, { support_chat_consent_version: "2" },
      { support_chat_consent_version: 3 }, { share_support_chat: false }, { share_support_chat: undefined }]) {
      await shareChat(body).expect(400);
    }
    await assertDietitianShutOut(text);

    const saved = (await shareChat().expect(200)).body.data.preferences;
    assert.deepEqual([saved.share_support_chat, saved.support_chat_consent_version], [true, 2]);
    assert.equal((await state()).consent_update_required, undefined);
    assert.deepEqual(await chatIds("dietitian"), [text]);
    const events = (await db.collection("audit_events").where("action", "==", "privacy.updated").get()).docs
      .filter(doc => doc.get("target_id") === "client/privacy/share_support_chat").map(doc => doc.data())
      .sort((a, b) => a.occurred_at.toMillis() - b.occurred_at.toMillis());
    assert.deepEqual(events.map(event => [event.status, event.version]), [["enabled", undefined], ["enabled", 2]]);
    await shareChat().expect(200);   // agreeing twice changes nothing
    assert.equal((await db.collection("audit_events").where("action", "==", "privacy.updated").get()).size, 2);
  });

  // Withdrawn consent ends the dietitian's access for good. Agreeing again later applies to new escalations
  // only.
  it("Given an open escalation, when consent is withdrawn, then the escalation closes permanently", async () => {
    await openEscalationChat();
    const text = await say("client", "Breakfast makes me unwell");
    await escalate({ message_ids: [text] }).expect(200);
    const reply = await say("dietitian", "Try a smaller portion.", text);
    await withdrawChat();
    await assertDietitianShutOut(text);
    const stored = (await db.doc("conversations/client").get()).data()!;
    assert.deepEqual([stored.escalation_status, stored.escalation_closed_reason], ["closed", "consent_withdrawn"]);
    assert.equal((await db.doc("privacy_preferences/client").get()).get("support_chat_consent_version"), null);
    // The client keeps the whole history and still sees what happened.
    assert.deepEqual(await chatIds("client"), [text, reply]);
    assert.equal((await escalationOf("client")).status, "closed");
    const events = await escalationEvents();
    assert.deepEqual(events.map(event => event.action).sort(), ["chat.escalated", "chat.escalation_closed"]);
    const closed = events.find(event => event.action === "chat.escalation_closed")!;
    assert.deepEqual([closed.status, closed.actor_id, closed.dietitian_id], ["consent_withdrawn", "client", "dietitian"]);
    const records = await db.collection("conversations/client/escalation_audit").get();
    assert.deepEqual(records.docs.map(doc => doc.get("escalation_status")).sort(), ["closed", "escalated"]);

    // Old-style consent, then the current wording: the closed escalation stays closed.
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_support_chat: true }).expect(200);
    await assertDietitianShutOut(text);
    await shareChat().expect(200);
    await assertDietitianShutOut(text);
    await escalate({ reason: "A new concern." }).expect(200);
    assert.deepEqual(await chatIds("dietitian"), []);
    const [current] = await openRequests();
    assert.equal(current.reason, "A new concern.");
  });

  // The dietitian needs the chat only while a concern is open. A later concern must not reopen an earlier
  // one's messages.
  it("Given a resolved escalation, when a new one opens, then access covers only newly shared messages", async () => {
    await openEscalationChat();
    const first = await say("client", "First concern");
    await escalate({ reason: "First reason", message_ids: [first] }).expect(200);
    const reply = await say("dietitian", "First answer", first);
    await escalate({ reason: "Too early" }).expect(409);
    await resolveEscalation().expect(200);
    await assertDietitianShutOut(first);

    const second = await say("client", "Second concern");
    // A late reply to the earlier dietitian message belongs to no open escalation.
    const late = await say("client", "About your first answer", reply);
    await escalate({ reason: "Second reason", message_ids: [second] }).expect(200);
    assert.deepEqual(await chatIds("dietitian"), [second]);
    const own = (await request(api).get("/support-chat/client/escalation/audit").set(bearer("dietitian")).expect(200))
      .body.data.records;
    // The dietitian's opening of the second one is recorded without repeating its reason.
    assert.deepEqual(own.map((record: { reason: string }) => record.reason), ["", "Second reason"]);
    assert(!JSON.stringify(own).includes("First reason"));
    await resolveEscalation().expect(200);
    // Staff may choose an earlier message again.
    await escalate({ reason: "Third reason", message_ids: [first, late] }).expect(200);
    assert.deepEqual(await chatIds("dietitian"), [first, late]);
    assert.deepEqual((await escalationEvents()).map(event => event.action).sort(), [...Array(3).fill("chat.escalated"),
      ...Array(2).fill("chat.escalation_resolved")]);
  });

  // A concern was shared with one dietitian. Neither a successor nor a return to the team may reopen it.
  it("Given an escalated chat, when the dietitian is reassigned, then their access ends permanently and admins remain excluded", async () => {
    await openEscalationChat();
    const text = await say("client", "Breakfast makes me unwell");
    await escalate({ message_ids: [text] }).expect(200);
    assert.deepEqual(await chatIds("dietitian"), [text]);
    await assertDietitianShutOut(text, "ceo");
    denied(await request(api).patch("/privacy/preferences").set(bearer("ceo")).send({ share_support_chat: true }));

    await auth.createUser({ uid: "dietitian-2", email: "dietitian-2@fitnep.test", password: "Password!123", emailVerified: true });
    await auth.setCustomUserClaims("dietitian-2", { role: "dietitian" });
    await accounts.provision(await auth.getUser("dietitian-2"));
    const second = { uid: "dietitian-2", role: "dietitian" as const,
      roleRevision: (await db.doc("users/dietitian-2").get()).get("role_revision") as number };
    const assign = (dietitian_id: string | null) => request(api).put("/admin/clients/client/assignment")
      .set(bearer("ceo")).send({ dietitian_id, staff_ids: ["staff"] }).expect(200);
    const read = (actor: Parameters<SupportChatMessageService["history"]>[0]) =>
      new SupportChatMessageService(db, new FirestoreAuditWriter(db)).history(actor, "client", {}, "reassignment-check");
    // The same team again changes nothing.
    await assign("dietitian");
    assert.deepEqual(await chatIds("dietitian"), [text]);
    await assign("dietitian-2");
    await assertDietitianShutOut(text);
    await assert.rejects(read(second), PrivateRecordAuthorizationError);
    assert.equal((await db.doc("conversations/client").get()).get("escalation_closed_reason"), "dietitian_changed");
    // Coming back does not bring the earlier escalation back.
    await assign("dietitian");
    await assertDietitianShutOut(text);

    // The same holds for the other assignment route, and for a team with no dietitian.
    await escalate({ message_ids: [text] }).expect(200);
    await request(api).put("/admin/client-assignments/client").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian-2" }).expect(200);
    await assertDietitianShutOut(text);
    assert.equal((await db.doc("conversations/client").get()).get("escalation_status"), "closed");
    await assign("dietitian");
    await escalate({ message_ids: [text] }).expect(200);
    await assign(null);
    await assertDietitianShutOut(text);
    await assign("dietitian-2");
    await escalate({ reason: "For the new dietitian." }).expect(200);
    assert.deepEqual((await read(second)).messages, []);
    await assertDietitianShutOut(text);
  });

  /** Everything a refused deletion must leave alone. Refusals may be audited as denied, never as a deletion. */
  async function deletionSnapshot() {
    const events = (await db.collection("audit_events").get()).docs;
    assert.equal(events.filter(event => event.get("action") === "chat.message_deleted").length, 0);
    return JSON.stringify([(await db.doc("conversations/client").get()).data(),
      (await storedMessages()).map(doc => [doc.id, doc.data()]), (await chatAudits()).length,
      events.filter(event => event.get("outcome") === "succeeded").map(event => event.id).sort()]);
  }
  const deleteForEveryone = (uid: string, id: string) => request(api)
    .patch(`/support-chat/client/messages/${id}`).set(bearer(uid)).send({ action: "delete" });
  /** Tries it as every role: 400 for those who may change messages, 403 for the others. */
  async function assertNoDeletionForEveryone(ids: string[]) {
    const before = await deletionSnapshot();
    for (const uid of ["client", "staff", "other", "dietitian", "ceo"]) for (const id of ids) {
      const refused = await deleteForEveryone(uid, id);
      assert.equal(refused.status, uid === "dietitian" || uid === "ceo" ? 403 : 400, `${uid} ${id}`);
    }
    assert.equal(await deletionSnapshot(), before);
  }

  // Owner decision: a care conversation is a record, so nobody can remove a message from the other side. Old
  // app versions still ask for it.
  it("Given any chat role, when it requests deletion for everyone, then the server refuses", async () => {
    await openEscalationChat();
    const chat = "/support-chat/client";
    const seen = await say("client", "Staff already saw this");
    const unseen = await say("client", "Nobody saw this yet");
    const staffText = await say("staff", "From staff");
    await request(api).post(chat + "/receipts").set(bearer("staff")).send({ read_ids: [seen], outgoing_ids: [] }).expect(200);
    await escalate({ message_ids: [seen] }).expect(200);
    const reply = await say("dietitian", "From the dietitian", seen);
    const ids = [seen, unseen, staffText, reply];
    // The message route has no delete action, whether or not the message was seen.
    await assertNoDeletionForEveryone(ids);
    const before = await deletionSnapshot();
    // The exact requests older app versions send, by every role and for every message, the sender's own included.
    for (const uid of ["client", "staff", "dietitian", "ceo", "other"]) {
      for (const id of ids) for (const scope of ["me", "everyone"]) {
        const refused = await request(api).post(`${chat}/messages/${id}/delete`).set(bearer(uid)).send({ scope });
        assert.equal(refused.status, 404, `${uid} ${scope}`);
      }
      await request(api).delete(`${chat}/messages/${unseen}`).set(bearer(uid)).expect(404);
    }
    // Nor past the server: the Firestore rules deny it too.
    const raw = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/conversations/client/messages/${unseen}`;
    assert.equal((await fetch(raw, { method: "DELETE", headers: bearer("client") })).status, 403);
    assert.equal(await deletionSnapshot(), before);
    assert.deepEqual(await chatIds("client"), ids);
    assert.deepEqual(await chatIds("staff"), ids);
    assert.deepEqual(await chatIds("dietitian"), [seen, reply]);
  });

  // An edit keeps the original text, and it is refused once the time is over. "Delete for me" never changes
  // what others see.
  it("Given a chat message, when a viewer edits or deletes it, then edit deadlines apply and deletion affects only that viewer", async () => {
    await extraStaff("other-staff");
    await openChat(["staff", "other-staff"]);
    const clientMessage = await say("client", "Original text");
    const otherMessage = await say("staff", "Staff reply");
    const change = (uid: string, id: string, action: string, text?: string) =>
      request(api).patch(`/support-chat/client/messages/${id}`).set(bearer(uid)).send({ action, text });
    const saved = db.doc(`conversations/client/messages/${clientMessage}`);
    denied(await change("staff", clientMessage, "edit", "Not the sender"));
    denied(await change("other", clientMessage, "hide"));
    await change("client", clientMessage, "edit", "Updated text").expect(200);
    const projected = (await chatHistory("staff").expect(200)).body.data.messages[0];
    assert.equal(projected.text, "Updated text");
    assert.equal(typeof projected.edited_at, "string");
    assert.equal((await saved.get()).get("text"), "Original text");

    await saved.update({ created_at: Timestamp.fromMillis(Date.now() - 300_000) });
    const expiredEdit = await change("client", clientMessage, "edit", "Too late").expect(409);
    assert.equal(expiredEdit.body.code, "edit-window-closed");

    await change("staff", clientMessage, "hide").expect(200);
    assert.deepEqual(await chatIds("staff"), [otherMessage]);
    assert.deepEqual(await chatIds("other-staff"), [clientMessage, otherMessage]);
    assert.deepEqual(await chatIds("client"), [clientMessage, otherMessage]);
    await change("client", clientMessage, "hide").expect(200);
    assert.deepEqual(await chatIds("client"), [otherMessage]);

    await change("staff", otherMessage, "hide").expect(200);
    assert.deepEqual(await chatIds("staff"), []);
    assert.deepEqual(await chatIds("other-staff"), [clientMessage, otherMessage]);
    assert.deepEqual(await chatIds("client"), [otherMessage]);
    assert.equal((await db.doc(`conversations/client/messages/${otherMessage}`).get()).get("text"), "Staff reply");
  });

  // Messages deleted under the old rules must not come back for people who were told they were gone.
  it("Given legacy deleted chat messages, when deletion support changes, then those messages remain hidden", async () => {
    await openChat();
    const chat = "/support-chat/client";
    const history = (uid: string, before?: string) => request(api).get(chat + "/messages").set(bearer(uid))
      .query(before ? { before } : {}).expect(200);
    const receipts = (uid: string, read_ids: string[] = []) => request(api).post(chat + "/receipts")
      .set(bearer(uid)).send({ read_ids, outgoing_ids: [], visibility_revision: 0 }).expect(200);
    const messageIds = (response: { body: { data: { messages: { id: string }[] } } }) =>
      response.body.data.messages.map(message => message.id);

    const older = await say("client", "Keep this message");
    const requestId = newChatRequestId();
    const withdrawn = (await sendChat("client", "Withdraw this message", requestId).expect(201)).body.data.message.id;
    const hidden = await say("client", "Staff already saw this");
    await receipts("staff", [hidden]);
    // As the earlier version stored "Delete for me" and "Delete for everyone".
    const conversation = db.doc("conversations/client");
    await storedDeletion(hidden, "me");
    await conversation.update({ "sender_visibility_revisions.client": 1 });
    assert.deepEqual(messageIds(await history("client")), [older, withdrawn]);
    assert.deepEqual(messageIds(await history("staff")), [older, withdrawn, hidden]);
    assert.equal((await receipts("staff")).body.data.history_changed, false);
    assert.equal((await receipts("client")).body.data.history_changed, true);

    await storedDeletion(withdrawn, "everyone");
    await conversation.update({ visibility_revision: 1 });
    assert.deepEqual(messageIds(await history("client")), [older]);
    assert.deepEqual(messageIds(await history("staff")), [older, hidden]);
    assert.deepEqual(messageIds(await history("staff", withdrawn)), [older]);
    assert.equal((await receipts("staff")).body.data.history_changed, true);
    assert.equal((await sendChat("client", "Withdraw this message", requestId).expect(409)).body.code, "message-removed");
    const clientState = await request(api).get(chat).set(bearer("client")).expect(200);
    assert.equal(clientState.body.data.support_chat.conversation.message_count, 1);
    const inbox = await request(api).post("/support-chat/unread").set(bearer("staff"))
      .send({ client_ids: ["client"], include_summaries: true }).expect(200);
    assert.equal(inbox.body.data.summaries[0].unread_count, 1);
    assert.equal(inbox.body.data.summaries[0].latest.preview, "Staff already saw this");
  });

  // The later version only marked a message as removed. No remaining action may bring it back.
  it("Given messages previously deleted for everyone, when chat loads, then they remain hidden", async () => {
    await openChat();
    const older = await say("client", "Keep this message");
    const requestId = newChatRequestId();
    const removed = (await sendChat("client", "Removed for everyone", requestId).expect(201)).body.data.message.id;
    const newer = await say("staff", "Staff reply");
    // That action kept the whole message and only marked it.
    const ref = db.doc(`conversations/client/messages/${removed}`);
    await ref.update({ deleted_for_everyone: true });
    await db.doc("conversations/client").update({ visibility_revision: 1 });
    const kept = (await ref.get()).data();
    assert.equal(kept?.text, "Removed for everyone");

    for (const uid of ["client", "staff"]) {
      assert.deepEqual(await chatIds(uid), [older, newer]);
      // Still a valid place to continue reading from.
      const page = await request(api).get("/support-chat/client/messages").set(bearer(uid))
        .query({ before: removed }).expect(200);
      assert.deepEqual(page.body.data.messages.map((message: { id: string }) => message.id), [older]);
      // No remaining action finds it, so none can bring it back.
      for (const body of [{ action: "hide" }, { action: "edit", text: "Back again" }]) {
        await request(api).patch(`/support-chat/client/messages/${removed}`).set(bearer(uid)).send(body).expect(404);
      }
      await deleteForEveryone(uid, removed).expect(400);
    }
    assert.equal((await sendChat("client", "Removed for everyone", requestId).expect(409)).body.code, "message-removed");
    const inbox = await request(api).post("/support-chat/unread").set(bearer("staff"))
      .send({ client_ids: ["client"], include_summaries: true }).expect(200);
    assert.equal(inbox.body.data.summaries[0].unread_count, 1);
    assert.deepEqual((await ref.get()).data(), kept);
  });

  // Being on the team once is not enough: access ends with the assignment or the account.
  it("Given a chat sender, when they submit a message, then only the client and active assigned staff succeed", async () => {
    await openChat(["staff", "ceo"]);
    await extraStaff("other-staff");
    const before = await db.doc("conversations/client").get();
    // The dietitian and an admin are refused even on the care team; another client and unassigned staff too.
    for (const uid of ["dietitian", "ceo", "other", "other-staff"]) {
      denied(await sendChat(uid, "Hello"));
    }
    denied(await sendChat("client", "Hello", newChatRequestId(), "other"));
    // Removed staff lose access at once.
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["other-staff"] }).expect(200);
    denied(await sendChat("staff", "Hello"));
    await sendChat("other-staff", "Hello from the new team").expect(201);
    // Inactive accounts are refused.
    await db.doc("users/other-staff").update({ account_status: "inactive" });
    denied(await sendChat("other-staff", "Hello"));
    assert.equal(before.exists, false);
    assert.equal((await storedMessages()).length, 1);
    assert.equal((await sentAudits()).length, 1);
    await request(api).post("/support-chat/bad.id/messages").set(bearer("client"))
      .send({ text: "Hello", request_id: newChatRequestId() }).expect(400);
  });

  // The client gave two separate consents, so one must never stand in for the other.
  it("Given a client message, when the client sends it, then chat consent is required independently of meal photos", async () => {
    await openChat(["staff"], false);
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const upload = (key: string) => request(api).post("/clients/client/records/meal-photos/scheduled")
      .set(bearer("client")).set("X-FitNep-Scheduled-Meal", JSON.stringify(meal)).set("X-FitNep-Upload-Id", key)
      .type("png").send(png);
    const patch = (body: Record<string, unknown>) =>
      request(api).patch("/privacy/preferences").set(bearer("client")).send(body).expect(200);

    // Support Chat consent off, meal photos on: photos upload, the client cannot send and staff are refused.
    await patch({ share_meal_photos: true });
    await upload("chat-send-photo-00001").expect(201);
    denied(await sendChat("client", "Hello"), "support-chat-sharing-required");
    denied(await sendChat("staff", "Hello"));
    // The refused texts wrote nothing; the photo alone unlocked the chat and became its message (B5).
    assert.deepEqual((await storedMessages()).map(doc => doc.get("type")), ["meal_photo"]);
    assert.equal((await sentAudits()).length, 1);
    // Support Chat consent on, meal photos off: messages send, photos are refused.
    await patch({ share_support_chat: true, share_meal_photos: false });
    await sendChat("client", "Hello").expect(201);
    await sendChat("staff", "Hi there").expect(201);
    denied(await upload("chat-send-photo-00002"), "meal-photo-sharing-required");
    // Turning Support Chat consent off again stops sending at once; meal photos follow their own choice.
    await patch({ share_support_chat: false, share_meal_photos: true });
    denied(await sendChat("client", "Again"), "support-chat-sharing-required");
    denied(await sendChat("staff", "Again"));
    await upload("chat-send-photo-00003").expect(201);
    // Two texts, plus (B5) one chat message per saved meal photo, whatever the Support Chat consent.
    const stored = await storedMessages();
    assert.equal(stored.filter(doc => doc.get("type") === "text").length, 2);
    assert.equal(stored.filter(doc => doc.get("type") === "meal_photo").length, 2);
    assert.equal((await sentAudits()).length, 4);
    assert.equal((await db.collection("client_records/client/meal-photos").get()).size, 2);
  });

  // The chat opens with the first published plan. An early request must not create the conversation itself.
  it("Given locked Support Chat, when a message is sent, then the request fails without creating a record", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: true }).expect(200);
    for (const uid of ["client", "staff"]) {
      const response = await sendChat(uid, "Hello").expect(409);
      assert.deepEqual(response.body, { code: "support-chat-locked",
        error: "Support Chat opens after your first diet plan is published." });
    }
    await assertNoChatWrites(false);
    assert.equal((await chatAudits()).length, 0);
  });

  // Regression protection: after a lost answer the app sends the message again. It must not appear twice, and
  // a reused ID must not replace the first text.
  it("Given a saved message ID, when a request repeats, then identical text returns the message and different text fails", async () => {
    await openChat();
    const requestId = newChatRequestId();
    const first = (await sendChat("client", "Hello", requestId).expect(201)).body.data.message;
    for (let attempt = 0; attempt < 5; attempt++) {
      assert.deepEqual((await sendChat("client", "  Hello\r\n", requestId).expect(200)).body.data.message, first);
    }
    const conflict = await sendChat("client", "Hello again", requestId).expect(409);
    assert.deepEqual(conflict.body, { code: "request-conflict", error: "This message was already sent with different text." });
    // The same request ID from another sender is a different message.
    const staffMessage = (await sendChat("staff", "Hello", requestId).expect(201)).body.data.message;
    assert.notEqual(staffMessage.id, first.id);
    const stored = await storedMessages();
    assert.deepEqual(stored.map(doc => [doc.id, doc.get("text")]), [[first.id, "Hello"], [staffMessage.id, "Hello"]]);
    assert.equal((await sentAudits()).length, 2);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), 2);
  });

  // Support Chat state and history (B4 step 5).
  const chatHistory = (uid: string, query: Record<string, string> = {}, clientId = "client") =>
    request(api).get(`/support-chat/${clientId}/messages`).query(query).set(bearer(uid));
  const readAudits = async () => (await chatAudits()).filter(event => event.get("action") === "chat.read");
  /** The stored sequences of API messages (the API itself no longer returns them). */
  const sequencesOf = (messages: { id: string }[]) => Promise.all(messages.map(async message =>
    (await db.doc(`conversations/client/messages/${message.id}`).get()).get("sequence") as number));

  const chatPng = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
  function chatAttachmentApi(write: SupportChatAttachmentStorage["write"],
    read: SupportChatAttachmentStorage["read"] = async () => { throw new Error("Unexpected download."); }) {
    return request(createNotificationApp({ ...createFitnepDependencies(auth, db), chatAttachmentStorage: { read, write } }));
  }

  const sendAttachment = (target: ReturnType<typeof chatAttachmentApi>, uid: string, key: string,
    name = "Care notes.png", bytes = chatPng) =>
    target.post("/support-chat/client/attachments").set(bearer(uid)).set("X-FitNep-Upload-Id", key)
      .set("X-FitNep-File-Name", encodeURIComponent(name)).type("image/png").send(bytes);

  // A file removed under the old rules must not be readable by its address or return through a repeated
  // upload.
  it("Given a deleted attachment, when download or upload is retried, then the file remains inaccessible", async () => {
    await openChat();
    let downloads = 0;
    const media = chatAttachmentApi(
      async (_id, fileName, _contentType, bytes) => ({
        file_name: fileName, content_type: "image/png", size_bytes: bytes.length,
      }),
      async () => {
        downloads++;
        return chatPng;
      },
    );
    const key = newChatRequestId();
    const message = (await sendAttachment(media, "staff", key).expect(201)).body.data.message;
    await storedDeletion(message.id, "everyone");
    await media.get(`/support-chat/client/attachments/${message.id}`).set(bearer("client")).expect(404);
    assert.equal(downloads, 0);
    const retry = await sendAttachment(media, "staff", key).expect(409);
    assert.equal(retry.body.code, "message-removed");
  });

  // The same owner decision holds for files and photos, and the client's photo record always stays.
  it("Given an attachment or meal photo, when deletion is requested, then global deletion fails and attachment hiding stays private", async () => {
    await openChat();
    await shareMealPhotos();
    const media = chatAttachmentApi(async (_id, fileName, _contentType, bytes) => ({
      file_name: fileName, content_type: "image/png", size_bytes: bytes.length,
    }), async () => chatPng);
    const send = async (uid: string) =>
      (await sendAttachment(media, uid, newChatRequestId()).expect(201)).body.data.message.id as string;
    const fromClient = await send("client"), fromStaff = await send("staff");
    const record = (await plainPhoto().expect(201)).body.data.record;
    const photo = supportChatPhotoMessageId("client", record.id);
    const ids = [fromClient, fromStaff, photo];
    await assertNoDeletionForEveryone(ids);
    for (const uid of ["client", "staff"]) assert.deepEqual(await chatIds(uid), ids);
    await media.get(`/support-chat/client/attachments/${fromClient}`).set(bearer("staff")).expect(200);

    await request(api).patch(`/support-chat/client/messages/${fromClient}`).set(bearer("client"))
      .send({ action: "hide" }).expect(200);
    assert.deepEqual(await chatIds("client"), [fromStaff, photo]);
    assert.deepEqual(await chatIds("staff"), ids);
    await request(api).patch(`/support-chat/client/messages/${fromStaff}`).set(bearer("staff"))
      .send({ action: "hide" }).expect(200);
    assert.deepEqual(await chatIds("client"), [fromStaff, photo]);
    assert.deepEqual(await chatIds("staff"), [fromClient, photo]);
    assert.equal((await photoRecords()).length, 1);
  });

  // Regression protection: hiding a photo for oneself once hid it from everybody.
  it("Given a meal photo, when staff or a client choose Delete for me, then only that viewer loses access", async () => {
    await extraStaff("other-staff");
    await openChat(["staff", "other-staff"]);
    await shareMealPhotos();
    const text = await say("client", "Lunch is ready");
    const addPhoto = async (index: number) => supportChatPhotoMessageId("client",
      (await plainPhoto(otherPng(index)).expect(201)).body.data.record.id);
    const byClient = await addPhoto(1), byStaff = await addPhoto(2);
    const all = [text, byClient, byStaff];
    const viewers = ["client", "staff", "other-staff"];
    const seen = async () => Object.fromEntries(await Promise.all(viewers.map(async uid => [uid, await chatIds(uid)])));
    const hide = (uid: string, id: string) => request(api).patch(`/support-chat/client/messages/${id}`)
      .set(bearer(uid)).send({ action: "hide" });
    const recordData = async () => JSON.stringify((await photoRecords()).map(doc => [doc.id, doc.data()]));
    const records = await recordData();
    assert.deepEqual(await seen(), { client: all, staff: all, "other-staff": all });

    await hide("client", byClient).expect(200);
    assert.deepEqual(await seen(), { client: [text, byStaff], staff: all, "other-staff": all });
    await hide("staff", byStaff).expect(200);
    assert.deepEqual(await seen(), { client: [text, byStaff], staff: [text, byClient], "other-staff": all });

    // The others still get the same photo details, counts, receipts and pages, but never who hid it.
    const history = await readThread("other-staff").expect(200);
    const stored = (await photoMessages()).find(doc => doc.id === byClient)!;
    assert.equal(history.body.data.messages[1].photo.record_id, stored.get("photo_record_id"));
    assert(!JSON.stringify(history.body).includes("hidden_"));
    const inbox = async (uid: string) => (await request(api).post("/support-chat/unread").set(bearer(uid))
      .send({ client_ids: ["client"], include_summaries: true }).expect(200)).body.data.summaries[0];
    assert.deepEqual([(await inbox("staff")).unread_count, (await inbox("other-staff")).unread_count], [2, 3]);
    const older = await request(api).get("/support-chat/client/messages").set(bearer("other-staff"))
      .query({ before: byStaff }).expect(200);
    assert.deepEqual(older.body.data.messages.map((message: { id: string }) => message.id), [text, byClient]);
    const read = await request(api).post("/support-chat/client/receipts").set(bearer("other-staff"))
      .send({ read_ids: [byClient], outgoing_ids: [] }).expect(200);
    assert.deepEqual(read.body.data.read_ids, [byClient]);
    assert.deepEqual(await seen(), { client: [text, byStaff], staff: [text, byClient], "other-staff": all });

    // Hiding again, or for a second person, never shows it to someone who hid it.
    await hide("client", byClient).expect(404);
    await hide("other-staff", byClient).expect(200);
    assert.deepEqual(await seen(), { client: [text, byStaff], staff: [text, byClient], "other-staff": [text, byStaff] });

    // Permissions and photo sharing still decide first, and the photo records were never touched.
    denied(await hide("other", byClient));
    denied(await hide("dietitian", byClient));
    denied(await readThread("dietitian"));
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_meal_photos: false }).expect(200);
    assert.deepEqual(await seen(), { client: [text, byStaff], staff: [text], "other-staff": [text] });
    await hide("staff", byClient).expect(404);
    assert.equal(await recordData(), records);
  });

  // Photos hidden by that earlier mistake must come back without changing the stored data.
  it("Given a photo hidden globally by mistake, when the chat reloads, then only viewers who hid it still miss it", async () => {
    await openChat();
    await shareMealPhotos();
    const addPhoto = async (index: number) => supportChatPhotoMessageId("client",
      (await plainPhoto(otherPng(index)).expect(201)).body.data.record.id);
    const byClient = await addPhoto(1), byStaff = await addPhoto(2), byBoth = await addPhoto(3), first = await addPhoto(4);
    // Exactly what the earlier versions stored, without any repair of the data.
    const messages = db.collection("conversations/client/messages");
    await messages.doc(byClient).update({ hidden_for: ["client"] });
    await messages.doc(byStaff).update({ hidden_for: ["staff"], read_by_recipient: true });
    await messages.doc(byBoth).update({ hidden_for: ["client", "staff"] });
    await storedDeletion(first, "me");
    await db.doc("conversations/client").update({ sender_visibility_revisions: { client: 3, staff: 2 } });
    const before = JSON.stringify((await storedMessages()).map(doc => [doc.id, doc.data()]));
    assert.deepEqual(await chatIds("client"), [byStaff]);
    assert.deepEqual(await chatIds("staff"), [byClient, first]);
    assert.equal(JSON.stringify((await storedMessages()).map(doc => [doc.id, doc.data()])), before);
  });

  // A file may hold health information: it must not be cached, its storage address must not leak, and refused
  // requests must not even read it.
  it("Given a chat attachment, when a download is requested, then only the client and assigned staff receive it with private headers", async () => {
    await openChat();
    const name = "आहार.png";
    let assetId: string | undefined;
    let storageReads = 0;
    const media = chatAttachmentApi(async (id, fileName, _contentType, bytes) => {
      assetId = id;
      return { file_name: fileName, content_type: "image/png", size_bytes: bytes.length };
    }, async (id, details) => {
      assert.equal(id, assetId);
      assert.deepEqual(details, { file_name: name, content_type: "image/png", size_bytes: chatPng.length });
      storageReads++;
      return chatPng;
    });
    const message = (await sendAttachment(media, "client", newChatRequestId(), name).expect(201)).body.data.message;
    const path = `/support-chat/client/attachments/${message.id}`;
    const download = (uid: string) => media.get(path).set(bearer(uid));
    await media.get(path).expect(401);
    await media.head(path).expect(401);
    for (const uid of ["other", "dietitian", "ceo"]) denied(await download(uid));
    denied(await media.get(`/support-chat/other/attachments/${message.id}`).set(bearer("client")));
    await media.get("/support-chat/client/attachments/invalid").set(bearer("client")).expect(400);
    const unknown = `/support-chat/client/attachments/${"a".repeat(64)}`;
    await media.get(unknown).set(bearer("client")).expect(404);
    const text = (await sendChat("client", "Care notes").expect(201)).body.data.message;
    await media.get(`/support-chat/client/attachments/${text.id}`).set(bearer("client")).expect(404);
    assert.equal(storageReads, 0);

    for (const uid of ["client", "staff"]) {
      const response = await download(uid).expect("Cache-Control", "no-store")
        .expect("X-Content-Type-Options", "nosniff").expect("Content-Type", "image/png").expect(200);
      assert.deepEqual(response.body, chatPng);
      const disposition = response.headers["content-disposition"];
      assert(typeof disposition === "string");
      assert.match(disposition, /^attachment;/);
      assert(disposition.includes(`filename*=UTF-8''${encodeURIComponent(name)}`));
      assert.equal(response.headers.location, undefined);
      assert(!JSON.stringify(response.headers).includes(assetId!));
    }
    assert.equal(storageReads, 2);
    const reads = await readAudits();
    assert.deepEqual(reads.map(event => event.get("actor_id")).sort(), ["client", "staff"]);
    for (const event of reads) {
      assert.deepEqual(event.get("record_ids"), [message.id]);
      assert(!JSON.stringify(event.data()).includes(name));
      assert(!JSON.stringify(event.data()).includes(assetId!));
    }

    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: false }).expect(200);
    const blocked = await download("client").expect(403);
    assert.deepEqual(blocked.body, {
      code: "support-chat-sharing-required", error: "Turn on Support Chat in Privacy preferences to download attachments.",
    });
    denied(await download("staff"));
    assert.equal(storageReads, 2);
    assert.equal((await readAudits()).length, 2);
  });

  // Meal photos in Support Chat (B5 step 2): every new meal-photo record gets one message in the same commit.
  const otherPng = (index: number) => Buffer.concat([chatPng, Buffer.from([index])]);
  const scheduledPhoto = (key: string, meal: object, bytes = chatPng, target = request(api)) =>
    target.post("/clients/client/records/meal-photos/scheduled").set(bearer("client"))
      .set("X-FitNep-Upload-Id", key).set("X-FitNep-Scheduled-Meal", JSON.stringify(meal)).type("png").send(bytes);
  const plainPhoto = (bytes = chatPng, target = request(api)) =>
    target.post("/clients/client/records/meal-photos").set(bearer("client")).type("png").send(bytes);
  const photoMessages = async () => (await storedMessages()).filter(doc => doc.get("type") === "meal_photo");
  const photoRecords = async () => (await db.collection("client_records/client/meal-photos").get()).docs;
  const shareMealPhotos = () => request(api).patch("/privacy/preferences").set(bearer("client"))
    .send({ share_meal_photos: true }).expect(200);

  // Meal photos in Support Chat history (B5 step 3).
  const sharing = (body: Record<string, boolean>) =>
    request(api).patch("/privacy/preferences").set(bearer("client")).send(body).expect(200);
  const historyTypes = async (uid: string) => ((await chatHistory(uid).expect(200)).body.data.messages as
    { type: string; text?: string }[]).map(message => message.type === "text" ? message.text : "photo");

  // Without photo consent staff must not learn that a photo exists: their page, its cursor and the audit
  // entry hold the text messages only. The client always sees everything.
  it("Given text and photo messages, when staff read client chat, then photos require both consents", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    await sendChat("client", "Here is my lunch").expect(201);
    const lunch = (await scheduledPhoto("chat-history-photo-001", meal).expect(201)).body.data.record;
    await sendChat("staff", "Nice portion").expect(201);
    const snack = (await plainPhoto(otherPng(30)).expect(201)).body.data.record;
    await sendChat("client", "And a snack").expect(201);

    // Client and staff with both consents: all five, in order, with the approved photo shape.
    for (const uid of ["client", "staff"]) {
      const messages = (await chatHistory(uid).expect(200)).body.data.messages;
      assert.deepEqual(await sequencesOf(messages), [1, 2, 3, 4, 5]);
      assert(messages.every((message: { sequence?: number }) => message.sequence === undefined));
      assert.deepEqual(messages.map((message: { type: string }) => message.type),
        ["text", "meal_photo", "text", "meal_photo", "text"]);
      const photo = messages[1];
      assert.deepEqual(Object.keys(photo).sort(),
        ["created_at", "id", "photo", "sender_id", "sender_name", "sender_role", "type"]);
      assert.deepEqual(photo.photo, { record_id: lunch.id, content_type: "image/png", meal, recorded_at: lunch.recorded_at });
      assert.equal(messages[3].photo.meal, null);
      assert.equal(messages[3].photo.record_id, snack.id);
      assert.equal(messages[0].type, "text");
      assert(!JSON.stringify(messages).includes("fingerprint"));
      assert(!JSON.stringify(messages).includes(chatPng.toString("base64")));
    }
    // The image itself comes only from the existing audited route.
    await request(api).get(`/clients/client/records/meal-photos/${lunch.id}/photo`).set(bearer("staff")).expect(200);

    // Share meal photos off: staff get the texts only, with no trace of the photos; the client keeps everything.
    await sharing({ share_meal_photos: false });
    const auditsBefore = new Set((await readAudits()).map(event => event.id));
    const staffPage = (await chatHistory("staff").expect(200)).body;
    assert.deepEqual(staffPage.data.messages.map((message: { text: string }) => message.text),
      ["Here is my lunch", "Nice portion", "And a snack"]);
    assert.equal(staffPage.data.next_before, null);
    const staffJson = JSON.stringify(staffPage);
    for (const hidden of ["meal_photo", "photo", lunch.id, snack.id, "meal-photo-plan", meal.meal_key, "scheduled_date",
      "image/png", supportChatPhotoMessageId("client", lunch.id), supportChatPhotoMessageId("client", snack.id)]) {
      assert(!staffJson.includes(hidden), hidden);
    }
    assert.equal((await request(api).get(`/clients/client/records/meal-photos/${lunch.id}/photo`).set(bearer("staff"))).status, 403);
    assert.deepEqual(await historyTypes("client"), ["Here is my lunch", "photo", "Nice portion", "photo", "And a snack"]);
    // The staff read's audit names only the visible text messages.
    const staffRead = (await readAudits()).filter(event => !auditsBefore.has(event.id) && event.get("actor_id") === "staff");
    assert.equal(staffRead.length, 1);
    const textIds = (await storedMessages()).filter(doc => doc.get("type") === "text").map(doc => doc.id).sort();
    assert.deepEqual([...staffRead[0]!.get("record_ids")].sort(), textIds);
    const audits = JSON.stringify((await db.collection("audit_events").get()).docs
      .filter(doc => String(doc.get("action")).startsWith("chat.")).map(doc => doc.data()));
    for (const secret of ["Here is my lunch", "Nice portion", "And a snack", lunch.id, snack.id, meal.meal_key]) {
      assert(!audits.includes(secret), secret);
    }

    // Nutrition-record sharing changes nothing either way.
    await sharing({ share_nutrition_records: false });
    assert.deepEqual(await historyTypes("staff"), ["Here is my lunch", "Nice portion", "And a snack"]);
    await sharing({ share_meal_photos: true, share_nutrition_records: true });
    assert.deepEqual(await historyTypes("staff"), ["Here is my lunch", "photo", "Nice portion", "photo", "And a snack"]);
    await sharing({ share_nutrition_records: false });
    assert.deepEqual(await historyTypes("staff"), ["Here is my lunch", "photo", "Nice portion", "photo", "And a snack"]);

    // Support Chat consent off: staff are refused; the client still reads everything, also with meal photos off.
    await sharing({ share_support_chat: false });
    denied(await chatHistory("staff"));
    assert.deepEqual(await historyTypes("client"), ["Here is my lunch", "photo", "Nice portion", "photo", "And a snack"]);
    await sharing({ share_meal_photos: false });
    assert.deepEqual(await historyTypes("client"), ["Here is my lunch", "photo", "Nice portion", "photo", "And a snack"]);
    // The dietitian, admins, unassigned and inactive staff stay refused.
    await sharing({ share_support_chat: true, share_meal_photos: true });
    await extraStaff("other-staff");
    for (const uid of ["dietitian", "ceo", "other", "other-staff"]) denied(await chatHistory(uid));
    await db.doc("users/staff").update({ account_status: "inactive" });
    denied(await chatHistory("staff"));
  });

  // Payments are for the client and those who verify them. Being on the care team does not open them.
  it("Given workflow records, when accounts request financial data, then ownership is checked and only owners or authorized business admins qualify", async () => {
    const data = { sender_id: "staff", recipient_id: "client", assignee_id: "client",
      participant_ids: ["client", "other"], title: "Protected record", body: "Record details" };
    for (const collection of ["payments", "tasks", "conversations", "messages"]) {
      await db.collection(collection).doc("record").set(data);
    }
    for (const collection of ["payments", "tasks", "conversations"]) {
      denied(await request(api).get("/" + collection + "/record").set(bearer("staff")));
    }
    denied(await request(api).get("/messages/record").set(bearer("staff")));
    denied(await request(api).get("/conversations/record").set(bearer("client"))); // two client owners are ambiguous
    await db.collection("messages").doc("record").update({ client_id: "client" });
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await request(api).get("/messages/record").set(bearer("staff")).expect(200);
    await request(api).get("/payments/record").set(bearer("client")).expect(200);
    await request(api).get("/payments/record").set(bearer("ceo")).expect(200);
  });
  // An assignment ends when an account is deactivated. Reactivating it must not quietly bring back access to
  // health records.
  it("Given a client without a package, when assignment changes, then assignment succeeds and both APIs deny stale dietitian grants", async () => {
    const legacy = "/admin/clients/client/assignment";
    const current = "/admin/client-assignments/client";
    const team = { dietitian_id: "dietitian", staff_ids: ["staff"] };
    await db.doc("customer_purchases/client/purchases/active-package").delete();
    const eligible = await request(api).get(current + "/eligibility").set(bearer("ceo")).expect(200);
    assert.equal(eligible.body.data.eligibility.package_status, "none");
    assert.equal(eligible.body.data.eligibility.can_assign, true);
    await request(api).put(legacy).set(bearer("ceo")).send(team).expect(200);
    const version = (await db.doc("client_assignments/client").get()).get("version");
    await request(api).put(current).set(bearer("ceo")).send({ dietitian_id: "dietitian" }).expect(200);
    assert.equal((await db.doc("client_assignments/client").get()).get("version"), version);
    assert.deepEqual((await db.doc("client_assignments/client").get()).get("team_member_ids"), ["staff"]);
    await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")).expect(200);
    const counts = async () => (await request(api).get("/admin/client-assignments/dietitian-counts")
      .set(bearer("ceo")).expect(200)).body.data.counts;
    assert.deepEqual(await counts(), { dietitian: 1 });
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    assert.deepEqual(await counts(), {});
    const inactiveProfile = await request(api).get("/admin/clients/client").set(bearer("ceo")).expect(200);
    assert.equal(inactiveProfile.body.data.client.assignedDietitianId, "");
    denied(await request(api).get("/clients/client/profile").set(bearer("staff")));
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo"))
      .send({ account_status: "active" }).expect(200);
    assert.deepEqual(await counts(), {}); // reactivation cannot revive the old grant
    denied(await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")));
    await request(api).put(current).set(bearer("ceo")).send({ dietitian_id: "dietitian" }).expect(200);
    assert.deepEqual(await counts(), { dietitian: 1 });
    assert.deepEqual((await db.doc("client_assignments/client").get()).get("team_member_ids"), []);
    denied(await request(api).get("/clients/client/profile").set(bearer("staff")));
    await request(api).put(legacy).set(bearer("ceo")).send(team).expect(200);
    await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")).expect(200);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    assert.deepEqual(await counts(), {});
    denied(await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")));
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "active" }).expect(200);
    assert.deepEqual(await counts(), {});
  });
  // Only the assigned dietitian plans consultations, and a cancelled one must not count as a finished
  // onboarding step.
  it("Given a care team, when consultations are scheduled and cancelled, then the team sees both changes", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/dietitian").update({ full_name: "Assigned Dietitian" });
    const scheduledAt = new Date(Date.now() + 2 * 86_400_000).toISOString();
    const body = { scheduled_at: scheduledAt, duration_minutes: 45, mode: "video",
      location: "https://meet.example.test/room", notes: "Bring your intake notes." };

    denied(await request(api).post("/clients/client/consultations").set(bearer("staff")).send(body));
    denied(await request(api).post("/clients/client/consultations").set(bearer("other")).send(body));
    const past = await request(api).post("/clients/client/consultations").set(bearer("dietitian"))
      .send({ ...body, scheduled_at: new Date(Date.now() - 3_600_000).toISOString() });
    assert.equal(past.status, 400);

    const created = await request(api).post("/clients/client/consultations").set(bearer("dietitian"))
      .send(body).expect(201);
    const consultation = created.body.data.consultation;
    assert.equal(consultation.status, "scheduled");
    assert.equal(consultation.mode, "video");
    assert.equal(consultation.duration_minutes, 45);
    assert.equal(consultation.dietitian_name, "Assigned Dietitian");

    const own = await request(api).get("/consultations/me").set(bearer("client")).expect(200);
    assert.equal(own.body.data.consultations.length, 1);
    assert.equal(own.body.data.consultations[0].id, consultation.id);
    assert.equal(own.body.data.consultations[0].dietitian_name, "Assigned Dietitian");
    denied(await request(api).get("/consultations/me").set(bearer("dietitian")));
    denied(await request(api).get("/clients/client/consultations").set(bearer("staff")));
    const admin = await request(api).get("/clients/client/consultations").set(bearer("ceo")).expect(200);
    assert.equal(admin.body.data.consultations.length, 1);
    const assigned = await request(api).get("/clients/client/consultations").set(bearer("dietitian")).expect(200);
    assert.equal(assigned.body.data.consultations.length, 1);

    const detail = await request(api).get("/consultations/" + consultation.id)
      .set(bearer("client")).expect(200);
    assert.equal(detail.body.data.consultation.id, consultation.id);
    assert.equal(detail.body.data.consultation.dietitian_name, "Assigned Dietitian");
    await request(api).get("/consultations/" + consultation.id).set(bearer("dietitian")).expect(200);
    await request(api).get("/consultations/" + consultation.id).set(bearer("ceo")).expect(200);
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("other")));
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("staff")));
    await request(api).get("/consultations/missing-consultation").set(bearer("client")).expect(404);

    const progress = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(progress.body.data.onboarding.steps[4].state, "in_progress");

    const rescheduledAt = new Date(Date.now() + 3 * 86_400_000).toISOString();
    const rescheduled = await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("dietitian")).send({ ...body, scheduled_at: rescheduledAt }).expect(200);
    assert.equal(rescheduled.body.data.consultation.scheduled_at, rescheduledAt);
    const notifications = await db.collection("notifications").where("recipient_id", "==", "client").get();
    assert.equal(notifications.docs.filter(doc => doc.get("type") === "consultation").length, 2);

    const cancelled = await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);
    assert.equal(cancelled.body.data.consultation.status, "cancelled");
    const after = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(after.body.data.onboarding.steps[4].state, "not_started");
    denied(await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("staff")).send({ status: "cancelled" }));
    // A cancelled consultation is still readable by its owner, while an
    // unassigned dietitian can no longer open it.
    await request(api).get("/consultations/" + consultation.id).set(bearer("client")).expect(200);
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: null, staff_ids: [] }).expect(200);
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("dietitian")));
  });
  // A completed consultation allows a plan to be published, so it cannot be recorded early, by someone else,
  // twice or after a cancellation.
  it("Given a scheduled consultation, when completion is requested, then only the assigned dietitian succeeds", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    const day = 86_400_000;
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + day).toISOString())).expect(201);
    const id: string = created.body.data.consultation.id;
    const secondDietitian = await extraDietitian("completion-dietitian");

    for (const uid of ["client", "staff", "ceo", "other"]) {
      denied(await request(api).patch("/consultations/" + id).set(bearer(uid))
        .send({ status: "completed" }));
    }
    denied(await request(api).patch("/consultations/" + id)
      .set({ Authorization: "Bearer " + secondDietitian }).send({ status: "completed" }));
    const mixed = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed", duration_minutes: 60 });
    assert.equal(mixed.status, 400);
    await request(api).get("/consultations/" + id).set(bearer("client"))
      .expect(res => assert.equal(res.body.data.consultation.status, "scheduled"));

    // A future appointment cannot be closed before it happens.
    const early = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed", notes: "Too early to record an outcome" });
    assert.equal(early.status, 409);
    assert.equal((await request(api).get("/consultations/" + id).set(bearer("client")))
      .body.data.consultation.status, "scheduled");
    await db.doc("consultations/" + id).update({
      scheduled_at: Timestamp.fromDate(new Date(Date.now() - 3_600_000)),
    });

    const notes = "Reviewed progress.\nAgreed to update the meal plan.";
    const completed = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed", notes }).expect(200);
    assert.equal(completed.body.data.consultation.status, "completed");
    assert.equal(completed.body.data.consultation.completed_by, "dietitian");
    assert.equal(completed.body.data.consultation.notes, notes);
    assert.equal(typeof completed.body.data.consultation.completed_at, "string");
    const stored = await db.doc("consultations/" + id).get();
    assert(stored.get("completed_at") instanceof Timestamp);
    assert.equal(stored.get("completed_by"), "dietitian");
    assert.equal(stored.get("notes"), notes);

    // Completing finishes the consultation step and keeps it finished.
    const progress = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(progress.body.data.onboarding.steps[4].state, "completed");

    const repeat = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" });
    assert.equal(repeat.status, 409);
    const cancelCompleted = await request(api).patch("/consultations/" + id)
      .set(bearer("dietitian")).send({ status: "cancelled" });
    assert.equal(cancelCompleted.status, 409);

    // A cancelled consultation can never be marked completed.
    const second = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + 2 * day).toISOString())).expect(201);
    await request(api).patch("/consultations/" + second.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);
    const cancelThenComplete = await request(api).patch("/consultations/" + second.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "completed" });
    assert.equal(cancelThenComplete.status, 409);
  });
});
