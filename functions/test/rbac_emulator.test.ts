import assert from "node:assert/strict";
import { before, beforeEach, after, describe, it } from "node:test";
import { getAuth, Auth } from "firebase-admin/auth";
import { getFirestore, Firestore, Timestamp } from "firebase-admin/firestore";
import { initializeApp, deleteApp, App } from "firebase-admin/app";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { AuditUnavailableError, FirestoreAuditWriter } from "../src/audit";
import { ClientAssignmentAlreadyExistsError } from "../src/client_assignment_service";
import { UserRole } from "../src/domain";
import { createFitnepApi, createFitnepDependencies } from "../src/api_factory";
import { maxPhotoBytes, PrivateRecordsError } from "../src/private_records";
import { listAuditEvents } from "../src/audit_reader";
import { nepalOffsetMinutes } from "../src/nepal_time";
import { buildPlanReturnedNotification } from "../src/plan_review_notifications";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";
import { requireClientScheduledMeal } from "../src/client_daily_meals";
import { PermissionDeniedError } from "../src/authorization_policy";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { SupportChatService } from "../src/support_chat";
import { firstValidPublication } from "../src/support_chat_unlock";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const automaticDelivery = process.env.FITNEP_RUN_TRIGGER_TESTS === "true";
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
const scheduled = (...food_ids: string[]) => Array.from({ length: 15 }, () => ({ meals: [{ food_ids }] }));
suite("RBAC with real Firebase identities, Firestore transactions and rules", () => {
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
  it("daily-meals saves independent terminal statuses, scoped to the client, plan version and Nepal date", async context => {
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

  it("distinguishes no assigned plan from invalid daily-meals authentication", async () => {
    await db.doc("diet_plans/other-client").set({ client_id: "other", status: "published", version: 1,
      published_at: Timestamp.now(), meal_days: scheduled("rice") });
    await db.doc("diet_plans/unpublished-client").set({ client_id: "client", status: "draft", version: 1,
      created_at: Timestamp.now(), meal_days: scheduled("rice") });
    const path = "/clients/client/daily-meals";
    await request(api).get(path).expect(401);
    await request(api).get(path).set("Authorization", "Bearer invalid-test-token").expect(401);
    const { data } = (await request(api).get(path).set(bearer("client")).expect(200)).body;
    assert.deepEqual(data, { scheduled_date: data.today, today: data.today, plan_period: null, plan: null });
  });

  it("keeps meals hidden when the plan publication timestamp is missing or invalid", async () => {
    await seedPublicationHistory();
    const plan = db.doc("diet_plans/missing-start");
    for (const dates of [{}, { published_at: "invalid", created_at: Timestamp.now() }]) {
      await plan.set({ client_id: "client", status: "published", version: 1,
        days: [{ day: 1, meals: [{ type: "breakfast", time: "07:00", foods: [{ name: "Oats", portion: "1 bowl" }] }] }],
        ...dates });
      const response = await request(api).get("/clients/client/daily-meals").set(bearer("client")).expect(200);
      assert.equal(response.body.data.day, undefined);
      assert.equal(response.body.data.plan_period, null);
      assert.equal(response.body.data.plan, null);
    }
  });

  it("keeps future publications out of the client's meal schedule", async () => {
    await seedPublicationHistory();
    const startMillis = Date.now() + 2 * 86_400_000;
    const dateAt = (days: number) => new Date(startMillis + nepalOffsetMinutes * 60_000 + days * 86_400_000)
      .toISOString().slice(0, 10);
    const period = { start: dateAt(0), end: dateAt(14) };
    await db.doc("diet_plans/upcoming").set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(startMillis), meal_days: scheduled("rice") });
    for (const date of [undefined, period.start]) {
      const response = await request(api).get("/clients/client/daily-meals").set(bearer("client"))
        .query(date ? { date } : {}).expect(200);
      const { today } = response.body.data;
      assert.ok(today < period.start);
      assert.deepEqual(response.body.data, { scheduled_date: date ?? today, today,
        plan_period: null, plan: null });
    }
  });

  it("uses inclusive Nepal calendar days across leap day and month-end", async () => {
    const period = { start: "2024-02-28", end: "2024-03-01" };
    await seedPublicationHistory("client", Date.parse(period.start) - 86_400_000);
    const plan = db.doc("diet_plans/leap-day");
    await plan.set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(Date.parse(period.start) - nepalOffsetMinutes * 60_000),
      meal_days: scheduled("rice").slice(0, 3) });
    const read = async (date?: string) => (await request(api).get("/clients/client/daily-meals")
      .set(bearer("client")).query(date ? { date } : {}).expect(200)).body.data;
    for (const [index, date] of ["2024-02-28", "2024-02-29", "2024-03-01"].entries()) {
      const day = await read(date);
      assert.deepEqual(day.plan_period, period);
      assert.equal(day.day, index + 1);
      assert.equal(day.plan.id, plan.id);
    }
    for (const date of ["2024-02-27", "2024-03-02", undefined]) {
      const day = await read(date);
      assert.deepEqual(day.plan_period, period);
      assert.equal(day.day, undefined);
      assert.equal(day.plan, null);
    }
  });

  it("bounds catalogue and legacy schedules across the Nepal calendar year boundary", async () => {
    const startMillis = Date.UTC(new Date().getUTCFullYear(), 0, 1) - nepalOffsetMinutes * 60_000 - 1;
    await seedPublicationHistory("client", startMillis - 86_400_000);
    const created_at = Timestamp.fromMillis(startMillis);
    const dateAt = (day: number) => new Date(startMillis + nepalOffsetMinutes * 60_000 + (day - 1) * 86_400_000)
      .toISOString().slice(0, 10);
    const plan = db.doc("diet_plans/formats");
    const food = { food_id: "rice", name: "Rice", amount: 150, unit: "g" };
    for (const [schedule, length] of [
      [{ days: [{ meals: [{ title: "Breakfast", items: [food] }] }] }, 1],
      [{ meal_days: [{ meals: [{ food_ids: ["rice"] }] }, { meals: [] }, { meals: [] }] }, 3],
      [{ food_items: [{ ...food, slot: { day: 5, meal: "dinner" } }] }, 5],
    ] as const) {
      await plan.set({ client_id: "client", status: "published", version: 1, created_at, ...schedule });
      const response = await request(api).get("/clients/client/daily-meals").set(bearer("client"))
        .query({ date: dateAt(length) }).expect(200);
      assert.deepEqual(response.body.data.plan_period, { start: dateAt(1), end: dateAt(length) });
      assert.equal(response.body.data.scheduled_date, dateAt(length));
      assert.equal(response.body.data.day, length);
    }
  });
  it("validates meal photo identities against the client's original published schedule", async () => {
    const offset = nepalOffsetMinutes * 60_000;
    const dayMillis = 86_400_000;
    const today = new Date(Date.now() + offset).toISOString().slice(0, 10);
    const publishedAt = Date.parse(today) - offset - 3 * dayMillis;
    const draftAt = publishedAt - dayMillis;
    const dateAt = (days: number) => new Date(publishedAt + offset + days * dayMillis).toISOString().slice(0, 10);
    await seedPublicationHistory("client", draftAt - dayMillis);
    const ref = db.doc("diet_plans/photo-plan");
    const breakfast = { type: "breakfast", time: "08:00", foods: [{ name: "Oats", portion: "1 bowl" }] };
    const lunch = { type: "lunch", time: "12:00", foods: [{ name: "Rice", portion: "1 bowl" }] };
    const originalDays = [{ day: 1, meals: [breakfast, lunch] }, { day: 2, meals: [] }];
    const revised = { status: "published", version: 2, days: [{ day: 1, meals: [breakfast] }] };
    const original = {
      client_id: "client", plan_id: ref.id, version: 1, status: "published",
      days: originalDays, created_at: Timestamp.fromMillis(draftAt), updated_at: Timestamp.fromMillis(publishedAt),
    };
    await Promise.all([
      ref.set({
        ...revised, status: "draft", version: 3, client_id: "client", published: revised,
        created_at: Timestamp.fromMillis(draftAt), published_at: Timestamp.fromMillis(publishedAt + 2 * dayMillis),
      }),
      ref.collection("versions").doc("1").set(original),
      ref.collection("versions").doc("3").set({ ...original, version: 3, status: "draft" }),
      db.doc("diet_plans/another-clients-plan").set({ ...revised, client_id: "other", published_at: Timestamp.fromMillis(publishedAt) }),
    ]);

    const identity = { plan_id: ref.id, plan_version: 1, scheduled_date: dateAt(0), meal_key: "meal-1" };
    const owner = { uid: "client", role: "client" } as const;
    const resolve = (overrides: Record<string, unknown> = {}, actor: Parameters<typeof requireClientScheduledMeal>[2] = owner) =>
      db.runTransaction(tx => requireClientScheduledMeal(db, tx, actor, owner.uid, { ...identity, ...overrides }));

    assert.deepEqual(await resolve(), { client_id: owner.uid, ...identity });
    const current = { ...identity, plan_version: 2, scheduled_date: dateAt(2), meal_key: "meal-0" };
    assert.deepEqual(await resolve(current), { client_id: owner.uid, ...current });
    for (const invalid of [
      { plan_id: "another-clients-plan", plan_version: 2, meal_key: "meal-0" },
      { plan_version: 3 },
      { plan_version: 4 },
      { scheduled_date: dateAt(-1), meal_key: "meal-0" },
      { scheduled_date: dateAt(1), meal_key: "meal-0" },
      { scheduled_date: "2026-02-30" },
      { ...current, meal_key: "meal-1" },
    ]) {
      await assert.rejects(resolve(invalid), /selected meal|Invalid meal schedule/);
    }
    await assert.rejects(resolve({}, { uid: "other", role: "client" }), PermissionDeniedError);
    await assert.rejects(resolve({}, { uid: "dietitian", role: "dietitian" }), PermissionDeniedError);
    await db.doc("privacy_acceptances/client").delete();
    await assert.rejects(resolve(), PermissionDeniedError);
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
  it("registers a default client role from Firebase identity without accepting client role input", async () => {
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

  it("creates a default assignment once and preserves a saved reassignment", async () => {
    const alternate = await auth.createUser({
      uid: "alternate-dietitian", email: "alternate-dietitian@fitnep.test", emailVerified: true,
    });
    await auth.setCustomUserClaims(alternate.uid, { role: "dietitian" });
    await accounts.provision(await auth.getUser(alternate.uid));
    const dependencies = createFitnepDependencies(auth, db);
    const token = tokens.ceo;
    assert.ok(token);
    const admin = await dependencies.authVerifier.verifyIdToken(token);
    const seedAssignment = () => dependencies.clientAssignmentService.assign(
      admin, "client", "dietitian", "seed-assignment", { onlyIfMissing: true },
    );

    assert.equal((await seedAssignment()).dietitianId, "dietitian");
    await request(api).put("/admin/client-assignments/client").set(bearer("ceo"))
      .send({ dietitian_id: alternate.uid }).expect(200);
    const assignment = db.doc("client_assignments/client");
    const reassigned = (await assignment.get()).data();
    assert.equal(reassigned?.dietitian_id, alternate.uid);
    await assert.rejects(seedAssignment, ClientAssignmentAlreadyExistsError);
    assert.deepEqual((await assignment.get()).data(), reassigned);
  });

  it("keeps all hosted photo uploads private and recovers an upload after a lost response", async () => {
    const assets = new Map<string, Buffer>();
    let reads = 0;
    let loseResponse = false;
    const deps = createFitnepDependencies(auth, db, {
      async write(id, bytes) {
        assets.set(id, bytes);
        if (loseResponse) throw new Error("Lost provider response.");
      },
      async read(id) {
        reads++;
        const bytes = assets.get(id);
        if (!bytes) throw new PrivateRecordsError(404, "Photo not found.");
        return bytes;
      },
    });
    const media = request(createNotificationApp(deps));
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const meal = "/clients/client/records/meal-photos";
    const progress = "/clients/client/records/progress-photos";
    await media.post(meal).set(bearer("client")).type("png").send(png).expect(403);
    assert.equal(assets.size, 0);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true, shareProgressPhotos: true }, clientConsent);
    await media.put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await media.post(meal).set(bearer("other")).type("png").send(png).expect(403);
    await media.post(meal).set(bearer("client")).type("png").send(Buffer.from("not an image")).expect(400);
    assert.equal(assets.size, 0);

    const first = await media.post(meal).set(bearer("client")).type("png").send(png).expect(201);
    const id: string = first.body.data.record.id;
    assert.deepEqual(first.body.data.record.details, { content_type: "image/png" });
    const stored = await db.doc(`client_records/client/meal-photos/${id}`).get();
    assert.equal(stored.get("photo_storage"), "cloudinary");
    assert.equal(stored.get("photo"), undefined);
    assert.deepEqual(assets.get(id), png);
    await media.get(`${meal}/${id}/photo`).set(bearer("other")).expect(403);
    // Routine meal photos are for assigned staff, not the assigned dietitian.
    await media.get(`${meal}/${id}/photo`).set(bearer("dietitian")).expect(403);
    assert.equal(reads, 0);
    const photo = await media.get(`${meal}/${id}/photo`).set(bearer("staff"))
      .expect("Cache-Control", "no-store").expect("Content-Type", /image\/png/).expect(200);
    assert.deepEqual(photo.body, png);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
    await media.get(`${meal}/${id}/photo`).set(bearer("staff")).expect(403);
    assert.equal(reads, 1);

    loseResponse = true;
    await media.post(progress).set(bearer("client")).type("png").send(png).expect(503);
    const pending = await db.collection("private_photo_uploads").get();
    assert.equal(pending.size, 1);
    const upload = pending.docs[0]!;
    assert.equal((await media.get(progress).set(bearer("client")).expect(200)).body.data.records.length, 0);
    await upload.ref.update({ retry_at: Timestamp.fromMillis(Date.now() - 1_000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await upload.ref.get()).exists, false);
    const recovered = await media.get(`${progress}/${upload.id}/photo`).set(bearer("client")).expect(200);
    assert.deepEqual(recovered.body, png);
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
  it("validates and saves scheduled meal photos only with owner consent", async () => {
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const path = "/clients/client/records/meal-photos/scheduled";
    const upload = (media: ReturnType<typeof request>, uid = "client", metadata = JSON.stringify(meal),
      key = "scheduled-photo-validation-1") =>
      media.post(path).set(bearer(uid)).set("X-FitNep-Scheduled-Meal", metadata).set("X-FitNep-Upload-Id", key);
    const records = db.collection("client_records/client/meal-photos");
    const pending = db.collection("private_photo_uploads");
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
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);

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

    withdrawConsent = true;
    denied(await upload(media, "client", JSON.stringify(meal), "scheduled-photo-revoked-1")
      .type("png").send(png), "meal-photo-sharing-required");
    assert.equal((await records.get()).size, 2);
    const staged = (await pending.get()).docs[0]!;
    assert.deepEqual(staged.get("meal"), meal);
    await staged.ref.update({ retry_at: Timestamp.fromMillis(Date.now() - 1000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await records.doc(staged.id).get()).exists, false);

    withdrawConsent = false;
    deactivateOwner = true;
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);
    denied(await upload(media, "client", JSON.stringify(meal), "scheduled-photo-inactive-1").type("png").send(png));
    assert.equal((await records.get()).size, 2);
  });
  it("keeps Support Chat consent off by default, independent and audited once per actual change", async () => {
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
  it("stores a consent change and its audit entry together or not at all", async () => {
    const failing = new FirestorePrivacyPreferencesRepository(db, {
      appendInTransaction() { throw new Error("Audit storage unavailable."); },
    });
    await assert.rejects(failing.updateSharing("client", { shareSupportChat: true, shareMealPhotos: true },
      { actor: { uid: "client", role: "client" }, correlationId: "consent-atomic-1" }), /Audit storage unavailable/);
    assert.equal((await db.doc("privacy_preferences/client").get()).exists, false);
    const audited = new FirestorePrivacyPreferencesRepository(db, new FirestoreAuditWriter(db));
    const saved = await audited.updateSharing("client", { shareSupportChat: true, shareMealPhotos: true },
      { actor: { uid: "client", role: "client" }, correlationId: "consent-atomic-2" });
    assert.equal(saved.shareSupportChat, true);
    assert.equal(saved.shareMealPhotos, true);
    const events = await db.collection("audit_events").where("correlation_id", "==", "consent-atomic-2").get();
    assert.deepEqual(events.docs.map(doc => doc.get("target_id")).sort(),
      ["client/privacy/share_meal_photos", "client/privacy/share_support_chat"]);
    assert.equal((await db.collection("audit_events").where("correlation_id", "==", "consent-atomic-1").get()).size, 0);
  });
  it("refuses an unaudited consent change when an audit writer is configured", async () => {
    const audited = new FirestorePrivacyPreferencesRepository(db, new FirestoreAuditWriter(db));
    await assert.rejects(audited.updateSharing("client", { shareSupportChat: true, shareMealPhotos: true }),
      /requires its audit context/);
    await assert.rejects(audited.updateSharing("client", { shareSupportChat: true },
      { actor: { uid: "", role: "client" }, correlationId: "consent-missing-1" }), /requires its audit context/);
    await assert.rejects(audited.updateSharing("client", { shareSupportChat: true },
      { actor: { uid: "client", role: "client" }, correlationId: "" }), /requires its audit context/);
    assert.equal((await db.doc("privacy_preferences/client").get()).exists, false);
    assert.equal((await db.collection("audit_events").where("action", "==", "privacy.updated").get()).size, 0);
    // Without an audit writer (demo seeding), changes are still saved, unaudited.
    const seeding = new FirestorePrivacyPreferencesRepository(db);
    assert.equal((await seeding.updateSharing("client", { shareMealPhotos: true })).shareMealPhotos, true);
    assert.equal((await db.doc("privacy_preferences/client").get()).get("share_meal_photos"), true);
    assert.equal((await db.collection("audit_events").where("action", "==", "privacy.updated").get()).size, 0);
  });
  it("uploads scheduled meal photos with Share meal photos while Support Chat consent is off", async () => {
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const upload = (key: string) => request(api).post("/clients/client/records/meal-photos/scheduled")
      .set(bearer("client")).set("X-FitNep-Scheduled-Meal", JSON.stringify(meal)).set("X-FitNep-Upload-Id", key)
      .type("png").send(png);
    const patch = (body: Record<string, unknown>) =>
      request(api).patch("/privacy/preferences").set(bearer("client")).send(body).expect(200);

    // Support Chat consent alone never allows a meal photo.
    await patch({ share_support_chat: true });
    denied(await upload("chat-consent-photo-0001"), "meal-photo-sharing-required");
    // Share meal photos allows it, with Support Chat consent on or off.
    await patch({ share_meal_photos: true });
    await upload("chat-consent-photo-0002").expect(201);
    await patch({ share_support_chat: false });
    const saved = (await upload("chat-consent-photo-0003").expect(201)).body.data.record;
    assert.deepEqual(saved.details, { content_type: "image/png", ...meal });
    assert.equal((await db.collection("client_records/client/meal-photos").get()).size, 2);
    const stored = (await request(api).get("/privacy/preferences").set(bearer("client")).expect(200)).body.data.preferences;
    assert.equal(stored.share_meal_photos, true);
    assert.equal(stored.share_support_chat, false);
  });
  it("replays the same scheduled photo through failures and concurrent requests", async () => {
    const meal = await seedMealPhotoPlan();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const differentPng = Buffer.concat([png, Buffer.from([1])]);
    const assets = new Map<string, Buffer>();
    let writes = 0;
    let failure: "before" | "after" | undefined;
    const storage = {
      async write(id: string, photo: Buffer) {
        writes++;
        if (failure === "before" || assets.has(id)) throw new Error("Upload unavailable.");
        assets.set(id, photo);
        if (failure === "after") throw new Error("Lost storage response.");
      },
      async read(id: string) {
        if (failure === "after") throw new PrivateRecordsError(503, "Read unavailable.");
        const photo = assets.get(id);
        if (!photo) throw new PrivateRecordsError(404, "Photo not found.");
        return photo;
      },
    };
    const deps = createFitnepDependencies(auth, db, storage);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);
    const media = request(createNotificationApp(deps));
    const path = "/clients/client/records/meal-photos/scheduled";
    const records = db.collection("client_records/client/meal-photos");
    const pending = db.collection("private_photo_uploads");
    const upload = (target: ReturnType<typeof request>, key: string, bytes = png, identity = meal) =>
      target.post(path).set(bearer("client")).set("X-FitNep-Upload-Id", key)
        .set("X-FitNep-Scheduled-Meal", JSON.stringify(identity)).type("png").send(bytes);

    const local = request(api);
    const localKey = "scheduled-photo-local-retry";
    const [first, concurrent] = await Promise.all([upload(local, localKey).expect(201), upload(local, localKey).expect(201)]);
    assert.deepEqual(first.body.data.record, concurrent.body.data.record);
    await upload(local, localKey, differentPng).expect(409);
    assert.deepEqual((await upload(media, localKey).expect(201)).body.data.record, first.body.data.record);
    assert.equal(writes, 0);

    const missing = "scheduled-photo-absent-first-try";
    failure = "before";
    await upload(media, missing).expect(503);
    const reservation = (await pending.get()).docs[0]!;
    await reservation.ref.update({ recorded_at: Timestamp.fromMillis(Date.now() - 3_700_000),
      retry_at: Timestamp.fromMillis(Date.now() - 1000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await reservation.ref.get()).get("retry_at"), undefined);
    await upload(media, missing, differentPng).expect(409);
    failure = undefined;
    const restored = (await upload(media, missing).expect(201)).body.data.record;
    assert.equal(restored.id, reservation.id);
    assert.equal((await pending.get()).size, 0);

    const lost = "scheduled-photo-lost-response";
    failure = "after";
    await upload(media, lost).expect(503);
    const lostReservation = (await pending.get()).docs[0]!;
    const priorWrites = writes;
    failure = undefined;
    const fresh = request(createNotificationApp(createFitnepDependencies(auth, db, storage)));
    const [replayed, simultaneous] = await Promise.all([upload(fresh, lost).expect(201), upload(media, lost).expect(201)]);
    assert.deepEqual(replayed.body.data.record, simultaneous.body.data.record);
    assert.equal(replayed.body.data.record.id, lostReservation.id);
    assert.equal(writes, priorWrites);
    await upload(media, lost, png, { ...meal, meal_key: "meal-1" }).expect(409);

    const raceKey = "scheduled-photo-concurrent-request";
    const [hostedFirst, hostedConcurrent] = await Promise.all([
      upload(fresh, raceKey).expect(201), upload(media, raceKey).expect(201),
    ]);
    assert.deepEqual(hostedFirst.body.data.record, hostedConcurrent.body.data.record);
    assert.equal(assets.size, 3);
    assert.equal((await records.get()).size, 4);
    assert.equal((await pending.get()).size, 0);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
    denied(await upload(media, lost), "meal-photo-sharing-required");
  });
  it("protects scheduled meal photo metadata and previews after sharing and assignment change", async () => {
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
    // Neither the assigned dietitian nor an admin on the team can list, open or preview them.
    for (const uid of ["other", "dietitian", "ceo"]) {
      for (const url of [path, detail, preview]) denied(await get(url, uid));
    }
    assert.equal(downloads, 2);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false }, clientConsent);
    for (const url of [path, detail, preview]) denied(await get(url, "staff"));
    assert.equal(downloads, 2);
    await get(preview, "client").expect(200);
    assert.equal(downloads, 3);

    // Removing staff from the current assignment revokes access at once.
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true }, clientConsent);
    await media.put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: [] }).expect(200);
    for (const url of [path, detail, preview]) {
      denied(await get(url, "dietitian"));
      denied(await get(url, "staff"));
    }
    assert.equal(downloads, 3);

    // A replacement dietitian is refused too; staff added back can read again.
    const replacement = await extraDietitian("replacement-photo-dietitian");
    await media.put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "replacement-photo-dietitian", staff_ids: ["staff"] }).expect(200);
    for (const url of [path, detail, preview]) {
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
  it("rejects clients, staff and dietitians at administrative endpoints and logs all attempts", async () => {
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
  it("keeps admin account lists available across invalid account records", async () => {
    const batch = db.batch();
    const now = Timestamp.now();
    for (let index = 0; index < 50; index++) {
      batch.set(db.doc(`users/invalid-${index.toString().padStart(2, "0")}`), {
        role: "unknown", account_status: "active", created_at: now, updated_at: now,
      });
    }
    batch.update(db.doc("users/other"), { account_status: "unknown" });
    await batch.commit();

    const users = async (after: string) => (await request(api).get("/admin/users")
      .query({ after }).set(bearer("ceo")).expect(200)).body.data;
    const first = await users("dietitian");
    assert.deepEqual(first, { users: [], next_cursor: "invalid-49" });
    const next = await users(first.next_cursor);
    assert.deepEqual(next.users.map((user: { id: string }) => user.id), ["staff"]);
    assert.equal(next.next_cursor, null);

    const clientList = (await request(api).get("/admin/clients").set(bearer("ceo")).expect(200)).body.data;
    assert.deepEqual(clientList.clients.map((client: { id: string }) => client.id), ["client"]);
    denied(await request(api).get("/admin/users/invalid-00").set(bearer("ceo")));
    denied(await request(api).get("/admin/users").set(bearer("staff")));
  });
  it("rejects administrative URL aliases and implicit HEAD requests, and audits every denial", async () => {
    const paths = ["/ADMIN/USERS", "/Admin/Users/", "/ADMIN/USERS/other",
      "/ADMIN/CLIENTS/", "/ADMIN/CLIENTS/client", "/ADMIN/CLIENTS/client/assignment/",
      "/ADMIN/AUDIT-LOGS/"];
    for (const uid of ["client", "staff", "dietitian"]) {
      for (const path of paths) denied(await request(api).get(path).set(bearer(uid)));
      const head = await request(api).head("/ADMIN/AUDIT-LOGS/").set(bearer(uid)).expect(403);
      assert.equal(head.text ?? "", "");
      denied(await request(api).get("/ADMIN/unconfigured-feature/").set(bearer(uid)));
    }
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 3 * (paths.length + 2));
    for (const log of logs.docs) {
      assert.equal(log.get("result"), "DENIED");
      assert.equal(log.get("current_role"), log.get("user_id"));
      assert(log.get("timestamp") instanceof Timestamp);
      assert(log.get("action")); assert(log.get("resource"));
      assert(!JSON.stringify(log.data()).includes("Bearer"));
    }
    assert(logs.docs.some(log => log.get("action") === "view_audit_logs" && log.get("resource") === "authorization_audit"));
    for (const path of paths) await request(api).get(path).set(bearer("ceo")).expect(200);
    await request(api).head("/ADMIN/USERS/").set(bearer("ceo")).expect(200);
  });
  it("allows only admins and explicitly granted staff to read audit metadata", async () => {
    const path = "/admin/audit-events";
    await request(api).get(path).expect(401);
    for (const uid of ["staff", "dietitian", "client"]) {
      await request(api).get(path).set(bearer(uid)).expect(403);
    }
    await request(api).patch("/admin/users/staff").set(bearer("staff")).send({ audit_read: true }).expect(403);
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ audit_read: true }).expect(403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: true }).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: true }).expect(200);
    const response = await request(api).get(path).set(bearer("staff")).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    assert.equal(response.body.data.events.filter((event: { status?: string }) => event.status === "audit_read_granted").length, 1);
    const current = await request(api).get("/session").set(bearer("staff")).expect(200);
    assert.equal(current.body.data.account.audit_read, true);
    assert(current.body.data.permissions.includes("view_audit_logs"));
    await request(api).get("/admin/audit-logs").set(bearer("staff")).expect(403);
    await request(api).get("/admin/memberships/pending").set(bearer("staff")).expect(403);
    await request(api).get("/clients/client/records/nutrition-records").set(bearer("staff")).expect(403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: false }).expect(200);
    await request(api).get(path).set(bearer("staff")).expect(403);
    await request(api).get(path).set(bearer("ceo")).expect(200);
  });
  it("combines audit filters across tied timestamps and sparse pages in Nepal time", async () => {
    const collection = db.collection("audit_events");
    const batch = db.batch();
    const event = {
      actor_id: "dietitian", actor_name: "Synthetic reviewer", actor_role: "dietitian",
      action: "plan.revised", target_id: "plan-filter-fixture", target_type: "plan",
      client_id: "client", dietitian_id: "dietitian", status: "draft", version: 2,
      outcome: "succeeded", occurred_at: Timestamp.fromDate(new Date("2026-11-26T18:15:00Z")),
      private_fixture_field: "synthetic clinical value",
    };
    const ids = Array.from({ length: 51 }, (_, index) => "event-" + String(index).padStart(3, "0"));
    for (const id of ids) batch.create(collection.doc(id), event);
    for (let i = 0; i < 100; i++) {
      batch.create(collection.doc("distractor-" + String(i).padStart(3, "0")), {
        ...event, actor_id: "other", target_id: "different-plan",
        occurred_at: Timestamp.fromDate(new Date("2026-11-26T19:00:00Z")),
      });
    }
    batch.create(collection.doc("before-boundary"), {
      ...event, occurred_at: Timestamp.fromMillis(event.occurred_at.toMillis() - 1),
    });
    batch.create(collection.doc("after-boundary"), {
      ...event, occurred_at: Timestamp.fromDate(new Date("2026-11-27T18:15:00Z")),
    });
    batch.create(collection.doc("non-plan-target"), {
      ...event, actor_id: "other", target_type: "intake", action: "intake.reviewed",
    });
    await batch.commit();
    const filters = {
      actor_id: "dietitian", client_id: "client", dietitian_id: "dietitian",
      action: "plan.revised", status: "draft", from: "2026-11-27", through: "2026-11-27",
    };
    const search = (query = {}) => request(api).get("/admin/audit-events").set(bearer("ceo")).query(query);
    const sparse = (await search(filters).expect(200)).body.data;
    assert.deepEqual(sparse.events, []);
    assert.equal(sparse.next_cursor, "distractor-000");
    const first = (await search({ ...filters, after: sparse.next_cursor }).expect(200)).body.data;
    const second = (await search({ ...filters, after: first.next_cursor }).expect(200)).body.data;
    const results = [...first.events, ...second.events];
    assert.equal(first.events.length, 50);
    assert.equal(second.next_cursor, null);
    assert.deepEqual(results.map(row => row.id), ids.reverse());
    assert.equal(results[0].occurred_at, "2026-11-26T18:15:00.000Z");
    assert.equal(results[0].actor_name, event.actor_name);
    assert.equal(results[0].version, 2);
    assert(!Object.hasOwn(results[0], "private_fixture_field"));
    const timeline = (await search({
      plan_id: event.target_id, from: filters.from, through: filters.through,
    }).expect(200)).body.data;
    assert.deepEqual(timeline.events.map((row: { target_type: string }) => row.target_type), Array(50).fill("plan"));
    await search({ from: "2026-02-30" }).expect(400);
  });
  it("blocks self escalation and ordinary profile role/status edits", async () => {
    denied(await request(api).patch("/profile/me").set(bearer("client")).send({ role: "admin" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ role: "client" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ account_status: "inactive" }));
    await request(api).patch("/profile/me").set(bearer("client")).send({ full_name: "Updated Client" }).expect(200);
    assert.equal((await accounts.get("client")).role, "client");
    for (const role of [null, "", "CEO", ["client", "staff"]]) {
      await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role }).expect(400);
    }
  });
  it("applies a role change on the next request using the SAME old ID token and audits before/after", async () => {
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
  it("deactivation denies the next request and activation restores the account", async () => {
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "inactive" }).expect(200);
    denied(await request(api).get("/session").set(bearer("staff")));
    denied(await request(api).get("/notifications").set(bearer("staff")));
    await request(api).head("/NOTIFICATIONS/").set(bearer("staff")).expect(403);
    const ownDoc = "http://" + dbHost + "/v1/projects/" + project + "/databases/(default)/documents/users/staff";
    assert.equal((await fetch(ownDoc, { headers: bearer("staff") })).status, 403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "active" }).expect(200);
    await request(api).get("/session").set(bearer("staff")).expect(200);
  });
  it("enforces assignment, role revision, owner identity and consent before reading records", async () => {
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
  it("enforces record ownership for case variants, trailing slashes and HEAD requests", async () => {
    await request(api).post("/clients/client/records/nutrition-records").set(bearer("client"))
      .send({ food_name: "Rice", calories: 250 }).expect(201);
    for (const path of ["/clients/client/records/nutrition-records/", "/CLIENTS/client/RECORDS/nutrition-records/"]) {
      const owned = await request(api).get(path).set(bearer("client")).expect(200);
      assert.equal(owned.body.data.records.length, 1);
      denied(await request(api).get(path).set(bearer("other")));
      await request(api).head(path).set(bearer("other")).expect(403);
      await request(api).head(path).set(bearer("client")).expect(200);
    }
    const data = { sender_id: "client", recipient_id: "client", assignee_id: "client",
      participant_ids: ["client"], title: "Owned record", body: "Private content" };
    for (const collection of ["payments", "tasks", "conversations", "messages"]) {
      await db.collection(collection).doc("MixedCase_Record").set(data);
      const path = "/" + collection.toUpperCase() + "/MixedCase_Record/";
      await request(api).get(path).set(bearer("client")).expect(200);
      for (const uid of ["other", "staff", "dietitian"]) {
        denied(await request(api).get(path).set(bearer(uid)));
        await request(api).head(path).set(bearer(uid)).expect(403);
      }
    }
  });
  it("invalidates care-team grants after client role/status changes even with unchanged tokens", async () => {
    const assignment = "/admin/clients/client/assignment";
    const team = { dietitian_id: "dietitian", staff_ids: ["staff"] };
    await request(api).put(assignment).set(bearer("ceo")).send(team).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    const records = "/CLIENTS/client/RECORDS/nutrition-records/";
    const profile = "/CLIENTS/client/PROFILE/";
    await request(api).get(records).set(bearer("dietitian")).expect(200);
    await request(api).get(profile).set(bearer("staff")).expect(200);
    const before = { client: tokens.client, staff: tokens.staff, dietitian: tokens.dietitian };
    await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    denied(await request(api).get(records).set(bearer("client")));
    denied(await request(api).get(records).set(bearer("dietitian")));
    await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role: "client" }).expect(200);
    denied(await request(api).get(records).set(bearer("dietitian")));
    denied(await request(api).get(profile).set(bearer("staff")));
    await request(api).get(records).set(bearer("client")).expect(200);
    await request(api).put(assignment).set(bearer("ceo")).send(team).expect(200);
    await request(api).get(records).set(bearer("dietitian")).expect(200);
    await request(api).get(profile).set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    for (const uid of ["client", "dietitian"]) denied(await request(api).get(records).set(bearer(uid)));
    denied(await request(api).get(profile).set(bearer("staff")));
    assert.deepEqual({ client: tokens.client, staff: tokens.staff, dietitian: tokens.dietitian }, before);
  });
  it("restores an older diet plan as one new draft without changing existing versions or the published plan", async () => {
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
  it("only an assigned dietitian can create/edit plans, and only authorized accounts can read them", async () => {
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
    const draft = await edit({ ...fields, title: "Next draft", draft: true, revision: published.body.data.plan.revision }).expect(200);
    assert.equal(draft.body.data.plan.version, null);
    assert.deepEqual((await storedVersions.get()).docs.map(doc => doc.data()), snapshotsBeforeDraft);
    assert.deepEqual((await openVersion()).body.data.diet_plan, firstVersion);
    const customerPlan = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert.equal(customerPlan.body.data.diet_plan.title, fields.title);
    const legacy = db.doc("diet_plans/legacy");
    await legacy.create({ ...fields, client_id: "client", created_at: Timestamp.now() });
    const legacyHistory = "/diet-plans/legacy/versions";
    const original = await request(api).get(`${legacyHistory}/1`).set(bearer("dietitian")).expect(200);
    await request(api).patch(`${path}/legacy`).set(bearer("dietitian"))
      .send({ ...fields, title: "Legacy draft", draft: true, revision: 1 }).expect(200);
    const preserved = await request(api).get(`${legacyHistory}/1`).set(bearer("dietitian")).expect(200);
    assert.deepEqual(preserved.body.data.diet_plan, original.body.data.diet_plan);
    assert.equal((await legacy.collection("versions").get()).size, 1);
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
      .send({ title, description: "Synthetic plan", draft: true, [layout.token]: plan.revision, ...layout.content() })
      .expect(200)).body.data.plan;
  }
  const storedPlan = async (id: string) => (await db.doc(`diet_plans/${id}`).get()).data()!;
  const clientPlanList = async () =>
    (await request(api).get(publicationPlans).set(bearer("client")).expect(200)).body.data.plans;
  const clientMeals = async (date?: string) => (await request(api).get("/clients/client/daily-meals")
    .set(bearer("client")).query(date ? { date } : {}).expect(200)).body.data;
  const nepalDay = (time: Timestamp, days = 0) =>
    new Date(time.toMillis() + nepalOffsetMinutes * 60_000 + days * 86_400_000).toISOString().slice(0, 10);
  async function publicationEvents(id: string) {
    const [audits, outbox] = await Promise.all(["audit_events", "workflow_outbox"].map(name =>
      db.collection(name).where("target_id", "==", id).where("action", "==", "plan.published").get()));
    return [audits!.size, outbox!.size];
  }

  /** Delivers queued plan events, alone or alongside the automatic trigger. */
  async function deliverPlanEvents(id: string) {
    const events = (await db.collection("workflow_outbox").where("target_id", "==", id).get()).docs;
    for (const event of events) {
      const state = async () => (await db.doc(`outbox_deliveries/${event.id}`).get()).get("state");
      for (let attempt = 0; attempt < 50 && await state() !== "delivered"; attempt++) {
        await new HostedWorkflowDelivery(db, () => Date.now() + 1000).drain(event.id);
        if (await state() !== "delivered") await new Promise(resolve => setTimeout(resolve, 100));
      }
      assert.equal(await state(), "delivered");
    }
  }

  for (const layout of planLayouts) {
    it(`US32 publishes only submitted ${layout.name} plans, never draft, returned or revised ones`, async () => {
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

    it(`lets only assigned staff publish or return a submitted ${layout.name} plan`, async () => {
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

    it(`publishes a submitted ${layout.name} plan once when two requests arrive together`, async () => {
      await preparePublication();
      const submitted = await advancePlan(layout, await createPlan(layout, "Publish once"), "submit");
      const responses = await Promise.all([1, 2].map(() => planAction(layout, submitted, "staff", "publish")));
      assert.equal(responses.filter(response => response.status === 200).length, 1);
      assert.equal((await storedPlan(submitted.id)).status, "published");
      assert.deepEqual(await publicationEvents(submitted.id), [1, 1]);
    });

    it(`lets assigned staff publish a ${layout.name} plan approved under the earlier workflow`, async () => {
      await preparePublication();
      const submitted = await advancePlan(layout, await createPlan(layout, "Approved earlier"), "submit");
      await db.doc(`diet_plans/${submitted.id}`).update({ status: "approved" });
      denied(await planAction(layout, submitted, "ceo", "publish"));
      await planAction(layout, submitted, "staff", "return", { reason: "Too late." }).expect(400);
      assert.deepEqual(await clientPlanList(), []);
      assert.equal((await advancePlan(layout, submitted, "publish")).status, "published");
      assert.deepEqual(await publicationEvents(submitted.id), [1, 1]);
      assert.equal((await clientPlanList()).length, 1);
      // The earlier approval is not recorded a second time.
      assert((await db.collection("audit_events").where("target_id", "==", submitted.id)
        .where("action", "==", "plan.approved").get()).empty);
    });

    it(`keeps a ${layout.name} plan as a draft until the client has a staff reviewer`, async () => {
      await preparePublication();
      const draft = await createPlan(layout, "No reviewer");
      const before = await storedPlan(draft.id);
      const refuseSubmission = async () => {
        const refused = await planAction(layout, draft, "dietitian", "submit").expect(400);
        assert.match(refused.body.error, /no staff member to review the plan/);
        assert.deepEqual(await storedPlan(draft.id), before);
      };
      for (const team of [[], ["ceo"]]) {
        await assignCareTeam(team);
        await refuseSubmission();
      }
      await assignCareTeam(["staff"]);
      await db.doc("users/staff").update({ account_status: "inactive" });
      await refuseSubmission();
      await db.doc("users/staff").update({ account_status: "active" });
      assert.equal((await advancePlan(layout, draft, "submit")).status, "submitted");
    });

    it(`keeps the latest correction note and notifies the right people once for a ${layout.name} plan`, async () => {
      await preparePublication();
      await request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role: "staff" }).expect(200);
      const note = "Add a snack on day 2.";
      const newerNote = "Use less oil at dinner.";
      const draft = await createPlan(layout, "Feedback plan");
      const inbox = async (uid: string) => (await request(api).get("/notifications").set(bearer(uid)).expect(200))
        .body.data.notifications.filter((row: { reference_id: string }) => row.reference_id === draft.id);
      const planNote = async (uid: string) =>
        (await request(api).get(`/diet-plans/${draft.id}`).set(bearer(uid)).expect(200)).body.data.diet_plan.return_reason;
      const expectRecipients = async (expected: Record<string, number>) => {
        await deliverPlanEvents(draft.id);
        const counts: Record<string, number> = {};
        for (const doc of (await db.collection("notifications").where("reference_id", "==", draft.id).get()).docs) {
          const uid = doc.get("recipient_id") as string;
          counts[uid] = (counts[uid] ?? 0) + 1;
        }
        assert.deepEqual(counts, expected);
      };

      const submitted = await advancePlan(layout, draft, "submit");
      // The assigned admin ("ceo") and unassigned staff ("other") get nothing.
      await expectRecipients({ staff: 1 });
      assert.deepEqual((await inbox("staff")).map((row: { title: string }) => row.title), ["New Diet Plan Submitted"]);

      const returned = (await planAction(layout, submitted, "staff", "return", { reason: note }).expect(200)).body.data.plan;
      await expectRecipients({ staff: 1, dietitian: 1 });
      const [notice] = await inbox("dietitian");
      assert.equal(notice.title, "Diet plan returned for changes");
      assert.equal(notice.type, "diet_plan");
      assert.deepEqual(await inbox("staff"), []);

      const revised = await revisePlan(layout, returned, "Feedback plan, first changes");
      assert.equal((revised as SavedPlan & { return_reason: string }).return_reason, note);
      const revisedAgain = await revisePlan(layout, revised, "Feedback plan, more changes");
      assert.equal(await planNote("dietitian"), note);
      const resubmitted = await advancePlan(layout, revisedAgain, "submit");
      assert.equal(await planNote("staff"), note);
      await expectRecipients({ staff: 2, dietitian: 1 });
      assert.equal((await inbox("staff")).length, 1);

      const returnedAgain = (await planAction(layout, resubmitted, "staff", "return", { reason: newerNote })
        .expect(200)).body.data.plan;
      await expectRecipients({ staff: 2, dietitian: 2 });
      const final = await revisePlan(layout, returnedAgain, "Feedback plan, final");
      assert.equal(await planNote("dietitian"), newerNote);
      const last = await advancePlan(layout, final, "submit");
      await expectRecipients({ staff: 3, dietitian: 2 });
      await planAction(layout, last, "staff", "publish", { start_date: "2026-12-25" }).expect(400);
      assert.equal(await planNote("dietitian"), newerNote);
      await advancePlan(layout, last, "publish");
      assert.equal(await planNote("dietitian"), null);
      await expectRecipients({ staff: 3, dietitian: 2, client: 1 });
      // Delivering the same events again adds nothing.
      await expectRecipients({ staff: 3, dietitian: 2, client: 1 });

      assert.equal((await clientPlanList())[0].return_reason, undefined);
      for (const name of ["notifications", "workflow_outbox", "audit_events"]) {
        const stored = JSON.stringify((await db.collection(name).get()).docs.map(doc => doc.data()));
        for (const text of [note, newerNote]) assert(!stored.includes(text), `${name} contains the correction note`);
      }
    });

    it(`sends the return notice for a ${layout.name} plan only while it applies`, async () => {
      await preparePublication();
      const submitted = await advancePlan(layout, await createPlan(layout, "Delayed delivery"), "submit");
      const returned = (await planAction(layout, submitted, "staff", "return", { reason: "Add a snack." })
        .expect(200)).body.data.plan as SavedPlan;
      const recipients = () => db.runTransaction(async tx => (await buildPlanReturnedNotification(db, tx, {
        id: "event", planId: returned.id, clientId: "client", version: returned.version,
        dietitianId: "dietitian", createdAt: new Date().toISOString(),
      })).map(notice => notice.recipientId));
      const share = (enabled: boolean) => request(api).patch("/privacy/preferences").set(bearer("client"))
        .send({ share_nutrition_records: enabled }).expect(200);
      assert.deepEqual(await recipients(), ["dietitian"]);
      await share(false);
      assert.deepEqual(await recipients(), []);
      await share(true);
      await request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role: "dietitian" }).expect(200);
      await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
        .send({ dietitian_id: "other", staff_ids: ["staff"] }).expect(200);
      assert.deepEqual(await recipients(), []);
      await assignCareTeam(["staff"]);
      await revisePlan(layout, returned, "Already being changed");
      assert.deepEqual(await recipients(), []);
    });

    it(`US32 keeps a submitted ${layout.name} plan hidden until staff publish it`, async () => {
      await preparePublication();
      const submitted = await advancePlan(layout, await createPlan(layout, "Hidden until published"), "submit");
      const stored = await storedPlan(submitted.id);
      assert.equal(stored.status, "submitted");
      assert.equal(stored.published_at, undefined);
      assert.equal(stored.published, undefined);
      assert.deepEqual(await publicationEvents(submitted.id), [0, 0]);
      assert.deepEqual(await clientPlanList(), []);
      const hidden = await request(api).get(`/diet-plans/${submitted.id}`).set(bearer("client"));
      denied(hidden);
      assert.equal(hidden.body.data, undefined);
      assert(!JSON.stringify(hidden.body).includes("Hidden until published"));
      const meals = await clientMeals();
      assert.equal(meals.plan, null);
      assert.equal(meals.plan_period, null);

      const published = await advancePlan(layout, submitted, "publish");
      const { published_at } = await storedPlan(submitted.id);
      assert(published_at instanceof Timestamp);
      const [visible, ...others] = await clientPlanList();
      assert.deepEqual(others, []);
      assert.equal(visible.id, submitted.id);
      assert.equal(visible.status, "published");
      assert.equal(visible.published_at, published_at.toDate().toISOString());
      const detail = await request(api).get(`/diet-plans/${submitted.id}`).set(bearer("client")).expect(200);
      assert.deepEqual(detail.body.data.diet_plan, visible);
      assert.equal((await clientMeals(nepalDay(published_at))).plan.id, submitted.id);
      await planAction(layout, published, "staff", "publish").expect(400);
      assert.deepEqual(await publicationEvents(submitted.id), [1, 1]);
    });

    it(`US32 replaces the visible ${layout.name} version only on publishing and keeps the old one in history`, async () => {
      await preparePublication();
      const first = await advancePlan(layout, await createPlan(layout, "First version"), "submit", "publish");
      const firstView = await clientPlanList();
      assert.deepEqual(firstView.map((plan: { title: string }) => plan.title), ["First version"]);
      const historyPath = `/diet-plans/${first.id}/versions`;
      const readVersion = async () => (await request(api).get(`${historyPath}/${first.version}`)
        .set(bearer("dietitian")).expect(200)).body.data.diet_plan;
      const firstSnapshot = await readVersion();
      assert.equal(firstSnapshot.title, "First version");
      assert.equal(firstSnapshot.status, "published");

      let next = await revisePlan(layout, first, "Second version");
      assert.deepEqual(await clientPlanList(), firstView);
      next = await advancePlan(layout, next, "submit");
      assert.deepEqual(await clientPlanList(), firstView);
      const second = await advancePlan(layout, next, "publish");
      assert(second.version > first.version);
      const secondView = await clientPlanList();
      assert.deepEqual(secondView.map((plan: { id: string; title: string; version: number }) =>
        [plan.id, plan.title, plan.version]), [[first.id, "Second version", second.version]]);

      assert.deepEqual(await readVersion(), firstSnapshot);
      const history = (await request(api).get(historyPath).set(bearer("dietitian")).expect(200)).body.data.versions;
      assert.deepEqual(history.filter((entry: { status: string }) => entry.status === "published")
        .map((entry: { version: number }) => entry.version), [second.version, first.version]);
      denied(await request(api).get(historyPath).set(bearer("client")));
      denied(await request(api).get(`${historyPath}/${first.version}`).set(bearer("client")));
    });

    it(`US32 starts a ${layout.name} plan on its publication date and restarts it for a new version`, async () => {
      const daysAgo = (days: number) => Timestamp.fromMillis(Date.now() - days * 86_400_000);
      await preparePublication(daysAgo(10).toMillis());
      const submitted = await advancePlan(layout, await createPlan(layout, "Start date"), "submit");
      const plan = db.doc(`diet_plans/${submitted.id}`);
      const createdAt = daysAgo(5);
      await plan.update({ created_at: createdAt });
      // There is no manual start date: the server sets the publication time.
      for (const field of ["start_date", "published_at"]) {
        const refused = await planAction(layout, submitted, "staff", "publish", { [field]: "2026-12-25" }).expect(400);
        assert.match(refused.body.error, /unsupported field/);
        assert.equal((await storedPlan(submitted.id)).status, "submitted");
      }
      const published = await advancePlan(layout, submitted, "publish");
      const publishedAt: Timestamp = (await storedPlan(submitted.id)).published_at;
      const today = nepalDay(publishedAt);
      const firstDay = await clientMeals(today);
      assert.deepEqual(firstDay.plan_period, { start: today, end: nepalDay(publishedAt, 14) });
      assert.equal(firstDay.day, 1);
      assert.notEqual(firstDay.plan_period.start, nepalDay(createdAt));

      // Move the first publication back, as if the client is on day 4.
      const earlier = Timestamp.fromMillis(publishedAt.toMillis() - 3 * 86_400_000);
      await plan.update({ published_at: earlier });
      const running = await clientMeals(today);
      assert.equal(running.plan_period.start, nepalDay(earlier));
      assert.equal(running.day, 4);
      const next = await advancePlan(layout, await revisePlan(layout, published, "Start date again"), "submit");
      assert.deepEqual((await clientMeals(today)).plan_period, running.plan_period);

      const replacement = await advancePlan(layout, next, "publish");
      const republishedAt: Timestamp = (await storedPlan(submitted.id)).published_at;
      const restarted = await clientMeals(nepalDay(republishedAt));
      assert.deepEqual(restarted.plan_period, { start: nepalDay(republishedAt), end: nepalDay(republishedAt, 14) });
      assert.equal(restarted.day, 1);
      assert.equal(restarted.plan.version, replacement.version);
    });
  }

  it("US32 shows the client every published plan while daily meals follow the newest", async () => {
    await preparePublication();
    const [catalogue, dayWise] = planLayouts;
    const first = await advancePlan(catalogue, await createPlan(catalogue, "Plan A"), "submit", "publish");
    const second = await advancePlan(dayWise, await createPlan(dayWise, "Plan B"), "submit", "publish");
    const titles = async () => (await clientPlanList()).map((plan: { title: string }) => plan.title).sort();
    const mealPlanId = async (id: string) => (await clientMeals(nepalDay((await storedPlan(id)).published_at))).plan.id;
    assert.deepEqual(await titles(), ["Plan A", "Plan B"]);
    for (const { id } of [first, second]) {
      await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    }
    assert.equal(await mealPlanId(second.id), second.id);

    const bothPlans = await clientPlanList();
    const revised = await advancePlan(catalogue, await revisePlan(catalogue, first, "Plan A updated"), "submit");
    assert.deepEqual(await clientPlanList(), bothPlans);
    await advancePlan(catalogue, revised, "publish");
    assert.deepEqual(await titles(), ["Plan A updated", "Plan B"]);
    assert.equal(await mealPlanId(first.id), first.id);
  });

  const reviewPath = "/clients/client/diet-plans";
  const reviewDraft = { title: "15-day plan", description: "Test plan", draft: true };
  async function saveReviewableDraft() {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await Promise.all([
      db.doc("client_intakes/client").set({ client_id: "client", status: "submitted", allergies: [], dietary_restrictions: [] }),
      db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] }),
      db.doc("food_catalog/lentils").set({ name: "Lentils", allergens: [], restriction_conflicts: [] }),
    ]);
    const mealDays = scheduled("rice");
    const { body } = await request(api).post(reviewPath).set(bearer("dietitian"))
      .send({ ...reviewDraft, meal_days: mealDays }).expect(201);
    const { id, revision } = body.data.plan;
    return { id, revision, mealDays };
  }
  it("discusses, returns and publishes plans within the assigned care team", { skip: automaticDelivery }, async () => {
    const { id, revision, mealDays } = await saveReviewableDraft();
    await seedPublicationHistory();
    const plan = `${reviewPath}/${id}`;
    const comments = `/diet-plans/${id}/comments`;
    const queue = "/admin/plan-reviews";
    const detail = `${queue}/${id}`;
    const reviewer = bearer("staff");
    const dietitian = bearer("dietitian");
    const client = bearer("client");
    const update = (headers: Record<string, string>, data: object) => request(api).patch(plan).set(headers).send(data);
    const loadQueue = () => request(api).get(queue).set(reviewer);
    const enableReview = (enabled: boolean) => request(api).patch("/admin/users/staff").set(bearer("ceo"))
      .send({ plans_review: enabled }).expect(200);

    denied(await loadQueue());
    denied(await request(api).get(comments).set(client));
    denied(await request(api).get(comments).set(bearer("ceo")));
    const commentBody = { day: 2, meal: "Meal 1", body: "Add another lunch option." };
    denied(await request(api).post(comments).set(client).send(commentBody));
    denied(await request(api).post(comments).set(bearer("ceo")).send(commentBody));
    const draftThread = (await request(api).get(comments).set(reviewer).expect(200)).body.data;
    assert.equal(draftThread.can_add, true);
    assert.deepEqual(draftThread.meals_by_day[2], ["Meal 1"]);
    await request(api).post(comments).set(reviewer).send({ ...commentBody, meal: "Meal 2" }).expect(400);
    const comment = (await request(api).post(comments).set(reviewer).send(commentBody).expect(201)).body.data.comment;
    assert.equal(comment.author_id, "staff");
    assert(comment.author_name);
    assert(Number.isFinite(Date.parse(comment.created_at)));
    const resolve = await request(api).patch(`${comments}/${comment.id}`).set(dietitian).send({ resolved: true }).expect(200);
    assert.equal(resolve.body.data.comment.resolved, true);
    assert.equal((await request(api).get(comments).set(reviewer).expect(200)).body.data.comments[0].id, comment.id);

    await enableReview(true);
    assert.deepEqual((await loadQueue().expect(200)).body.data.reviews, []);
    await update(reviewer, { action: "return", revision, reason: "Needs changes" }).expect(400);
    const submitted = (await update(dietitian, { action: "submit", revision }).expect(200)).body.data.plan;
    await request(api).post(comments).set(dietitian).send({ day: 2, body: "I will update this day." }).expect(201);
    await db.doc("client_intakes/client").update({ allergies: ["Peanuts"] });
    const breakfast = { type: "breakfast", foods: [{ name: "Oats", portion: "1 cup" }] };
    const structuredDraft = (await request(api).post(reviewPath).set(dietitian).send({
      ...reviewDraft, title: "Second plan", days: Array.from({ length: 15 }, (_, index) => ({
        day: index + 1, meals: index === 0 ? [breakfast, breakfast] : [breakfast],
      })),
    }).expect(201)).body.data.plan;
    const structured = `${reviewPath}/${structuredDraft.id}`;
    const secondThread = `/diet-plans/${structuredDraft.id}/comments`;
    const mealOptions = (await request(api).get(secondThread).set(reviewer).expect(200)).body.data.meals_by_day[1];
    assert.deepEqual(mealOptions, ["Meal 1 · Breakfast", "Meal 2 · Breakfast"]);
    await request(api).post(secondThread).set(reviewer)
      .send({ day: 1, meal: mealOptions[1], body: "Review the second breakfast portion." }).expect(201);
    await request(api).patch(structured).set(dietitian)
      .send({ action: "submit", version: structuredDraft.version }).expect(200);
    await db.doc(`diet_plans/${id}`).update({ updated_at: Timestamp.fromMillis(Date.now() + 60_000) });
    const { reviews } = (await loadQueue().expect(200)).body.data;
    assert.deepEqual(reviews.map((row: { plan_id: string }) => row.plan_id), [id, structuredDraft.id]);
    assert.equal(reviews[0].client_id, "client");
    assert.equal(reviews[0].submitted_at, submitted.submitted_at);
    assert(reviews[0].waiting_seconds >= 0);
    const opened = (await request(api).get(detail).set(reviewer).expect(200)).body.data;
    assert.equal(opened.plan.client_id, "client");
    assert.equal(opened.plan.revision, submitted.revision);
    assert.equal(opened.plan.meal_days.length, 15);
    assert.deepEqual(opened.allergies, ["Peanuts"]);
    denied(await request(api).get(detail).set(bearer("ceo")));
    denied(await request(api).get(detail).set(client));

    const reason = "Add another lunch option on day 2.";
    for (const blank of [undefined, "   "]) {
      await update(reviewer, { action: "return", revision: submitted.revision, reason: blank }).expect(400);
    }
    const returned = (await update(reviewer, { action: "return", revision: submitted.revision, reason }).expect(200)).body.data.plan;
    assert.equal(returned.status, "returned");
    await update(reviewer, { action: "publish", revision: returned.revision }).expect(400);
    const history = (await request(api).get(`/diet-plans/${id}/versions`).set(dietitian).expect(200)).body.data.versions;
    assert.equal(history[0].status, "submitted");
    assert.equal(history[0].review.status, "returned");
    assert.equal(history[0].review.reason, reason);
    assert.equal(history[0].review.decided_by_name, returned.returned_by_name);
    assert(Number.isFinite(Date.parse(history[0].review.decided_at)));
    const outbox = await db.collection("workflow_outbox").where("target_id", "==", id).get();
    const event = outbox.docs.find(row => row.get("event_type") === "plan.returned");
    assert(event);
    const delivery = new HostedWorkflowDelivery(db);
    assert.equal(await delivery.drain(event.id), 1);
    assert.equal(await delivery.drain(event.id), 0);
    const notices = (await request(api).get("/notifications").set(dietitian).expect(200)).body.data.notifications;
    assert(notices.some((notice: { title: string }) => notice.title === "Diet plan returned for changes"));
    assert(!JSON.stringify(notices).includes(reason));
    assert.equal((await request(api).get("/notifications").set(client).expect(200)).body.data.notifications.length, 0);
    await update(dietitian, { ...reviewDraft, meal_days: mealDays, revision: returned.revision }).expect(200);

    const publish = () => request(api).patch(structured).set(reviewer)
      .send({ action: "publish", version: structuredDraft.version });
    const structuredRef = db.doc(`diet_plans/${structuredDraft.id}`);
    await structuredRef.update({ saved_by_id: "staff" });
    const ownDecision = await publish().expect(400);
    assert.match(ownDecision.body.error, /you authored/);
    await structuredRef.update({ saved_by_id: "dietitian" });
    const published = (await publish().expect(200)).body.data.plan;
    assert.equal(published.status, "published");
    assert(Number.isFinite(Date.parse(published.reviewed_at)));
    assert.equal((await structuredRef.get()).get("reviewed_by_id"), "staff");
    await publish().expect(400);
    const outcome = await request(api).get(`${queue}/${structuredDraft.id}`).set(reviewer).expect(200);
    assert.equal(outcome.body.data.plan.status, "published");
    await request(api).get(`/diet-plans/${structuredDraft.id}`).set(client).expect(200);
    assert.deepEqual((await loadQueue().expect(200)).body.data.reviews, []);
    await enableReview(false);
    denied(await loadQueue());
  });

  it("allows the assigned dietitian to add, remove and change meals while the plan is a draft", async () => {
    const { id, revision, mealDays } = await saveReviewableDraft();
    mealDays[0] = { meals: [{ food_ids: ["lentils"] }] };
    mealDays[1] = { meals: [{ food_ids: ["rice"] }, { food_ids: ["lentils"] }] };
    mealDays[2] = { meals: [] };
    const updated = await request(api).patch(`${reviewPath}/${id}`).set(bearer("dietitian"))
      .send({ ...reviewDraft, revision, meal_days: mealDays }).expect(200);
    assert.equal(updated.body.data.plan.status, "draft");
    assert.equal(updated.body.data.plan.version, null);
    assert.equal(updated.body.data.plan.submitted_at, undefined);
    const stored = await db.doc(`diet_plans/${id}`).get();
    assert.equal(stored.get("status"), "draft");
    assert.deepEqual(stored.get("meal_days"), mealDays);
  });
  it("persists submissions and rejects all subsequent dietitian edits", async () => {
    const { id, revision, mealDays } = await saveReviewableDraft();
    const path = `${reviewPath}/${id}`;
    const patchPlan = (fields: object) => request(api).patch(path).set(bearer("dietitian")).send(fields);
    const result = await patchPlan({ action: "submit", revision }).expect(200);
    const submitted = result.body.data.plan;
    assert.equal(submitted.status, "submitted");
    const ref = db.doc(`diet_plans/${id}`);
    const stored = (await ref.get()).data()!;
    const version = ref.collection("versions").doc(String(submitted.version));
    const snapshot = (await version.get()).data()!;
    assert.equal(stored.status, "submitted");
    assert.equal(snapshot.status, "submitted");
    assert.equal(submitted.submitted_at, (snapshot.created_at as Timestamp).toDate().toISOString());
    assert.deepEqual(stored.meal_days, mealDays);
    assert.deepEqual(snapshot.meal_days, mealDays);

    for (const change of [
      { meal_days: [{ meals: [...mealDays[0]!.meals, { food_ids: ["lentils"] }] }, ...mealDays.slice(1)] },
      { meal_days: [{ meals: [] }, ...mealDays.slice(1)] },
      { meal_days: [{ meals: [{ food_ids: ["lentils"] }] }, ...mealDays.slice(1)] },
      { food_ids: ["lentils"] },
      { title: "Changed title", description: "Changed notes" },
      { draft: false },
      { revision, title: "Stale editor" },
    ]) {
      const rejected = await patchPlan({ ...reviewDraft, revision: submitted.revision, ...change }).expect(400);
      assert.match(rejected.body.error, /submitted for review and is read-only/);
    }

    const detail = await request(api).get(`/diet-plans/${id}`).set(bearer("dietitian")).expect(200);
    const { submission, ...currentPlan } = detail.body.data.diet_plan;
    assert.deepEqual(currentPlan, submitted);
    assert.equal(submission.submitted_at, submitted.submitted_at);
    const reopened = await request(api).get(reviewPath).set(bearer("dietitian")).expect(200);
    assert.deepEqual(reopened.body.data.plans, [submitted]);
    assert.deepEqual((await ref.get()).data(), stored);
    assert.deepEqual((await version.get()).data(), snapshot);
  });
  it("tracks immutable submissions and restricts their details to the submitter and reviewing team", async () => {
    await Promise.all([
      db.doc("users/client").update({ full_name: "Client at submission" }),
      db.doc("users/dietitian").update({ full_name: "Dietitian at submission" }),
    ]);
    const { id, revision } = await saveReviewableDraft();
    const path = `/diet-plans/${id}`;
    const detail = (uid: string) => request(api).get(path).set(bearer(uid));
    const change = (uid: string, action: string, planRevision: number) => request(api)
      .patch(`${reviewPath}/${id}`).set(bearer(uid)).send({ action, revision: planRevision });
    const assignment = (dietitianId: string, staffIds: string[]) => request(api)
      .put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: dietitianId, staff_ids: staffIds }).expect(200);
    const planRef = db.doc(`diet_plans/${id}`);
    assert.equal((await detail("dietitian").expect(200)).body.data.diet_plan.submission, undefined);
    await change("dietitian", "submit", revision + 1).expect(400);
    assert((await planRef.collection("versions").get()).empty);
    assert.equal((await planRef.get()).get("latest_submission_version"), undefined);

    const saved = (await change("dietitian", "submit", revision).expect(200)).body.data.plan;
    const versionRef = planRef.collection("versions").doc(String(saved.version));
    const snapshot = (await versionRef.get()).data()!;
    const event = await db.doc(`audit_events/${snapshot.submission_id}`).get();
    assert.equal(event.get("action"), "plan.submitted");
    assert.equal(event.get("target_id"), id);
    assert((event.get("occurred_at") as Timestamp).isEqual(snapshot.created_at as Timestamp));
    assert.equal((await planRef.get()).get("latest_submission_version"), saved.version);
    const expected = {
      submission_id: event.id, plan_id: id, client_id: "client", client_name: "Client at submission",
      dietitian_id: "dietitian", dietitian_name: "Dietitian at submission", previous_status: "draft", new_status: "submitted",
      submitted_at: (snapshot.created_at as Timestamp).toDate().toISOString(),
    };
    assert.equal(expected.submitted_at, saved.submitted_at);
    await Promise.all([
      db.doc("users/client").update({ full_name: "Renamed client" }),
      db.doc("users/dietitian").update({ full_name: "Renamed dietitian" }),
    ]);
    for (const uid of ["dietitian", "staff"]) {
      assert.deepEqual((await detail(uid).expect(200)).body.data.diet_plan.submission, expected);
    }
    for (const uid of ["client", "other", "ceo"]) denied(await detail(uid));
    const versionPath = `${path}/versions/${saved.version}`;
    const original = await request(api).get(versionPath).set(bearer("dietitian")).expect(200);
    assert.deepEqual(original.body.data.diet_plan.submission, expected);
    await request(api).patch(versionPath).set(bearer("dietitian")).send({ previous_status: "published" }).expect(405);
    await request(api).delete(versionPath).set(bearer("dietitian")).expect(405);

    const direct = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/${versionRef.path}`;
    assert.equal((await fetch(direct, { method: "PATCH", headers: { ...bearer("staff"), "Content-Type": "application/json" },
      body: JSON.stringify({ fields: { client_name: { stringValue: "Altered" } } }),
    })).status, 403);
    assert.equal((await fetch(direct, { method: "DELETE", headers: bearer("staff") })).status, 403);

    await assignment("dietitian", ["staff", "ceo"]);
    assert.deepEqual((await detail("ceo").expect(200)).body.data.diet_plan.submission, expected);
    for (const uid of ["dietitian", "ceo"]) denied(await change(uid, "publish", saved.revision));
    await seedPublicationHistory();
    await change("staff", "publish", saved.revision).expect(200);
    assert.deepEqual((await detail("staff").expect(200)).body.data.diet_plan.submission, expected);
    assert.equal((await detail("client").expect(200)).body.data.diet_plan.submission, undefined);

    await request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role: "dietitian" }).expect(200);
    await assignment("other", ["staff", "ceo"]);
    denied(await detail("dietitian"));
    assert.equal((await detail("other").expect(200)).body.data.diet_plan.submission, undefined);
    const replacement = await request(api).get(versionPath).set(bearer("other")).expect(200);
    assert.equal(replacement.body.data.diet_plan.submission, undefined);
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_nutrition_records: false }).expect(200);
    denied(await detail("staff"));
    assert.deepEqual((await versionRef.get()).data(), snapshot);
  });
  it("rolls back the draft, submission tracking and notification event when the database commit fails", async context => {
    const { id, revision } = await saveReviewableDraft();
    const ref = db.doc(`diet_plans/${id}`);
    const before = (await ref.get()).data();
    const submit = () => request(api).patch(`${reviewPath}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision });
    const append = FirestoreAuditWriter.prototype.appendWithEvent;
    const failedCommit = context.mock.method(FirestoreAuditWriter.prototype, "appendWithEvent", function (
      this: FirestoreAuditWriter, ...args: Parameters<FirestoreAuditWriter["appendWithEvent"]>
    ) {
      const auditId = append.apply(this, args);
      if (args[2] === "plan.submitted") args[0].update(db.doc("test_missing/submission-commit"), { fail: true });
      return auditId;
    });
    const rejected = await submit().expect(503);
    assert.equal(rejected.body.code, "plan-submission-unavailable");
    assert(!JSON.stringify(rejected.body).includes("test_missing"));
    failedCommit.mock.restore();

    assert.deepEqual((await ref.get()).data(), before);
    const detail = await request(api).get(`/diet-plans/${id}`).set(bearer("dietitian")).expect(200);
    assert.equal(detail.body.data.diet_plan.status, "draft");
    assert.equal(detail.body.data.diet_plan.revision, revision);
    const auditEvents = db.collection("audit_events").where("target_id", "==", id);
    const outbox = db.collection("workflow_outbox").where("target_id", "==", id);
    assert((await ref.collection("versions").get()).empty);
    assert((await auditEvents.get()).docs.every(doc => doc.get("action") !== "plan.submitted"));
    assert((await outbox.get()).empty);
    assert((await db.collection("notifications").where("reference_id", "==", id).get()).empty);

    const retried = await submit().expect(200);
    assert.equal(retried.body.data.plan.status, "submitted");
    assert.equal((await submit().expect(409)).body.code, "plan-already-submitted");
    assert.equal((await ref.collection("versions").get()).size, 1);
    assert.equal((await auditEvents.get()).docs.filter(doc => doc.get("action") === "plan.submitted").length, 1);
    assert.equal((await outbox.get()).size, 1);
  });

  it("creates one submission and one notice after request races, delivery failure and retries", async context => {
    const { id, revision } = await saveReviewableDraft();
    const submit = (draftRevision: number) => request(api).patch(`${reviewPath}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: draftRevision });
    const results = await Promise.all([submit(revision), submit(revision), submit(revision)]);
    assert.deepEqual(results.map(result => result.status).sort(), [200, 409, 409]);
    for (const rejected of results.filter(result => result.status === 409)) {
      assert.equal(rejected.body.code, "plan-already-submitted");
      assert.match(rejected.body.error, /already been submitted for review/);
    }

    const submitted = results.find(result => result.status === 200)!.body.data.plan;
    assert.equal(submitted.status, "submitted");
    assert.equal(submitted.revision, revision + 1);
    for (const replayRevision of [revision, submitted.revision]) {
      const replay = await submit(replayRevision).expect(409);
      assert.equal(replay.body.code, "plan-already-submitted");
    }
    const ref = db.doc(`diet_plans/${id}`);
    assert.equal((await ref.get()).get("revision"), submitted.revision);
    const versions = await ref.collection("versions").get();
    assert.deepEqual(versions.docs.map(doc => doc.id), [String(submitted.version)]);
    const events = await db.collection("audit_events").where("target_id", "==", id).get();
    assert.deepEqual(events.docs.filter(doc => doc.get("action") === "plan.submitted")
      .map(doc => doc.get("version")), [submitted.version]);

    const queued = await db.collection("workflow_outbox").where("target_id", "==", id).get();
    assert.deepEqual(queued.docs.map(doc => doc.get("event_type")), ["plan.submitted"]);
    assert.deepEqual(versions.docs.map(doc => doc.get("submission_id")), [queued.docs[0]!.id]);
    if (automaticDelivery) return;
    const eventId = queued.docs[0]!.id;
    const deliveryState = db.doc(`outbox_deliveries/${eventId}`);
    const notices = db.collection("notifications").where("reference_id", "==", id);
    assert((await notices.get()).empty);

    let now = Date.now();
    const worker = new HostedWorkflowDelivery(db, () => now);
    const failOnce = context.mock.method(FirestoreNotificationRepository.prototype, "createManyInTransaction",
      async () => { throw new Error("Notification store unavailable"); });
    assert.equal(await worker.drain(eventId), 0);
    assert.equal((await deliveryState.get()).get("state"), "retry");
    assert((await notices.get()).empty);
    assert.equal((await ref.get()).get("status"), "submitted");
    assert.equal((await ref.get()).get("revision"), submitted.revision);
    assert.equal((await submit(revision).expect(409)).body.code, "plan-already-submitted");
    failOnce.mock.restore();

    now = (await deliveryState.get()).get("next_attempt_at").toMillis();
    const anotherWorker = new HostedWorkflowDelivery(db, () => now);
    assert.deepEqual((await Promise.all([worker.drain(eventId), anotherWorker.drain(eventId)])).sort(), [0, 1]);
    assert.equal(await worker.drain(eventId), 0);
    assert.equal((await deliveryState.get()).get("attempt_count"), 2);
    assert.deepEqual((await notices.get()).docs.map(doc => doc.get("recipient_id")), ["staff"]);
  });

  it("notifies only assigned reviewers and protects the notice and linked plan after access is revoked", {
    skip: automaticDelivery,
  }, async () => {
    const { id, revision } = await saveReviewableDraft();
    const assignment = "/admin/clients/client/assignment";
    const prefs = "/privacy/preferences";
    const staff = bearer("staff");
    await Promise.all([
      db.doc("users/client").update({ full_name: "Client A" }),
      db.doc("users/dietitian").update({ full_name: "Dietitian B" }),
      request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role: "staff" }).expect(200),
    ]);
    const events = db.collection("workflow_outbox").where("target_id", "==", id);
    const path = `${reviewPath}/${id}`;
    assert((await events.get()).empty);
    await request(api).patch(path).set(bearer("dietitian")).send({ action: "submit", revision: revision + 1 }).expect(400);
    assert((await events.get()).empty);
    await request(api).patch(path).set(bearer("dietitian")).send({ action: "submit", revision }).expect(200);
    const event = (await events.get()).docs[0]!;
    const notices = db.collection("notifications").where("reference_id", "==", id);
    assert((await notices.get()).empty);
    assert.equal(await new HostedWorkflowDelivery(db).drain(event.id), 1);
    const [notice] = (await notices.get()).docs;
    assert(notice);
    assert.equal(notice.get("recipient_id"), "staff");
    assert.equal((await notices.get()).size, 1);

    const inbox = "/notifications";
    const noticePath = `${inbox}/${notice.id}`;
    const planPath = `/diet-plans/${id}`;
    const expected = {
      id: notice.id, recipient_id: "staff", title: "New Diet Plan Submitted", type: "diet_plan",
      message: `Client: Client A\nDietitian: Dietitian B\nPlan ID: ${id}`, reference_id: id, is_read: false,
      created_at: (event.get("occurred_at") as Timestamp).toDate().toISOString(),
    };
    assert.equal(expected.created_at, ((await db.doc(`diet_plans/${id}`).get()).get("updated_at") as Timestamp).toDate().toISOString());
    const listed = await request(api).get(inbox).set(staff).expect(200);
    assert.deepEqual(listed.body.data.notifications.find((row: { id: string }) => row.id === notice.id), expected);
    assert.deepEqual((await request(api).get(noticePath).set(staff).expect(200)).body.data.notification, expected);
    const detail = await request(api).get(planPath).set(staff).expect(200);
    assert.equal(detail.body.data.diet_plan.id, id);
    assert.equal(detail.body.data.diet_plan.status, "submitted");
    assert.equal((await request(api).patch(`${noticePath}/read`).set(staff).expect(200)).body.data.notification.is_read, true);
    for (const uid of ["ceo", "dietitian", "client", "other"]) {
      const headers = bearer(uid);
      const response = await request(api).get(inbox).set(headers).expect(200);
      assert(!response.body.data.notifications.some((row: { id: string }) => row.id === notice.id));
      denied(await request(api).get(noticePath).set(headers));
      denied(await request(api).patch(`${noticePath}/read`).set(headers));
      if (uid !== "dietitian") denied(await request(api).get(planPath).set(headers));
    }

    // A notice saved for an assigned admin before this rule is hidden as well.
    await request(api).put(assignment).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
    await db.doc("notifications/earlier-admin-notice").set({ ...notice.data(), recipient_id: "ceo",
      event_key: String(notice.get("event_key")).replace(/staff$/, "ceo") });
    assert.deepEqual((await request(api).get(inbox).set(bearer("ceo")).expect(200)).body.data.notifications, []);
    await db.doc("notifications/earlier-admin-notice").delete();

    await notice.ref.update({ is_read: false });
    await request(api).patch(prefs).set(bearer("client")).send({ share_nutrition_records: false }).expect(200);
    const hidden = await request(api).get(inbox).set(staff).expect(200);
    assert.deepEqual(hidden.body.data.notifications, []);
    denied(await request(api).get(noticePath).set(staff));
    denied(await request(api).get(planPath).set(staff));
    await request(api).patch(prefs).set(bearer("client")).send({ share_nutrition_records: true }).expect(200);
    await request(api).get(noticePath).set(staff).expect(200);
    await request(api).put(assignment).set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: [] }).expect(200);
    denied(await request(api).patch(`${noticePath}/read`).set(staff));
    const ordinary = await new FirestoreNotificationRepository(db).createIfAbsent({
      id: "task-notice", recipientId: "staff", referenceId: "task-1", type: "task",
      eventKey: "task:task-1:staff", title: "Task assigned", message: "Open the task for details.",
    });
    const markAll = await request(api).patch(`${inbox}/read-all`).set(staff).expect(200);
    assert.equal(markAll.body.data.updated_count, 1);
    const remaining = await request(api).get(inbox).set(staff).expect(200);
    assert.deepEqual(remaining.body.data.notifications.map((row: { id: string; is_read: boolean }) =>
      [row.id, row.is_read]), [[ordinary.notification.id, true]]);
    assert.equal((await notice.ref.get()).get("is_read"), false);
    denied(await request(api).get(planPath).set(staff));
  });
  it("rejects missing or empty plan days and checks every scheduled ingredient on submit", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    const intake = db.doc("client_intakes/client");
    await Promise.all([
      intake.set({ client_id: "client", status: "submitted", allergies: [], dietary_restrictions: [] }),
      db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] }),
      db.doc("food_catalog/peanut-oil").set({ name: "Peanut oil", allergens: ["Peanuts"], restriction_conflicts: [] }),
    ]);
    const path = "/clients/client/diet-plans";
    const draft = { title: "15-day plan", description: "Test plan", draft: true };
    const create = (fields: object) => request(api).post(path).set(bearer("dietitian")).send({ ...draft, ...fields });
    const clean = scheduled("rice");
    const tooMany = [...clean, clean[0]];
    assert.match((await create({ meal_days: tooMany }).expect(400)).body.error, /exactly 15 days/);
    assert.match((await create({ meal_days: [{ meals: [{ food_ids: [] }] }] }).expect(400)).body.error,
      /Day 1, meal 1 needs at least one catalog ingredient/);

    const legacy = (await create({ food_ids: ["rice"] }).expect(201)).body.data.plan;
    const submit = (id: string, revision: number) => request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision });
    assert.match((await submit(legacy.id, legacy.revision).expect(400)).body.error, /exactly 15 days \(found 0\)/);

    const partial = clean.slice(0, 14);
    partial[1] = { meals: [] };
    partial[6] = { meals: [] };
    partial[0]!.meals.push({ food_ids: ["peanut-oil"] });
    const { id, revision } = (await create({ meal_days: partial }).expect(201)).body.data.plan;
    const stored = db.doc(`diet_plans/${id}`);
    await stored.update({ meal_days: tooMany });
    assert.match((await submit(id, revision).expect(400)).body.error, /exactly 15 days/);
    await stored.update({ meal_days: [...partial, partial[2]] });
    const empty = await submit(id, revision).expect(400);
    assert.match(empty.body.error, /Add at least one meal to days 2, 7\./);
    assert.doesNotMatch(empty.body.error, /exactly 15 days/);
    await stored.update({ meal_days: partial });
    await intake.update({ allergies: ["peanuts"] });
    const blocked = await submit(id, revision).expect(400);
    assert.match(blocked.body.error, /exactly 15 days \(found 14\)/);
    assert.match(blocked.body.error, /Add at least one meal to days 2, 7, 15\./);
    assert.match(blocked.body.error, /Allergy conflict detected: Peanut oil contains Peanuts/);
    assert.equal((await stored.get()).get("revision"), revision);
    assert.equal((await stored.get()).get("status"), "draft");
    assert.equal((await stored.collection("versions").get()).size, 0);

    await intake.update({ allergies: [] });
    const complete = scheduled("rice");
    const saved = (await request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ ...draft, revision, meal_days: complete }).expect(200)).body.data.plan;
    const submitted = (await submit(id, saved.revision).expect(200)).body.data.plan;
    assert.equal(submitted.status, "submitted");
    assert.deepEqual(submitted.meal_days, complete);
    assert.deepEqual((await stored.collection("versions").doc(String(submitted.version)).get()).get("meal_days"), complete);
  });
  it("blocks meal plan food conflicts and rechecks a saved draft before review", async () => {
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
  it("checks vegetarian and vegan meal plan food tags before adding and submitting", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    const path = "/clients/client/diet-plans";
    const intake = db.doc("client_intakes/client");
    const catalog = (id: string) => db.doc(`food_catalog/${id}`);
    const food = (name: string, dietary_tags: string[]) => ({ name, dietary_tags, allergens: [], restriction_conflicts: [] });
    await Promise.all([
      intake.set({ client_id: "client", status: "submitted", allergies: [],
        restrictions: { dietary_restrictions: "  Vegetarian diet " } }),
      catalog("custard").set(food("Custard", ["vegetarian", "Contains dairy", "contains_eggs"])),
      catalog("vegan-bowl").set(food("Vegan bowl", ["vegan"])),
      catalog("meat-pie").set(food("Meat pie", ["vegetarian", "contains meat"])),
      catalog("unknown").set(food("Unverified bowl", [])),
    ]);
    const options = async () => Object.fromEntries((await request(api)
      .get(`${path}/food-options`).set(bearer("dietitian")).expect(200)).body.data.foods
      .map((option: { id: string; restriction_conflicts: string[] }) => [option.id, option.restriction_conflicts]));
    assert.deepEqual(await options(), {
      custard: [], "vegan-bowl": [], "meat-pie": ["Vegetarian (contains meat)"],
      unknown: ["Vegetarian (compatibility not verified)"],
    });
    const draft = { title: "Lunch plan", description: "Synthetic test meal plan.", draft: true };
    const blockedAdd = await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, food_ids: ["meat-pie"] }).expect(400);
    assert.match(blockedAdd.body.error, /Vegetarian \(contains meat\)/);
    const created = await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, meal_days: scheduled("custard", "vegan-bowl") }).expect(201);
    const { id, revision } = created.body.data.plan;

    await intake.update({ "restrictions.dietary_restrictions": "None", responses: { food_preferences: "Rice; Vegan" } });
    const veganWarning = "Vegan (contains dairy, contains eggs)";
    assert.deepEqual(await options(), {
      custard: [veganWarning], "vegan-bowl": [], "meat-pie": ["Vegan (contains meat)"],
      unknown: ["Vegan (compatibility not verified)"],
    });
    const submit = (planRevision: number) => request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: planRevision });
    assert.match((await submit(revision).expect(400)).body.error, /Vegan \(contains dairy, contains eggs\)/);
    const revised = await request(api).patch(`${path}/${id}`).set(bearer("dietitian"))
      .send({ ...draft, revision, food_acknowledgements: [
        { food_id: "custard", allergens: [], restrictions: [veganWarning], reason: "Synthetic test reason" },
      ] }).expect(200);
    const revisedRevision = revised.body.data.plan.revision;
    await catalog("custard").update({ dietary_tags: ["vegetarian", "contains eggs"] });
    assert.match((await submit(revisedRevision).expect(400)).body.error, /Vegan \(contains eggs\)/);
    await catalog("custard").update({ dietary_tags: ["vegetarian", "contains dairy", "contains eggs"] });
    assert.equal((await submit(revisedRevision).expect(200)).body.data.plan.status, "submitted");
  });
  it("denies direct Firestore role escalation, other-account reads and audit writes/deletes", async () => {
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
  it("blocks unverified email accounts from protected data while keeping account provisioning available", async () => {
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
  it("the serverless host adapter enforces the same backend permissions", async () => {
    const hosted = createFitnepApi();
    denied(await request(hosted).get("/admin/users").set(bearer("staff")));
    denied(await request(hosted).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(hosted).head("/ADMIN/AUDIT-LOGS/").set(bearer("staff")).expect(403);
    await request(hosted).get("/admin/users").set(bearer("ceo")).expect(200);
    await request(hosted).get("/ADMIN/USERS/").set(bearer("ceo")).expect(200);
  });
  it("audit resources and IDs never copy credential-like paths", async () => {
    const credential = "xkeysib-" + "a".repeat(60);
    denied(await request(api).patch("/admin/users/" + credential).set(bearer("client")).send({ role: "admin" }));
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 1);
    assert.equal(logs.docs[0]!.get("resource"), "admin_user_management");
    assert.equal(logs.docs[0]!.get("record_id"), null);
    assert(!JSON.stringify(logs.docs[0]!.data()).includes(credential));
  });
  // Support Chat foundation (B3): service-level rules; the HTTP routes come in B4.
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

  it("for plans published before publication recorded the unlock, stays locked without writing until one is valid, then unlocks once for good", async () => {
    const chat = new SupportChatService(db, new FirestoreAuditWriter(db));
    const client = await chatUser("client");
    const conversation = db.doc("conversations/client");
    // No intake, consultation or plan yet: locked, nothing written.
    assert.deepEqual(await chat.open(client, "client"), { status: "locked" });
    assert.equal((await conversation.get()).exists, false);
    // Onboarding complete, but plans are only drafts, submitted, or published before the consultation.
    const completedAt = Date.now() - 2 * 86_400_000;
    await seedPublicationHistory("client", completedAt);
    await db.doc("diet_plans/draft-plan").set({ client_id: "client", status: "draft", version: 1 });
    await db.doc("diet_plans/submitted-plan").set({ client_id: "client", status: "submitted", version: 1 });
    await db.doc("diet_plans/early-plan").set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(completedAt - 60_000) });
    await db.doc("diet_plans/other-client-plan").set({ client_id: "other", status: "published", version: 1,
      published_at: Timestamp.fromMillis(completedAt + 60_000) });
    assert.deepEqual(await chat.open(client, "client"), { status: "locked" });
    assert.equal((await conversation.get()).exists, false);
    assert.equal((await chatAudits()).length, 0);

    // Two valid published plans: the earlier one unlocks.
    const firstAt = completedAt + 3_600_000;
    await db.doc("diet_plans/first-plan").set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(firstAt) });
    await db.doc("diet_plans/later-plan").set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(firstAt + 3_600_000) });
    const before = Date.now();
    const [opened, concurrent] = await Promise.all([chat.open(client, "client", "chat-open-1"),
      chat.open(client, "client", "chat-open-2")]);
    assert.deepEqual(opened, concurrent);
    assert.equal(opened.status, "unlocked");
    const stored = (await conversation.get()).data()!;
    assert.deepEqual(Object.keys(stored).sort(), ["client_id", "created_at", "kind", "last_client_message_at",
      "last_message_at", "last_staff_message_at", "unlocked_at", "unlocked_plan_id"]);
    assert.equal(stored.kind, "support_chat");
    assert.equal(stored.client_id, "client");
    assert.equal(stored.unlocked_plan_id, "first-plan");
    assert.equal(stored.unlocked_at.toMillis(), firstAt);
    assert(stored.created_at.toMillis() >= before - 5_000);
    assert.equal(stored.last_message_at, null);
    if (opened.status === "unlocked") {
      assert.deepEqual(opened.conversation, { client_id: "client", created_at: stored.created_at.toDate().toISOString(),
        unlocked_at: new Date(firstAt).toISOString(), last_message_at: null, last_client_message_at: null,
        last_staff_message_at: null });
    }
    // One creation, audited once with identifiers only.
    const audits = await chatAudits();
    assert.equal(audits.length, 1);
    assert.deepEqual(Object.keys(audits[0]!.data()).sort(), ["action", "actor_id", "actor_name", "actor_role",
      "client_id", "correlation_id", "id", "occurred_at", "outcome", "target_id", "target_type"]);
    assert.equal(audits[0]!.get("action"), "chat.conversation_created");
    assert.equal(audits[0]!.get("target_type"), "support_chat");
    assert.equal(audits[0]!.get("target_id"), "client");
    assert.equal(audits[0]!.get("client_id"), "client");

    // Package expiry keeps it unlocked.
    await db.doc("customer_purchases/client/purchases/active-package").update({
      purchased_at: Timestamp.fromMillis(Date.now() - 3 * 86_400_000),
      expires_at: Timestamp.fromMillis(Date.now() - 86_400_000) });
    assert.deepEqual(await chat.open(client, "client"), opened);
    // An intake re-request, a removed package and an unpublished plan would lock a new client,
    // but the recorded unlock stays.
    await db.doc("client_intakes/client").update({ status: "information_requested",
      review_action: "information_requested" });
    await db.doc("customer_purchases/client/purchases/active-package").delete();
    await db.doc("diet_plans/first-plan").update({ status: "draft" });
    assert.equal(await db.runTransaction(tx => firstValidPublication(db, "client", tx)), null);
    assert.deepEqual(await chat.open(client, "client"), opened);
    assert.deepEqual((await conversation.get()).data(), stored);
    assert.equal((await chatAudits()).length, 1);
  });

  it("lets the client and currently assigned staff into Support Chat, never the dietitian or admins", async () => {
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
    assert.deepEqual(await db.runTransaction(tx => chat.authorize(tx, client, "client", "send")), { canSend: true });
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

  it("never returns Support Chat documents from the legacy conversation and message routes", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true, share_support_chat: true }).expect(200);
    // Records that pass every legacy participant, sender and recipient check.
    const thread = { client_id: "client", participant_ids: ["client", "staff"], last_message: "Thread text" };
    const message = { client_id: "client", sender_id: "client", recipient_id: "staff", body: "Message text" };
    await db.doc("conversations/plain-thread").set(thread);
    await db.doc("messages/plain-message").set(message);
    await db.doc("conversations/client").set({ ...thread, kind: "support_chat", last_message: "Chat text" });
    await db.doc("messages/chat-message").set({ ...message, kind: "support_chat", body: "Chat text" });
    for (const uid of ["client", "staff"]) {
      const plainThread = await request(api).get("/conversations/plain-thread").set(bearer(uid)).expect(200);
      assert.equal(plainThread.body.data.conversation.last_message, "Thread text");
      const plainMessage = await request(api).get("/messages/plain-message").set(bearer(uid)).expect(200);
      assert.equal(plainMessage.body.data.message.body, "Message text");
      for (const path of ["/conversations/client", "/messages/chat-message"]) {
        const response = await request(api).get(path).set(bearer(uid));
        denied(response);
        assert(!JSON.stringify(response.body).includes("Chat text"));
      }
    }
  });

  it("checks each workflow's owner fields and restricts financial data to its owner or authorized business admin", async () => {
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
  it("allows assignment without a package and rejects stale dietitian grants across both APIs", async () => {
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
  it("saves assignments for inactive clients through both APIs and activates only the saved grant", async () => {
    const legacy = "/admin/clients/other/assignment";
    const current = "/admin/client-assignments/other";
    const status = (account_status: "active" | "inactive") => request(api)
      .patch("/admin/clients/other/status").set(bearer("ceo")).send({ account_status }).expect(200);
    const adminProfile = async () => (await request(api).get("/admin/clients/other")
      .set(bearer("ceo")).expect(200)).body.data.client;
    const dietitianProfile = () => request(api).get("/dietitian/assigned-clients/other").set(bearer("dietitian"));
    const assignDietitian = () => request(api).put(current).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian" }).expect(200);

    await status("inactive");
    await request(api).put(legacy).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    assert.equal((await adminProfile()).assignedDietitianId, "dietitian");
    denied(await dietitianProfile());
    await request(api).put(legacy).set(bearer("ceo"))
      .send({ dietitian_id: null, staff_ids: [] }).expect(200);
    assert.equal((await adminProfile()).assignedDietitianId, "");

    await assignDietitian();
    const assignment = db.doc("client_assignments/other");
    const version = (await assignment.get()).get("version");
    assert.equal(version, 3);
    await assignDietitian();
    assert.equal((await assignment.get()).get("version"), version);
    assert.equal((await adminProfile()).assignedDietitianId, "dietitian");
    const careTeam = await request(api).get(legacy).set(bearer("ceo")).expect(200);
    assert.equal(careTeam.body.data.assignment.dietitian_id, "dietitian");
    assert.equal((await db.doc(`client_assignment_history/other_v${version}`).get()).get("dietitian_id"), "dietitian");
    denied(await dietitianProfile());

    await status("active");
    await dietitianProfile().expect(200);
    await status("inactive");
    await assignDietitian();
    for (const role of ["staff", "client"]) {
      await request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role }).expect(200);
    }
    await status("active");
    assert.equal((await adminProfile()).assignedDietitianId, "");
    denied(await dietitianProfile());
  });
  it("audits plans and conversations before returning content and revokes stale support grants", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "ceo"], team_member_role_revisions: { staff: 0, ceo: 0 },
    });
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await seedPublicationHistory();
    await db.doc("diet_plans/plan").set({
      client_id: "client", title: "Clinical plan", description: "Sensitive plan details", created_at: Timestamp.now(),
    });
    await db.doc("conversations/thread").set({ client_id: "client",
      participant_ids: ["client", "dietitian", "staff", "ceo"], body: "Sensitive conversation" });
    const paths = ["/clients/client/diet-plans", "/diet-plans/plan", "/conversations/thread"];
    for (const uid of ["client", "dietitian", "staff", "ceo"]) {
      for (const path of paths) {
        const result = await request(api).get(path).set(bearer(uid)).expect(200);
        const events = await db.collection("audit_events").where("correlation_id", "==", result.headers["x-request-id"]).get();
        assert.equal(events.size, 1);
        const event = events.docs[0]!;
        assert.equal(event.get("actor_id"), uid);
        assert.equal(event.get("action"), "health.read");
        assert.equal(event.get("client_id"), "client");
        assert(!JSON.stringify(event.data()).includes("Sensitive"));
        if (path === paths[0]) assert.deepEqual(event.get("record_ids"), ["plan"]);
      }
    }
    for (const path of paths) denied(await request(api).get(path).set(bearer("other")));
    const dependencies = createFitnepDependencies(auth, db);
    const unavailable = createNotificationApp({ ...dependencies,
      privateRecordsStore: new FirestorePrivateRecordsStore(db, dependencies.privacyPreferencesRepository, {
        appendInTransaction() { throw new AuditUnavailableError(); },
      }),
    });
    const successfulReads = await db.collection("audit_events").where("action", "==", "health.read").get();
    for (const path of paths) {
      const result = await request(unavailable).get(path).set(bearer("staff")).expect(503);
      assert(!JSON.stringify(result.body).includes("Sensitive"));
    }
    assert.equal((await db.collection("audit_events").where("action", "==", "health.read").get()).size, successfulReads.size);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "client" }).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    for (const path of paths) denied(await request(api).get(path).set(bearer("staff")));
    await db.doc("privacy_acceptances/client").update({ policy_version: "1" });
    for (const uid of ["dietitian", "ceo"]) {
      for (const path of paths) denied(await request(api).get(path).set(bearer(uid)));
    }
    await request(api).get(paths[1]!).set(bearer("client")).expect(200);
  });
  it("previews and applies migration without overwriting existing roles", async () => {
    await auth.createUser({ uid: "legacy", email: "legacy@fitnep.test", password: "Password!123" });
    await auth.setCustomUserClaims("legacy", { role: "staff" });
    const execute = promisify(execFile);
    const preview = await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project]);
    assert.match(preview.stdout, /"mode":"preview"/);
    assert.equal((await db.collection("users").doc("legacy").get()).exists, false);
    const applied = await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project, "--apply"]);
    assert.match(applied.stdout, /"migrated":1/);
    assert.equal((await accounts.get("legacy")).role, "staff");
    assert.equal((await accounts.get("ceo")).role, "admin");
    await assert.rejects(execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project,
      "--apply", "--bootstrap-admin=client"]));
    assert.equal((await accounts.get("client")).role, "client");
    await db.collection("users").doc("ceo").update({ role: "client" });
    await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project,
      "--apply", "--bootstrap-admin=client"]);
    assert.equal((await accounts.get("client")).role, "admin");
    assert.equal((await accounts.get("ceo")).role, "client");
  });
  it("serves onboarding progress to the client and only their assigned staff", async () => {
    const own = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    const progress = own.body.data.onboarding;
    assert.deepEqual(progress.steps.map((step: { key: string }) => step.key),
      ["registration", "package", "payment", "intake", "consultation", "plan"]);
    assert.deepEqual(progress.steps.map((step: { state: string }) => step.state),
      ["completed", "completed", "completed", "not_started", "not_started", "locked"]);
    assert.equal(progress.current_step, "intake");
    assert.equal(progress.completed_count, 3);
    assert.equal(progress.total, 6);

    for (const uid of ["dietitian", "staff", "ceo"]) {
      denied(await request(api).get("/onboarding/me").set(bearer(uid)));
    }
    denied(await request(api).get("/clients/client/onboarding").set(bearer("dietitian")));
    denied(await request(api).get("/clients/client/onboarding").set(bearer("client")));

    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    denied(await request(api).get("/clients/client/onboarding").set(bearer("other")));
    for (const uid of ["dietitian", "staff"]) {
      const assigned = await request(api).get("/clients/client/onboarding").set(bearer(uid)).expect(200);
      const steps = assigned.body.data.onboarding.steps;
      assert.equal(assigned.body.data.onboarding.current_step, "intake");
      assert.equal(steps[3].state, "not_started");
      assert.equal(steps[3].redacted, true);
      assert.equal(steps[5].redacted, true);
    }
  });
  it("schedules and cancels consultations for the care team", async () => {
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
  it("rejects consultation scheduling before the client submits their intake", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    const scheduledAt = new Date(Date.now() + 2 * 86_400_000).toISOString();
    const body = { scheduled_at: scheduledAt, duration_minutes: 45, mode: "video",
      location: "https://meet.example.test/room", notes: "Bring your intake notes." };
    const beforeIntake = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body);
    assert.equal(beforeIntake.status, 409);
    assert.equal(beforeIntake.body.error, "The client has not submitted their intake.");

    // An intake draft is not a submission, so scheduling stays rejected.
    await db.doc("client_intakes/client").set({ client_id: "client", version: 0, status: "draft" });
    const draftOnly = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body);
    assert.equal(draftOnly.status, 409);
    assert.equal(draftOnly.body.error, "The client has not submitted their intake.");

    // Once the intake is submitted, the care team can schedule.
    await seedSubmittedIntake("client");
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body).expect(201);
    assert.equal(created.body.data.consultation.status, "scheduled");
  });
  it("serves a dietitian only the agenda of currently assigned clients", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/dietitian").update({ full_name: "Assigned Dietitian" });
    await db.doc("users/client").update({ full_name: "Client One" });
    const day = 86_400_000;
    const attendance = (offset: number) =>
      videoBody(new Date(Date.now() + offset * day).toISOString());

    const scheduled = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(1)).expect(201);
    const completed = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(2)).expect(201);
    // Completion is only allowed once the appointment has started, so move the
    // stored appointment into the past before closing it.
    await db.doc("consultations/" + completed.body.data.consultation.id).update({
      scheduled_at: Timestamp.fromDate(new Date(Date.now() - 2 * day)),
    });
    await request(api).patch("/consultations/" + completed.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "completed" }).expect(200);
    const cancelled = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(3)).expect(201);
    await request(api).patch("/consultations/" + cancelled.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);

    const agenda = await request(api).get("/dietitian/consultations")
      .set(bearer("dietitian")).expect(200);
    const rows = agenda.body.data.consultations as Record<string, unknown>[];
    assert.equal(rows.length, 3);
    assert(rows.every(row => row.client_name === "Client One"));
    assert(rows.every(row => row.location === "https://meet.example.test/room"));
    assert.deepEqual(rows.map(row => row.status).sort(), ["cancelled", "completed", "scheduled"]);
    assert(rows.some(row => row.id === scheduled.body.data.consultation.id));

    for (const uid of ["client", "other", "staff", "ceo"]) {
      denied(await request(api).get("/dietitian/consultations").set(bearer(uid)));
    }

    const secondDietitian = await extraDietitian("agenda-dietitian");
    const empty = await request(api).get("/dietitian/consultations")
      .set({ Authorization: "Bearer " + secondDietitian }).expect(200);
    assert.deepEqual(empty.body.data.consultations, []);

    // Reassigning the client moves the whole agenda to the new dietitian.
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "agenda-dietitian", staff_ids: [] }).expect(200);
    const former = await request(api).get("/dietitian/consultations")
      .set(bearer("dietitian")).expect(200);
    assert.deepEqual(former.body.data.consultations, []);
    const current = await request(api).get("/dietitian/consultations")
      .set({ Authorization: "Bearer " + secondDietitian }).expect(200);
    assert.equal(current.body.data.consultations.length, 3);
  });
  it("lets only the assigned dietitian complete a scheduled consultation", async () => {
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
      .send({ status: "completed", notes: "Changed with completion" });
    assert.equal(mixed.status, 400);
    await request(api).get("/consultations/" + id).set(bearer("client"))
      .expect(res => assert.equal(res.body.data.consultation.status, "scheduled"));

    // A future appointment cannot be closed before it happens.
    const early = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" });
    assert.equal(early.status, 409);
    assert.equal((await request(api).get("/consultations/" + id).set(bearer("client")))
      .body.data.consultation.status, "scheduled");
    await db.doc("consultations/" + id).update({
      scheduled_at: Timestamp.fromDate(new Date(Date.now() - 3_600_000)),
    });

    const completed = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" }).expect(200);
    assert.equal(completed.body.data.consultation.status, "completed");
    assert.equal(completed.body.data.consultation.completed_by, "dietitian");
    assert.equal(typeof completed.body.data.consultation.completed_at, "string");
    const stored = await db.doc("consultations/" + id).get();
    assert(stored.get("completed_at") instanceof Timestamp);
    assert.equal(stored.get("completed_by"), "dietitian");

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
  it("notifies the client and assigned dietitian once when a consultation is cancelled", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/client").update({ full_name: "Client One" });
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + 86_400_000).toISOString())).expect(201);
    const id: string = created.body.data.consultation.id;

    denied(await request(api).patch("/consultations/" + id).set(bearer("staff"))
      .send({ status: "cancelled" }));
    await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "cancelled" }).expect(200);

    const notifications = await db.collection("notifications").get();
    const cancelled = notifications.docs.filter(doc =>
      doc.get("type") === "consultation" && String(doc.get("event_key")).includes(":cancelled:"));
    assert.equal(cancelled.length, 2);
    const toClient = cancelled.find(doc => doc.get("recipient_id") === "client")!;
    const toDietitian = cancelled.find(doc => doc.get("recipient_id") === "dietitian")!;
    assert.equal(toClient.get("reference_id"), id);
    assert.match(toClient.get("message"), /cancelled/);
    assert.match(toClient.get("message"), /NPT/);
    assert.equal(toDietitian.get("reference_id"), id);
    assert.match(toDietitian.get("message"), /Client One/);
    assert.notEqual(toClient.get("event_key"), toDietitian.get("event_key"));

    // A second cancellation is rejected and never adds another notification.
    const repeat = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "cancelled" });
    assert.equal(repeat.status, 409);
    assert.equal((await db.collection("notifications").get()).size, notifications.size);

    // The cancelled appointment is still reachable from the notification.
    const detail = await request(api).get("/consultations/" + id).set(bearer("client")).expect(200);
    assert.equal(detail.body.data.consultation.status, "cancelled");
    await request(api).get("/consultations/" + id).set(bearer("dietitian")).expect(200);
  });
});
