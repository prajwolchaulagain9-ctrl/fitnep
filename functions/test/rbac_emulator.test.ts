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
import { nepalCalendarDate, nepalOffsetMinutes } from "../src/nepal_time";
import { buildPlanReturnedNotification } from "../src/plan_review_notifications";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";
import { requireClientScheduledMeal, readMealEditHistory } from "../src/client_daily_meals";
import { PermissionDeniedError } from "../src/authorization_policy";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { SupportChatService } from "../src/support_chat";
import { maxSupportChatAttachmentBytes, prepareSupportChatAttachment, SupportChatAttachmentError,
  type SupportChatAttachmentStorage }
  from "../src/support_chat_attachment_storage";
import { mealPhotoMessageRecord, messageFingerprint, SupportChatMessageService, supportChatMessageId,
  supportChatPhotoMessageId }
  from "../src/support_chat_messages";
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

  it("saves detailed meal adherence records with server timestamps, null options, edits and uniqueness", async () => {
    const offset = nepalOffsetMinutes * 60_000;
    const date = new Date(Date.now() + offset).toISOString().slice(0, 10);
    const midnight = Date.parse(date) - offset;
    const completedAt = midnight - 60_000;
    const publishedAt = Math.min(midnight + 60_000, Date.now());
    await seedPublicationHistory("client", completedAt);
    const plan = db.doc("diet_plans/adherence-plan");
    await plan.set({
      client_id: "client", status: "published", version: 1, title: "Adherence plan",
      created_at: Timestamp.fromMillis(completedAt - 1_000),
      published_at: Timestamp.fromMillis(publishedAt),
      days: [{ meals: [
        { title: "Breakfast", time: "07:30", items: [{ food_id: "oats", name: "Oats", unit: "g", amount: 50 }] },
        { title: "Snack", time: "10:30", items: [{ food_id: "apple", name: "Apple", unit: "g", amount: 100 }] },
        { title: "Lunch", time: "13:00", items: [{ food_id: "rice", name: "Rice", unit: "g", amount: 150 }] },
        { title: "Dinner", time: "19:30", items: [{ food_id: "dal", name: "Dal", unit: "g", amount: 100 }] },
      ] }],
    });

    const path = "/clients/client/daily-meals";
    const base = { plan_id: plan.id, plan_version: 1, scheduled_date: date };
    const write = (fields: Record<string, unknown>, uid = "client") =>
      request(api).put(path).set(bearer(uid)).send({ ...base, ...fields });
    const pending = (await request(api).get(path).set(bearer("client")).expect(200)).body.data;
    assert.equal(pending.day, 1);
    assert.equal(pending.plan.id, plan.id);
    assert.deepEqual(pending.statuses, {});
    assert.equal("records" in pending, false);

    const saves = [
      { meal_key: "meal-0", status: "logged", adherence_status: "followed", meal_name: "Spoofed name" },
      { meal_key: "meal-1", status: "logged", adherence_status: "partly_followed",
        meal_name: "Snack", note: "  Ate half  ", photo_url: "https://example.com/meal.jpg" },
      { meal_key: "meal-2", status: "logged", adherence_status: "replaced",
        meal_name: "Lunch", note: "", photo_url: null },
      { meal_key: "meal-3", status: "skipped", adherence_status: "skipped",
        meal_name: "Dinner", note: "Out for dinner", photo_url: null },
    ];
    const names = ["Breakfast", "Snack", "Lunch", "Dinner"];
    for (const [index, save] of saves.entries()) {
      const response = await write({ ...save, tracking_state: "logged" }).expect(200);
      const data = response.body.data as {
        status: string; already_recorded: boolean; adherence_status: string;
        record: Record<string, unknown>;
      };
      assert.equal(data.status, save.status);
      assert.equal(data.already_recorded, false);
      assert.equal(data.adherence_status, save.adherence_status);
      assert.equal(data.record.client_id, "client");
      assert.equal(data.record.plan_id, plan.id);
      assert.equal(data.record.plan_version, 1);
      assert.equal(data.record.meal_id, save.meal_key);
      assert.equal(data.record.meal_name, names[index]);
      assert.equal(data.record.tracking_state, "logged");
      assert.equal(data.record.adherence_status, save.adherence_status);
      assert.equal(data.record.local_date, date);
      assert.equal(data.record.timezone, "Asia/Kathmandu");
      assert.equal(typeof data.record.logged_at, "string");
      assert.equal(typeof data.record.updated_at, "string");
      assert.equal(data.record.note, save.meal_key === "meal-1" ? "Ate half"
        : save.meal_key === "meal-3" ? "Out for dinner" : null);
      assert.equal(data.record.photo_url, save.meal_key === "meal-1" ? save.photo_url : null);
    }

    const logs = await db.collection(`client_meal_logs/client/days/${date}/plans`).get();
    assert.equal(logs.size, 1);
    const log = logs.docs[0]!;
    assert.equal(log.id, `${plan.id}:1`);
    const stored = log.get("records") as Record<string, Record<string, unknown>>;
    assert.deepEqual(Object.keys(stored).sort(), ["meal-0", "meal-1", "meal-2", "meal-3"]);
    for (const [index, save] of saves.entries()) {
      const record = stored[save.meal_key]!;
      assert.equal(record.client_id, "client");
      assert.equal(record.plan_id, plan.id);
      assert.equal(record.plan_version, 1);
      assert.equal(record.meal_id, save.meal_key);
      assert.equal(record.meal_name, names[index]);
      assert.equal(record.tracking_state, "logged");
      assert.equal(record.adherence_status, save.adherence_status);
      assert.equal(record.local_date, date);
      assert.equal(record.timezone, "Asia/Kathmandu");
      assert.equal(record.note, save.meal_key === "meal-1" ? "Ate half"
        : save.meal_key === "meal-3" ? "Out for dinner" : null);
      assert.equal(record.photo_url, save.meal_key === "meal-1" ? save.photo_url : null);
      assert(record.logged_at instanceof Timestamp);
      assert(record.updated_at instanceof Timestamp);
    }
    assert(log.get("updated_at") instanceof Timestamp);

    const beforeDuplicate = (await log.ref.get()).data();
    const duplicate = await write({
      meal_key: "meal-0", status: "skipped", adherence_status: "skipped",
      tracking_state: "logged", meal_name: "Breakfast", note: "duplicate",
    }).expect(200);
    assert.equal(duplicate.body.data.status, "logged");
    assert.equal(duplicate.body.data.already_recorded, true);
    assert.equal(duplicate.body.data.record.adherence_status, "followed");
    assert.equal(duplicate.body.data.record.note, null);
    assert.deepEqual((await log.ref.get()).data(), beforeDuplicate);

    const originalLoggedAt = stored["meal-1"]!.logged_at as Timestamp;
    const edited = await write({
      meal_key: "meal-1", status: "logged", adherence_status: "replaced",
      tracking_state: "logged", edit: true, meal_name: "Snack", note: "  Updated note  ",
    }).expect(200);
    assert.equal(edited.body.data.status, "logged");
    assert.equal(edited.body.data.already_recorded, false);
    assert.equal(edited.body.data.record.adherence_status, "replaced");
    assert.equal(edited.body.data.record.note, "Updated note");
    assert.equal(edited.body.data.record.photo_url, "https://example.com/meal.jpg");
    assert.equal(edited.body.data.record.logged_at, originalLoggedAt.toDate().toISOString());
    const editedLog = await log.ref.get();
    const editedRecords = editedLog.get("records") as Record<string, Record<string, unknown>>;
    assert.deepEqual(Object.keys(editedRecords).sort(), ["meal-0", "meal-1", "meal-2", "meal-3"]);
    assert.equal(editedRecords["meal-1"]!.adherence_status, "replaced");
    assert.equal(editedRecords["meal-1"]!.note, "Updated note");
    assert.equal(editedRecords["meal-1"]!.photo_url, "https://example.com/meal.jpg");
    const editedLoggedAt = editedRecords["meal-1"]!.logged_at;
    assert(editedLoggedAt instanceof Timestamp);
    assert(editedLoggedAt.isEqual(originalLoggedAt));
    assert(editedRecords["meal-1"]!.updated_at instanceof Timestamp);
    assert(editedLog.get("updated_at") instanceof Timestamp);
    const editHistory = editedRecords["meal-1"]!.history as Record<string, unknown>[];
    assert.equal(editHistory.length, 1);
    assert.equal(editHistory[0]!.previous_status, "partly_followed");
    assert.equal(editHistory[0]!.updated_status, "replaced");
    assert.equal(editHistory[0]!.previous_note, "Ate half");
    assert.equal(editHistory[0]!.updated_note, "Updated note");
    assert(editHistory[0]!.edited_at instanceof Timestamp);

    const after = (await request(api).get(path).set(bearer("client")).expect(200)).body.data;
    assert.deepEqual(Object.keys(after.records).sort(), ["meal-0", "meal-1", "meal-2", "meal-3"]);
    assert.equal(after.records["meal-0"].meal_name, "Breakfast");
    assert.equal(after.records["meal-0"].note, null);
    assert.equal(after.records["meal-0"].photo_url, null);
    assert.equal(after.records["meal-1"].adherence_status, "replaced");
    assert.equal(after.records["meal-1"].note, "Updated note");
    assert.equal(after.records["meal-1"].logged_at, originalLoggedAt.toDate().toISOString());
    assert.equal(typeof after.records["meal-1"].updated_at, "string");
    assert.equal(after.records["meal-2"].photo_url, null);
    assert.equal(after.records["meal-3"].adherence_status, "skipped");

    denied(await request(api).get(path).set(bearer("other")));
    denied(await write({ meal_key: "meal-0", status: "logged", adherence_status: "followed" }, "other"));
    await write({ meal_key: "meal-0", status: "logged", adherence_status: "followed",
      client_id: "other" }).expect(400);
    const directUrl = `http://${dbHost}/v1/projects/${project}` +
      `/databases/(default)/documents/${log.ref.path}`;
    for (const uid of ["client", "other"]) {
      assert.equal((await fetch(directUrl, { headers: bearer(uid) })).status, 403);
      assert.equal((await fetch(directUrl, {
        method: "PATCH", headers: { ...bearer(uid), "Content-Type": "application/json" },
        body: JSON.stringify({ fields: { statuses: { mapValue: { fields: {} } } } }),
      })).status, 403);
    }
  });

  it("uses the Nepal calendar day before and after midnight and blocks expired edits", async context => {
    const offset = nepalOffsetMinutes * 60_000;
    const dayMillis = 86_400_000;
    const today = nepalCalendarDate(Date.now());
    const yesterday = new Date(Date.parse(today) - dayMillis).toISOString().slice(0, 10);
    const todayStart = Date.parse(today) - offset;
    const planStart = todayStart - dayMillis;
    const beforeMidnight = todayStart - 60_000;
    const afterMidnight = todayStart + 60_000;
    await seedPublicationHistory("client", planStart - 60_000);
    await db.doc("customer_purchases/client/purchases/active-package").update({
      purchased_at: Timestamp.fromMillis(planStart - dayMillis),
      expires_at: Timestamp.fromMillis(planStart + 5 * dayMillis),
    });
    const plan = db.doc("diet_plans/midnight-plan");
    const days = Array.from({ length: 15 }, () => ({
      meals: [{ type: "dinner", time: "19:00", foods: [{ name: "Dal", portion: "1 bowl" }] }],
    }));
    await plan.set({ client_id: "client", status: "published", version: 1, title: "Midnight plan",
      published_at: Timestamp.fromMillis(planStart), created_at: Timestamp.fromMillis(planStart), days });
    const path = "/clients/client/daily-meals";
    const put = (fields: Record<string, unknown>) => request(api).put(path).set(bearer("client"))
      .send({ plan_id: plan.id, plan_version: 1, meal_key: "meal-0", ...fields });

    const beforeClock = context.mock.method(Date, "now", () => beforeMidnight);
    try {
      const before = (await request(api).get(path).set(bearer("client")).expect(200)).body.data;
      assert.equal(before.today, yesterday);
      assert.equal(before.scheduled_date, yesterday);
      assert.equal(before.day, 1);
      const recorded = await put({ scheduled_date: yesterday, status: "logged", adherence_status: "followed",
        tracking_state: "logged", meal_name: "Dinner", note: "Before midnight", local_date: yesterday,
        timezone: "Asia/Kathmandu" }).expect(200);
      assert.equal(recorded.body.data.record.local_date, yesterday);
      assert.equal(recorded.body.data.record.timezone, "Asia/Kathmandu");
      await put({ scheduled_date: today, status: "logged", adherence_status: "followed",
        tracking_state: "logged", meal_name: "Dinner", local_date: today })
        .expect(400);
    } finally {
      beforeClock.mock.restore();
    }

    const afterClock = context.mock.method(Date, "now", () => afterMidnight);
    try {
      const after = (await request(api).get(path).set(bearer("client")).expect(200)).body.data;
      assert.equal(after.today, today);
      assert.equal(after.scheduled_date, today);
      assert.equal(after.day, 2);
      const expiredEdit = await put({ scheduled_date: yesterday, status: "logged",
        adherence_status: "replaced", tracking_state: "logged", edit: true, meal_name: "Dinner",
        note: "Too late" });
      assert.equal(expiredEdit.status, 400);
      assert.match(expiredEdit.body.error, /edit window.*closed/i);
      const recorded = await put({ scheduled_date: today, status: "logged", adherence_status: "followed",
        tracking_state: "logged", meal_name: "Dinner", note: "After midnight", local_date: today })
        .expect(200);
      assert.equal(recorded.body.data.record.local_date, today);
      const historical = (await request(api).get(path).set(bearer("client"))
        .query({ date: yesterday }).expect(200)).body.data;
      assert.equal(historical.records["meal-0"].local_date, yesterday);
      assert.equal(historical.records["meal-0"].note, "Before midnight");
      const current = (await request(api).get(path).set(bearer("client"))
        .query({ date: today }).expect(200)).body.data;
      assert.equal(current.records["meal-0"].local_date, today);
      assert.equal(current.records["meal-0"].note, "After midnight");
    } finally {
      afterClock.mock.restore();
    }
  });

  it("keeps a historical meal on its old plan version after a new version is published", async context => {
    const offset = nepalOffsetMinutes * 60_000;
    const dayMillis = 86_400_000;
    const today = nepalCalendarDate(Date.now());
    const yesterday = new Date(Date.parse(today) - dayMillis).toISOString().slice(0, 10);
    const oldStart = Date.parse(yesterday) - offset;
    const oldRecordedAt = oldStart + 22 * 3_600_000;
    const revisionPublishedAt = Date.now();
    await seedPublicationHistory("client", oldStart - 60_000);
    await db.doc("customer_purchases/client/purchases/active-package").update({
      purchased_at: Timestamp.fromMillis(oldStart - dayMillis),
      expires_at: Timestamp.fromMillis(oldStart + 5 * dayMillis),
    });
    // Seed the old version and record the historical meal before publishing the new one,
    // so the schedule lookup can see version 1 as a published schedule.
    const plan = db.doc("diet_plans/historical-plan");
    const oldDays = Array.from({ length: 15 }, () => ({
      meals: [{ type: "breakfast", time: "08:00", foods: [{ name: "Oats", portion: "1 bowl" }] }],
    }));
    await plan.set({ client_id: "client", status: "published", version: 1, title: "Old plan",
      published_at: Timestamp.fromMillis(oldStart), created_at: Timestamp.fromMillis(oldStart), days: oldDays });
    await plan.collection("versions").doc("1").set({ client_id: "client", plan_id: plan.id,
      status: "published", version: 1, title: "Old plan",
      published_at: Timestamp.fromMillis(oldStart), created_at: Timestamp.fromMillis(oldStart), days: oldDays });
    const path = "/clients/client/daily-meals";
    const recordedClock = context.mock.method(Date, "now", () => oldRecordedAt);
    try {
      const firstHistoricalResp = await request(api).put(path).set(bearer("client")).send({
        plan_id: plan.id, plan_version: 1, scheduled_date: yesterday, meal_key: "meal-0",
        status: "logged", adherence_status: "followed", tracking_state: "logged",
        meal_name: "Old breakfast", note: "Recorded on the old version",
        local_date: yesterday, timezone: "Asia/Kathmandu",
      }).expect(200);
      assert.equal(firstHistoricalResp.status, 200);
    } finally {
      recordedClock.mock.restore();
    }
    // Now publish the new version.
    const newDays = Array.from({ length: 15 }, () => ({
      meals: [{ type: "breakfast", time: "08:30", foods: [{ name: "Chiura", portion: "1 bowl" }] }],
    }));
    await plan.set({ client_id: "client", status: "published", version: 2, title: "New plan",
      published_at: Timestamp.fromMillis(revisionPublishedAt),
      created_at: Timestamp.fromMillis(oldStart), days: newDays });
    await plan.collection("versions").doc("2").set({ client_id: "client", plan_id: plan.id,
      status: "published", version: 2, title: "New plan",
      created_at: Timestamp.fromMillis(oldStart), days: newDays });
    // The historical meal must stay on version 1 after the new version is published.
    const historicalMealResp = await request(api).put(path).set(bearer("client")).send({
      plan_id: plan.id, plan_version: 1, scheduled_date: today, meal_key: "meal-0",
      status: "logged", adherence_status: "followed", tracking_state: "logged",
      meal_name: "Old breakfast", note: "Recorded on the old version",
      local_date: today, timezone: "Asia/Kathmandu",
    });
    assert.equal(historicalMealResp.status, 200);
    assert.equal((await db.doc("client_meal_logs/client/days/" + today + "/plans/" + plan.id + ":1").get()).get("records")["meal-0"]?.plan_version, 1);

    const historical = (await request(api).get(path).set(bearer("client"))
      .query({ date: yesterday }).expect(200)).body.data;
    assert.equal(historical.plan.version, 1);
    assert.equal(historical.records["meal-0"].plan_version, 1);
    assert.equal(historical.records["meal-0"].note, "Recorded on the old version");
    const current = (await request(api).get(path).set(bearer("client"))
      .query({ date: today }).expect(200)).body.data;
    assert.equal(current.plan.version, 2);
    assert.deepEqual(current.statuses, {});
    assert.equal(current.records, undefined);
    const oldDayLogs = await db.collection(`client_meal_logs/client/days/${yesterday}/plans`).get();
    assert.deepEqual(oldDayLogs.docs.map(doc => doc.id), [`${plan.id}:1`]);
    assert.equal((oldDayLogs.docs[0]!.get("records") as Record<string, Record<string, unknown>>)["meal-0"]!.plan_version, 1);
    const expired = await request(api).put(path).set(bearer("client")).send({
      plan_id: plan.id, plan_version: 1, scheduled_date: yesterday, meal_key: "meal-0",
      status: "logged", adherence_status: "replaced", tracking_state: "logged", edit: true,
      meal_name: "Old breakfast", note: "Cannot move this", local_date: yesterday,
    });
    assert.equal(expired.status, 400);
    assert.match(expired.body.error, /edit window.*closed/i);
    assert.equal((await oldDayLogs.docs[0]!.ref.get()).get("records")["meal-0"].plan_version, 1);

    const base = { plan_id: plan.id, plan_version: 2, scheduled_date: today, meal_key: "meal-0" };
    await request(api).put(path).set(bearer("client")).send({ ...base, status: "logged",
      adherence_status: "followed", tracking_state: "logged", meal_name: "New breakfast",
      note: "First note", local_date: today, timezone: "Asia/Kathmandu" }).expect(200);
    const edited = await request(api).put(path).set(bearer("client")).send({ ...base, status: "logged",
      adherence_status: "replaced", tracking_state: "logged", edit: true, meal_name: "New breakfast",
      note: "Edited note", local_date: today, timezone: "Asia/Kathmandu" }).expect(200);
    assert.equal(edited.body.data.record.plan_version, 2);
    assert.equal(edited.body.data.record.note, "Edited note");
    const currentLog = await db.doc(`client_meal_logs/client/days/${today}/plans/${plan.id}:2`).get();
    const history = (currentLog.get("records") as Record<string, Record<string, unknown>>)["meal-0"]!.history as Record<string, unknown>[];
    assert.equal(history.length, 1);
    assert.equal(history[0]!.previous_status, "followed");
    assert.equal(history[0]!.updated_status, "replaced");
    assert.equal(history[0]!.previous_note, "First note");
    assert.equal(history[0]!.updated_note, "Edited note");
    assert(history[0]!.edited_at instanceof Timestamp);
    const editedLog2 = await db.doc(`client_meal_logs/client/days/${today}/plans/${plan.id}:2`).get();
    const editedRecords = editedLog2.get("records") as Record<string, Record<string, unknown>>;
    assert.deepEqual(readMealEditHistory(editedRecords["meal-0"]?.history as Record<string, unknown>[] | undefined), []);
    const mealOneHistory = editedRecords["meal-1"]?.history as Record<string, unknown>[] | undefined;
    assert.deepEqual(readMealEditHistory(mealOneHistory), mealOneHistory ? [mealOneHistory[0]] : []);
  });

  it("rejects edits without a saved meal", async () => {
    const today = nepalCalendarDate(Date.now());
    const path = "/clients/client/daily-meals";
    await seedPublicationHistory();
    await db.doc("diet_plans/has-meal").set({ client_id: "client", status: "published", version: 1,
      created_at: Timestamp.now(), published_at: Timestamp.now(), meal_days: scheduled("rice") });
    const base = { plan_id: "has-meal", plan_version: 1, scheduled_date: today, meal_key: "meal-0" };
    await request(api).put(path).set(bearer("client")).send({ ...base, status: "logged", edit: true }).expect(400);
    assert.match((await request(api).put(path).set(bearer("client")).send({ ...base, status: "logged", edit: true })).body.error,
      /no saved meal/i);

    await db.doc("diet_plans/no-meals").set({ client_id: "client", status: "published", version: 1,
      created_at: Timestamp.now(), published_at: Timestamp.now(), meal_days: [{ meals: [] }] });
    const emptyBase = { plan_id: "no-meals", plan_version: 1, scheduled_date: today, meal_key: "meal-0" };
    await request(api).put(path).set(bearer("client")).send({ ...emptyBase, status: "logged",
      edit: true }).expect(400);
    assert.match((await request(api).put(path).set(bearer("client")).send({ ...emptyBase, status: "skipped",
      edit: true })).body.error, /meal schedule|changed/i);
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

  it("meal-adherence counts each Nepal day against the plan version in force, with counts only", async () => {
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

  it("meal-adherence: the client, assigned staff and dietitian with sharing on; never admins", async () => {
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

  it("weight-history: refused without privacy acceptance, assignment or an active account; refusals audited without weights", async () => {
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
  it("keeps progress photo reads private and checks consent again during uploads and downloads", async () => {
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

  it("retries progress photo uploads without duplicating records or hosted photos", async () => {
    const path = "/clients/client/records/progress-photos";
    const png = Buffer.from("89504e470d0a1a0a", "hex");
    const assets = new Map<string, Buffer>();
    let writes = 0;
    let storageUnavailable = true;
    const hosted = createFitnepDependencies(auth, db, {
      async write(id, bytes) {
        writes++;
        assets.set(id, bytes);
        if (storageUnavailable) throw new Error("Lost upload response.");
      },
      async read(id) {
        if (storageUnavailable) throw new Error("Photo storage offline.");
        const bytes = assets.get(id);
        if (!bytes) throw new PrivateRecordsError(404, "Photo not found.");
        return bytes;
      },
    });
    await hosted.privacyPreferencesRepository.updateSharing(
      "client", { shareProgressPhotos: true }, clientConsent);
    for (const [mode, dependencies] of [
      ["hosted", hosted],
      ["inline", createFitnepDependencies(auth, db)],
    ] as const) {
      const media = request(createNotificationApp(dependencies));
      const upload = (bytes = png) => media.post(path).set(bearer("client"))
        .set("X-FitNep-Upload-Id", `progress-retry-${mode}`).type("png").send(bytes);
      if (mode === "hosted") {
        await upload().expect(503);
        storageUnavailable = false;
      }
      const first = await upload().expect(201);
      const retry = await upload().expect(201);
      assert.deepEqual(retry.body.data.record, first.body.data.record);
      await upload(Buffer.concat([png, Buffer.from([1])])).expect(409);
    }

    assert.equal(writes, 1);
    assert.equal((await db.collection("client_records/client/progress-photos").get()).size, 2);
    assert.equal((await db.collection("private_photo_uploads").get()).size, 0);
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
  it("pages the staff meal photo review queue across authorized clients and applies its filters", async () => {
    const queue = "/staff/meal-photo-reviews";
    const setTeam = (clientId: string, staff: string[]) => request(api).put(`/admin/clients/${clientId}/assignment`)
      .set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: staff }).expect(200);
    const consent = (clientId: string, enabled: boolean) => request(api).patch("/privacy/preferences")
      .set(bearer(clientId)).send({ share_meal_photos: enabled }).expect(200);
    const get = (query: Record<string, string> = {}) => request(api).get(queue).set(bearer("staff")).query(query);
    await Promise.all([setTeam("client", ["staff"]), setTeam("other", ["staff"])]);
    await Promise.all([consent("client", true), consent("other", true)]);
    const recorded_at = Timestamp.fromMillis(Date.parse("2026-12-22T18:20:00Z"));
    const batch = db.batch();
    for (const clientId of ["client", "other"]) {
      for (let i = 0; i < 14; i++) {
        const photoId = `photo-${String(i).padStart(2, "0")}`;
        // Equal timestamps and repeated IDs deliberately straddle the global page boundary.
        batch.set(db.doc(`client_records/${clientId}/meal-photos/${photoId}`), {
          recorded_at, details: { content_type: "image/png", storage_secret: "do not return" },
        });
      }
    }
    batch.set(db.doc("client_records/other/meal-photo-reviews/photo-01"), { status: "reviewed" });
    batch.set(db.doc("client_records/client/meal-photos/earlier"), {
      recorded_at: Timestamp.fromMillis(Date.parse("2026-12-22T18:10:00Z")),
      details: { content_type: "image/png", plan_id: "first-plan", plan_version: 1,
        scheduled_date: "2026-12-22", meal_key: "slot-breakfast" },
    });
    await batch.commit();

    for (const uid of ["client", "dietitian", "ceo"]) denied(await request(api).get(queue).set(bearer(uid)));
    await request(api).get(queue).expect(401);
    await get({ status: "open" }).expect(400);
    await get({ date: "2026-02-30" }).expect(400);
    await get({ after: "broken" }).expect(400);

    const owners = (rows: { client_id: string; photo_id: string }[]) =>
      rows.map(row => `${row.client_id}/${row.photo_id}`);
    const first = (await get().expect("Cache-Control", "no-store").expect(200)).body.data;
    assert.equal(first.reviews.length, 25);
    assert.equal(first.reviews[0].photo_id, "earlier");
    assert.equal(first.reviews[0].meal.meal_key, "slot-breakfast");
    assert(first.next_cursor);
    const second = (await get({ after: first.next_cursor }).expect(200)).body.data;
    assert.equal(second.next_cursor, null);
    assert.equal(new Set([...owners(first.reviews), ...owners(second.reviews)]).size, 29);
    assert.deepEqual(owners(second.reviews), ["client/photo-12", "other/photo-12", "client/photo-13", "other/photo-13"]);
    assert(!JSON.stringify(first).includes("storage_secret"));

    const reviewed = (await get({ status: "reviewed", client_id: "other", date: "2026-12-23" }).expect(200)).body.data;
    assert.deepEqual(owners(reviewed.reviews), ["other/photo-01"]);
    const pending = (await get({ status: "pending", client_id: "other", date: "2026-12-23" }).expect(200)).body.data;
    assert.equal(pending.reviews.length, 13);
    const earlier = (await get({ date: "2026-12-22" }).expect(200)).body.data;
    assert.deepEqual(owners(earlier.reviews), ["client/earlier"]);

    await consent("other", false);
    let updated = (await get().expect(200)).body.data;
    assert.deepEqual(updated.clients.map((client: { id: string }) => client.id), ["client"]);
    assert(updated.reviews.every((review: { client_id: string }) => review.client_id === "client"));
    await setTeam("client", []);
    updated = (await get().expect(200)).body.data;
    assert.deepEqual(updated, { reviews: [], clients: [], next_cursor: null });
  });

  it("publishes staff meal photo feedback once and keeps it linked to the owner's scheduled meal", async () => {
    const photoId = "feedback-photo";
    const record = `/clients/client/records/meal-photos/${photoId}/review`;
    const feedback = "/clients/client/meal-photo-feedback";
    const assign = (staff: string[]) => request(api).put("/admin/clients/client/assignment")
      .set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: staff }).expect(200);
    const sharing = (enabled: boolean) => request(api).patch("/privacy/preferences")
      .set(bearer("client")).send({ share_meal_photos: enabled }).expect(200);
    const comment = "Nice variety at lunch.";
    const draft = { rating: "on_track", comment };
    const send = (uid: string, body: unknown = draft) => request(api).put(record).set(bearer(uid)).send(body as object);
    const meal = { plan_id: "original-plan", plan_version: 2, scheduled_date: "2026-12-22", meal_key: "slot-lunch" };
    await assign(["staff"]);
    await sharing(true);
    await db.doc(`client_records/client/meal-photos/${photoId}`).set({
      recorded_at: Timestamp.fromMillis(Date.parse("2026-12-22T18:20:00Z")),
      details: { content_type: "image/png", ...meal },
    });
    for (const uid of ["client", "other", "dietitian", "ceo"]) denied(await send(uid));
    for (const uid of ["staff", "other", "dietitian", "ceo"]) {
      denied(await request(api).get(feedback).set(bearer(uid)).query({ photo_id: photoId }));
    }
    await send("staff", { ...draft, author_name: "Someone else" }).expect(400);
    const before = (await request(api).get(record).set(bearer("staff")).expect(200)).body.data.review;
    assert.equal(before.status, "pending");
    const [first, retry] = await Promise.all([send("staff").expect(200), send("staff").expect(200)]);
    const result = first.body.data.review;
    assert.deepEqual(retry.body.data.review, result);
    assert.equal(result.status, "reviewed");
    assert.deepEqual(result.meal, meal);
    assert.equal(result.feedback.comment, comment);
    assert.equal(result.feedback.rating, "on_track");
    assert(result.feedback.author_name);
    assert(result.feedback.reviewed_at);
    assert(!Object.hasOwn(result.feedback, "author_id"));
    await send("staff", { ...draft, comment: "Different feedback." }).expect(409);

    const only = (await request(api).get(feedback).set(bearer("client")).query({ photo_id: photoId })
      .expect("Cache-Control", "no-store").expect(200)).body.data.reviews;
    assert.deepEqual(only, [result]);
    const onDay = (await request(api).get(feedback).set(bearer("client")).query({ date: meal.scheduled_date })
      .expect(200)).body.data.reviews;
    assert.deepEqual(onDay, [result]);
    const anotherDay = (await request(api).get(feedback).set(bearer("client")).query({ date: "2026-12-23" })
      .expect(200)).body.data.reviews;
    assert.deepEqual(anotherDay, []);

    const notifications = (await request(api).get("/notifications").set(bearer("client")).expect(200))
      .body.data.notifications;
    const notices = notifications.filter((notice: { type: string }) => notice.type === "meal_photo_feedback");
    assert.equal(notices.length, 1);
    assert.equal(notices[0].reference_id, photoId);
    assert(!JSON.stringify(notices).includes(comment));
    const audits = await db.collection("audit_events").where("action", "==", "meal_photo.reviewed").get();
    assert.equal(audits.size, 1);
    assert(!JSON.stringify(audits.docs[0]!.data()).includes(comment));
    await sharing(false);
    denied(await send("staff"));
    denied(await request(api).get(record).set(bearer("staff")));
    await sharing(true);
    await assign([]);
    denied(await send("staff"));
    const retained = (await request(api).get(feedback).set(bearer("client")).query({ photo_id: photoId })
      .expect(200)).body.data.reviews;
    assert.deepEqual(retained, [result]);
  });

  it("pages meal photos without gaps and refuses everyone else on every photo URL form", async () => {
    await extraStaff("never-assigned");
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff", "ceo"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_meal_photos: true }).expect(200);
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const ids = Array.from({ length: 53 }, (_, index) => `photo-${String(index).padStart(3, "0")}`);
    const batch = db.batch();
    for (const id of ids) {
      batch.set(db.doc(`client_records/client/meal-photos/${id}`),
        { details: { content_type: "image/png" }, recorded_at: Timestamp.now(), photo: png });
    }
    await batch.commit();

    const path = "/clients/client/records/meal-photos";
    const first = (await request(api).get(path).set(bearer("staff")).expect(200)).body.data;
    const second = (await request(api).get(path).query({ after: first.next_cursor }).set(bearer("staff")).expect(200)).body.data;
    assert.deepEqual([...first.records, ...second.records].map((record: { id: string }) => record.id), ids);
    assert.equal(second.next_cursor, null);

    const urls = [path, `${path}?after=${first.next_cursor}`, `${path}/photo-000`, `${path}/photo-000/photo`,
      "/CLIENTS/client/RECORDS/meal-photos/photo-000/PHOTO/"];
    const refusedAll = async (uid: string) => {
      for (const url of urls) {
        const response = await request(api).get(url).set(bearer(uid));
        denied(response);
        // The refusal says nothing about the photos, the client's choices or the server.
        assert.deepEqual(Object.keys(response.body).sort(), ["code", "error"]);
        assert.equal(response.body.error, "You do not have permission to access this feature.");
        await request(api).head(url).set(bearer(uid)).expect(403);
      }
    };
    for (const url of urls) await request(api).get(url).expect(401);
    for (const uid of ["never-assigned", "other", "dietitian", "ceo"]) await refusedAll(uid);
    // Consent withdrawn between two pages: the next page is already refused.
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_meal_photos: false }).expect(200);
    await refusedAll("staff");
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_meal_photos: true }).expect(200);
    await request(api).get(urls[1]!).set(bearer("staff")).expect(200);
    await db.doc("users/staff").update({ account_status: "inactive" });
    await refusedAll("staff");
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
      await expectRecipients({ staff: 3, dietitian: 3, client: 1 });
      // Delivering the same events again adds nothing.
      await expectRecipients({ staff: 3, dietitian: 3, client: 1 });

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
    await update(dietitian, { ...reviewDraft, meal_days: mealDays, revision: returned.revision,
      revision_reason: "Update lunch options" }).expect(200);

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
  it("keeps an untouched early plan's acknowledgement and audits a new written reason", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await db.doc("client_intakes/client").set({ client_id: "client", status: "submitted", allergies: ["Peanuts"],
      restrictions: { dietary_restrictions: "None" } });
    await db.doc("food_catalog/peanut-bar").set({ name: "Peanut bar", allergens: ["Peanuts"], restriction_conflicts: [] });
    const path = "/clients/client/diet-plans";
    // The payload of the app's earliest editor (_DietPlanEditor).
    const draft = { title: "Early plan", description: "Lunch plan.", draft: true, food_ids: [],
      meal_days: scheduled("peanut-bar") };
    const written = (reason: string) =>
      ({ food_acknowledgements: [{ food_id: "peanut-bar", allergens: ["Peanuts"], reason }] });
    const created = (await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, ...written("First reason") }).expect(201)).body.data.plan;
    const audited = async () => (await db.collection("audit_events")
      .where("action", "==", "plan.allergy_acknowledged").get()).docs
      .map(doc => ({ plan: doc.get("target_id"), food: doc.get("food_id"), actor: doc.get("actor_id"),
        revision: doc.get("revision"), reason: doc.get("acknowledgement_reason") }))
      .sort((a, b) => a.revision - b.revision);
    const save = async (revision: number, extra = {}) => (await request(api).patch(`${path}/${created.id}`)
      .set(bearer("dietitian")).send({ ...draft, revision, ...extra }).expect(200)).body.data.plan;

    const untouched = await save(created.revision);
    assert.deepEqual(untouched.foods, created.foods);
    assert.deepEqual(untouched.foods[0].acknowledgement, { dietitian_id: "dietitian", allergens: ["Peanuts"] });
    const first = { plan: created.id, food: "peanut-bar", actor: "dietitian", revision: created.revision,
      reason: "First reason" };
    assert.deepEqual(await audited(), [first]);

    // Removed and added back in the app: the new reason is sent and audited once.
    const renewed = await save(untouched.revision, written("New reason"));
    assert.deepEqual(renewed.foods, created.foods);
    assert.deepEqual(await audited(), [first, { ...first, revision: renewed.revision, reason: "New reason" }]);
    await request(api).patch(`${path}/${created.id}`).set(bearer("dietitian"))
      .send({ action: "submit", revision: renewed.revision }).expect(200);
  });
  it("drops an early plan's acknowledgement once its conflict ends", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    const intake = db.doc("client_intakes/client");
    await intake.set({ client_id: "client", status: "submitted", allergies: ["Peanuts"],
      restrictions: { dietary_restrictions: "None" } });
    await db.doc("food_catalog/peanut-bar").set({ name: "Peanut bar", allergens: ["Peanuts"], restriction_conflicts: [] });
    const path = "/clients/client/diet-plans";
    const draft = { title: "Early plan", description: "Lunch plan.", draft: true, food_ids: [],
      meal_days: scheduled("peanut-bar") };
    const written = { food_acknowledgements: [{ food_id: "peanut-bar", allergens: ["Peanuts"], reason: "Doctor agreed" }] };
    const created = (await request(api).post(path).set(bearer("dietitian"))
      .send({ ...draft, ...written }).expect(201)).body.data.plan;
    const save = (revision: number, extra = {}) => request(api).patch(`${path}/${created.id}`)
      .set(bearer("dietitian")).send({ ...draft, revision, ...extra });
    await intake.update({ allergies: [] });
    const ended = (await save(created.revision).expect(200)).body.data.plan;
    assert.deepEqual(ended.foods, [{ id: "peanut-bar", name: "Peanut bar" }]);
    await intake.update({ allergies: ["Peanuts"] });
    assert.match((await save(ended.revision).expect(400)).body.error, /Allergy conflict detected: Peanut bar contains Peanuts/);
    await save(ended.revision, written).expect(200);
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

  it("lets the client and currently assigned staff into ordinary Support Chat", async () => {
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

  it("sends Support Chat messages from the client and assigned staff with server-side sender details", async () => {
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

  it("tells only the escalation's dietitian about an unread direct reply, apart from the staff read marks", async () => {
    await openEscalationChat();
    const receipt = (uid: string, id: string) => request(api).post("/support-chat/client/receipts").set(bearer(uid))
      .send({ read_ids: [id], outgoing_ids: [] }).expect(200);
    const unread = async () => (await openRequests())[0].has_unread_reply;
    const marker = async () => (await db.doc("conversations/client").get()).get("dietitian_unread_reply");
    const shared = await say("client", "I skip breakfast.");
    await escalate({ message_ids: [shared] }).expect(200);
    // The shared message is what staff chose, not a reply to the dietitian.
    assert.equal(await unread(), undefined);
    const question = await say("dietitian", "What do you usually eat?");
    await say("client", "A message for support staff.");
    await say("staff", "Staff answer.");
    assert.equal(await unread(), undefined);

    const first = await say("client", "Only tea.", question);
    assert.equal(await unread(), true);
    // Nobody else is told, and staff reading the reply does not clear it.
    for (const uid of ["client", "staff"]) assert.equal("has_unread_reply" in await escalationOf(uid), false, uid);
    await receipt("staff", first);
    assert.equal(await unread(), true);
    // Seeing an earlier reply does not clear the latest one.
    const latest = await say("client", "And rice at ten.", question);
    await receipt("dietitian", first);
    assert.equal(await unread(), true);
    await receipt("dietitian", latest);
    assert.equal(await unread(), undefined);
    assert.equal(await marker(), undefined);

    // A new escalation starts clean, and ending one removes the marker with the access.
    await say("client", "One more thing.", question);
    await resolveEscalation().expect(200);
    assert.equal(await marker(), undefined);
    await escalate().expect(200);
    assert.equal(await unread(), undefined);
    const again = await say("dietitian", "Any change?");
    await say("client", "Yes.", again);
    assert.equal(await unread(), true);
    await withdrawChat();
    assert.equal(await marker(), undefined);
    await assertDietitianShutOut(latest);
    // A marker left behind never reopens access or counts for a later escalation.
    await db.doc("conversations/client").update({ dietitian_unread_reply: { escalation_id: "old", message_id: latest } });
    await shareChat().expect(200);
    assert.deepEqual(await openRequests(), []);
    await db.doc("conversations/client").update({ escalation_id: "older", escalation_status: "in_progress" });
    assert.equal(await unread(), undefined);
  });

  it("keeps escalated Support Chat replies in the same thread with private dietitian access", async () => {
    await openEscalationChat();
    const chat = "/support-chat/client";
    const ref = db.doc("conversations/client");
    const history = (uid: string) => request(api).get(chat + "/messages").set(bearer(uid))
      .query({ include_attachments: "true" });
    const start = (uid: string) => request(api).post(chat + "/escalation/escalate").set(bearer(uid))
      .send({ reason: "Client reported difficulty with the plan." });
    const draft = (uid: string, text: string, target: string, key = newChatRequestId()) =>
      request(api).post(chat + "/messages").set(bearer(uid))
        .send({ text, request_id: key, reply_to_message_id: target });
    const ids = (response: { body: { data: { messages: { id: string }[] } } }) =>
      response.body.data.messages.map(message => message.id);
    const privateText = (await sendChat("client", "Routine message").expect(201)).body.data.message.id;
    denied(await history("dietitian"));
    denied(await start("client"));
    await start("staff").expect(200);
    await start("staff").expect(409);
    const inbox = await request(api).get("/support-chat-escalations").set(bearer("dietitian")).expect(200);
    assert.equal(inbox.body.data.escalations[0].client_id, "client");
    assert.equal(inbox.body.data.escalations[0].status, "escalated");
    const initial = await history("dietitian").expect(200);
    assert.deepEqual(ids(initial), []);
    assert.equal((await ref.get()).get("escalation_status"), "in_progress");
    denied(await history("other"));
    denied(await request(api).get(chat + "/attachments/" + privateText).set(bearer("dietitian")));
    await request(api).get(chat + "/messages").set(bearer("dietitian")).query({ before: privateText }).expect(400);
    await draft("dietitian", "Unshared quote", privateText).expect(400);
    const key = newChatRequestId();
    const edited = "Thanks for raising this. Let’s review your breakfast options.";
    const reply = (await sendChat("dietitian", edited, key).expect(201)).body.data.message;
    assert.equal(reply.sender_role, "dietitian");
    assert.equal(reply.text, edited);
    assert.equal((await sendChat("dietitian", edited, key).expect(200)).body.data.message.id, reply.id);
    assert.deepEqual(ids(await history("staff").expect(200)), [privateText, reply.id]);
    assert.deepEqual(ids(await history("client").expect(200)), [privateText, reply.id]);
    const replyStatus = (uid: string, read_ids: string[], outgoing_ids: string[]) => request(api)
      .post(chat + "/receipts").set(bearer(uid)).send({ read_ids, outgoing_ids }).expect(200);
    await replyStatus("staff", [reply.id], []);
    assert.deepEqual((await replyStatus("dietitian", [], [reply.id])).body.data.seen_ids, []);
    await replyStatus("client", [reply.id], []);
    assert.deepEqual((await replyStatus("dietitian", [], [reply.id])).body.data.seen_ids, [reply.id]);
    const followup = (await draft("client", "This is a direct reply.", reply.id).expect(201)).body.data.message.id;
    await sendChat("client", "Another routine message").expect(201);
    assert.deepEqual(ids(await history("dietitian").expect(200)), [reply.id, followup]);
    const publicStatus = await request(api).get(chat + "/escalation").set(bearer("client")).expect(200);
    assert.equal(publicStatus.body.data.escalation.reason, "Client reported difficulty with the plan.");
    assert.equal(publicStatus.body.data.escalation.shared_message_count, 0);
    const audit = await request(api).get(chat + "/escalation/audit").set(bearer("dietitian")).expect(200);
    assert.deepEqual(audit.body.data.records.map((record: { escalation_status: string }) => record.escalation_status),
      ["in_progress", "escalated"]);
    await request(api).post(chat + "/escalation/resolve").set(bearer("dietitian"))
      .send({ summary: "Reviewed the options." }).expect(200);
    assert.equal((await ref.get()).get("escalation_status"), "resolved");
    await assertDietitianShutOut(reply.id);
    const alerts = await db.collection("notifications").where("type", "==", "support_chat_escalation").get();
    assert.deepEqual(alerts.docs.map(doc => doc.get("recipient_id")).sort(), ["client", "client", "client", "dietitian"]);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: false }).expect(200);
    await assertDietitianShutOut(reply.id);
    // Withdrawing after the resolution leaves the finished escalation as it was, and the history intact.
    assert.equal((await ref.get()).get("escalation_status"), "resolved");
    assert.equal(ids(await history("client").expect(200)).length, 4);
  });

  it("shares only the client messages staff select, direct replies and the dietitian's own messages", async () => {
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

  it("asks for consent again under the current wording before a dietitian reads anything", async () => {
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

  it("closes an open escalation when consent is withdrawn and never restores it", async () => {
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

  it("marks a concern as opened once, for its dietitian only, and tells the client without its content", async () => {
    await openEscalationChat();
    const text = await say("client", "Breakfast makes me unwell");
    for (const uid of ["dietitian", "staff", "client", "ceo", "other"]) denied(await markOpened(uid));
    await escalate({ message_ids: [text] }).expect(200);
    for (const uid of ["staff", "client", "ceo", "other"]) denied(await markOpened(uid));
    const status = async () => (await db.doc("conversations/client").get()).get("escalation_status");
    assert.equal(await status(), "escalated");

    // Two pages opened at once, a second request and the history itself: one change, one record, one notice.
    const opened = await Promise.all([markOpened("dietitian"), readThread("dietitian")]);
    assert.deepEqual(opened.map(response => response.status), [200, 200]);
    assert.deepEqual((await markOpened("dietitian").expect(200)).body, { data: { updated: true } });
    assert.deepEqual(await chatIds("dietitian"), [text]);
    assert.equal(await status(), "in_progress");
    const records = (await db.collection("conversations/client/escalation_audit").get()).docs.map(doc => doc.data());
    assert.deepEqual(records.map(record => record.escalation_status).sort(), ["escalated", "in_progress"]);
    const notices = (await db.collection("notifications").where("type", "==", "support_chat_escalation").get()).docs
      .map(doc => doc.data()).filter(notice => notice.title === "Support escalation under review");
    assert.deepEqual(notices.map(notice => [notice.recipient_id, notice.reference_id]), [["client", "client"]]);
    assert(!JSON.stringify([notices, records.filter(record => record.escalation_status === "in_progress")])
      .includes("reakfast"));

    // Resolved, withdrawn or reassigned: it can never be opened again.
    await resolveEscalation().expect(200);
    denied(await markOpened("dietitian"));
    assert.equal(await status(), "resolved");
    await escalate({ message_ids: [text] }).expect(200);
    await withdrawChat();
    denied(await markOpened("dietitian"));
    await shareChat().expect(200);
    denied(await markOpened("dietitian"));
    assert.equal(await status(), "closed");
    await escalate({ message_ids: [text] }).expect(200);
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: null, staff_ids: ["staff"] }).expect(200);
    denied(await markOpened("dietitian"));
    assert.equal(await status(), "closed");
  });

  it("closes the escalation and saves the withdrawal together or not at all", async () => {
    await openEscalationChat();
    await say("client", "Hello");
    await escalate().expect(200);
    const failing = new FirestorePrivacyPreferencesRepository(db, {
      appendInTransaction() { throw new Error("Audit storage unavailable."); },
    });
    await assert.rejects(failing.updateSharing("client", { shareSupportChat: false },
      { actor: { uid: "client", role: "client" }, correlationId: "withdraw-atomic" }), /Audit storage unavailable/);
    assert.equal((await db.doc("privacy_preferences/client").get()).get("share_support_chat"), true);
    assert.equal((await db.doc("conversations/client").get()).get("escalation_status"), "escalated");
  });

  it("notifies the client of every escalation, and a failed notice opens no access", async () => {
    await openEscalationChat();
    const text = await say("client", "Breakfast makes me unwell");
    const notices = async (uid: string) => (await db.collection("notifications").where("recipient_id", "==", uid)
      .where("type", "==", "support_chat_escalation").get()).docs.map(doc => doc.data());
    const create = FirestoreNotificationRepository.prototype.createManyInTransaction;
    FirestoreNotificationRepository.prototype.createManyInTransaction = async () => {
      throw new Error("Notification storage unavailable.");
    };
    try {
      assert.equal((await escalate({ message_ids: [text] })).status, 500);
    } finally {
      FirestoreNotificationRepository.prototype.createManyInTransaction = create;
    }
    await assertDietitianShutOut(text);
    assert.equal(await escalationOf("client"), null);
    assert.equal((await db.doc(`conversations/client/messages/${text}`).get()).get("escalation_id"), undefined);
    assert.deepEqual([(await notices("client")).length, (await notices("dietitian")).length], [0, 0]);

    for (const count of [1, 2]) {
      await escalate({ message_ids: [text] }).expect(200);
      const shared = (await notices("client")).filter(notice => notice.title === "Concern shared with your dietitian");
      assert.equal(shared.length, count);
      assert.equal((await notices("dietitian")).length, count);
      await resolveEscalation().expect(200);
    }
    for (const notice of [...await notices("client"), ...await notices("dietitian")]) {
      assert.equal(notice.reference_id, "client");
      assert(!JSON.stringify(notice).includes("reakfast"));
    }
  });

  it("ends access when an escalation is resolved; a new one shares only its own messages", async () => {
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

  it("ends a reassigned dietitian's escalation for good, and admins never read the chat", async () => {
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

  it("returns Support Chat receipts only for the sender after the other side reads the message", async () => {
    await openChat();
    const receipts = (viewer: string, read_ids: string[], outgoing_ids: string[]) =>
      request(api).post("/support-chat/client/receipts").set(bearer(viewer)).send({ read_ids, outgoing_ids });
    const first = (await sendChat("client", "First").expect(201)).body.data.message.id;
    const second = (await sendChat("client", "Second").expect(201)).body.data.message.id;
    const reply = (await sendChat("staff", "Reply").expect(201)).body.data.message.id;
    assert.deepEqual((await receipts("client", [first], [first]).expect(200)).body.data, { read_ids: [], seen_ids: [] });
    denied(await receipts("other", [first], [reply]));
    assert.deepEqual((await receipts("staff", [first, reply], [first, reply]).expect(200)).body.data,
      { read_ids: [first], seen_ids: [] });
    const firstCheck = await receipts("client", [reply], [first, second]).expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(firstCheck.body.data, { read_ids: [reply], seen_ids: [first] });
    assert.deepEqual((await receipts("staff", [], [first, reply]).expect(200)).body.data,
      { read_ids: [], seen_ids: [reply] });
    assert.deepEqual((await receipts("staff", [first], []).expect(200)).body.data, { read_ids: [first], seen_ids: [] });
    await receipts("client", Array<string>(31).fill(first), []).expect(400);
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_support_chat: false }).expect(200);
    denied(await receipts("staff", [second], []));
    assert.deepEqual((await receipts("client", [], [first]).expect(200)).body.data, { read_ids: [], seen_ids: [] });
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

  it("refuses every request to delete a Support Chat message for everyone, for every role", async () => {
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

  it("enforces the edit time, and hides deleted messages only for the requested viewer", async () => {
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

  it("keeps archive, mute, and clear private to the authorized viewer", async () => {
    await openChat();
    const first = await say("client", "Before clearing");
    const prefs = (viewer: string, body: object) => request(api).patch("/support-chat/client/preferences")
      .set(bearer(viewer)).send(body);
    const inbox = () => request(api).post("/support-chat/unread").set(bearer("staff"))
      .send({ client_ids: ["client"], include_summaries: true }).expect(200);
    denied(await prefs("other", { clear: true }));
    await prefs("staff", { blocked: true }).expect(400);
    await prefs("staff", { archived: true }).expect(200);
    assert.equal((await inbox()).body.data.summaries[0].preferences.archived, true);
    assert.deepEqual((await inbox()).body.data.unread_client_ids, []);
    await prefs("staff", { archived: false }).expect(200);
    await prefs("staff", { muted: true }).expect(200);
    assert.equal((await inbox()).body.data.summaries[0].unread_count, 0);
    await prefs("staff", { muted: false }).expect(200);
    assert.equal((await inbox()).body.data.summaries[0].unread_count, 1);

    await prefs("staff", { clear: true }).expect(200);
    assert.deepEqual(await chatIds("staff"), []);
    assert.deepEqual(await chatIds("client"), [first]);
    assert.equal((await inbox()).body.data.summaries[0].latest, null);
    const later = await say("client", "After clearing");
    assert.deepEqual(await chatIds("staff"), [later]);
    assert.deepEqual(await chatIds("client"), [first, later]);
    assert.equal((await inbox()).body.data.summaries[0].latest.preview, "After clearing");
    assert.equal((await inbox()).body.data.summaries[0].unread_count, 1);
  });

  it("keeps Support Chat messages hidden that were deleted before deletion was removed", async () => {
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

  it("keeps messages hidden that the later delete action removed for everyone", async () => {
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

  it("checks for new Support Chat messages and reports staff unread status without loading history", async () => {
    await openChat();
    const unread = (viewer: string) =>
      request(api).post("/support-chat/unread").set(bearer(viewer)).send({ client_ids: ["client", "other"] });
    const sync = (uid: string, after: string | null, read_ids: string[] = []) =>
      request(api).post("/support-chat/client/receipts").set(bearer(uid))
        .send({ read_ids, outgoing_ids: [], after_message_id: after }).expect(200);

    assert.deepEqual((await unread("staff").expect(200)).body.data.unread_client_ids, []);
    const first = (await sendChat("client", "First from the client").expect(201)).body.data.message.id;
    const raw = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/conversations/client`;
    for (const uid of ["client", "staff"]) {
      assert.equal((await fetch(raw, { headers: bearer(uid) })).status, 403);
    }
    assert.equal((await sync("staff", null)).body.data.has_new_messages, true);
    assert.deepEqual((await unread("staff").expect(200)).body.data.unread_client_ids, ["client"]);
    denied(await unread("client"));
    const checked = await sync("staff", first, [first]);
    assert.deepEqual(checked.body.data, { seen_ids: [], read_ids: [first], has_new_messages: false });
    assert.deepEqual((await unread("staff").expect(200)).body.data.unread_client_ids, []);
    await sendChat("staff", "Reply from staff").expect(201);
    assert.equal((await sync("client", first)).body.data.has_new_messages, true);
    assert.equal((await readAudits()).length, 0);
    await sendChat("client", "Unread before consent is withdrawn").expect(201);
    assert.deepEqual((await unread("staff").expect(200)).body.data.unread_client_ids, ["client"]);

    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: false }).expect(200);
    assert.deepEqual((await unread("staff").expect(200)).body.data.unread_client_ids, []);
  });

  it("shows authorized staff inbox previews and counts only visible unread client messages", async () => {
    await openChat();
    await extraStaff("other-staff");
    const inbox = (viewer = "staff") => request(api).post("/support-chat/unread").set(bearer(viewer))
      .send({ client_ids: ["client", "other"], include_summaries: true });
    const read = (id: string) => request(api).post("/support-chat/client/receipts").set(bearer("staff"))
      .send({ read_ids: [id], outgoing_ids: [] }).expect(200);

    const first = (await sendChat("client", "First").expect(201)).body.data.message;
    const second = (await sendChat("client", "Unread").expect(201)).body.data.message;
    const reply = (await sendChat("staff", "Private reply\nwith a line break").expect(201)).body.data.message;
    const latestReply = { preview: "Private reply with a line break", sender_role: "staff", created_at: reply.created_at };
    const initial = await inbox().expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(initial.body.data, {
      unread_client_ids: ["client"],
      summaries: [{ client_id: "client", unread_count: 2, latest: latestReply }],
    });
    assert.deepEqual((await inbox("other-staff").expect(200)).body.data, { unread_client_ids: [], summaries: [] });
    denied(await inbox("client"));
    const audit = (await chatAudits()).find(event => event.get("action") === "chat.inbox_viewed");
    assert.equal(audit?.get("actor_id"), "staff");
    assert.deepEqual(audit?.get("record_ids"), [reply.id]);
    assert(!JSON.stringify(audit?.data()).includes("Private reply"));

    // Reading the newest incoming message must not clear an older unread one.
    await read(second.id);
    assert.equal((await inbox().expect(200)).body.data.summaries[0].unread_count, 1);
    await read(first.id);
    assert.equal((await inbox().expect(200)).body.data.summaries[0].unread_count, 0);

    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    const photo = (await scheduledPhoto("chat-inbox-photo-0001", meal).expect(201)).body.data.record;
    const photoId = supportChatPhotoMessageId("client", photo.id);
    const visible = (await inbox().expect(200)).body.data.summaries[0];
    assert.equal(visible.latest.preview, "Meal photo");
    assert.equal(visible.unread_count, 1);

    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_meal_photos: false }).expect(200);
    const hidden = (await inbox().expect(200)).body.data.summaries[0];
    assert.deepEqual(hidden.latest, latestReply);
    assert.equal(hidden.unread_count, 0);

    await shareMealPhotos();
    assert.deepEqual((await read(photoId)).body.data.read_ids, [photoId]);
    const readPhoto = (await inbox().expect(200)).body.data.summaries[0];
    assert.equal(readPhoto.latest.preview, "Meal photo");
    assert.equal(readPhoto.unread_count, 0);

    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_support_chat: false }).expect(200);
    assert.deepEqual((await inbox().expect(200)).body.data, { unread_client_ids: [], summaries: [] });
  });

  it("refuses Support Chat messages from anyone but the client and current, assigned, active staff", async () => {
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

  it("lets the client send only with Support Chat consent, independent of meal-photo consent", async () => {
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

  it("refuses messages while Support Chat is locked and creates nothing", async () => {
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

  it("refuses invalid messages and request IDs without writing anything", async () => {
    await openChat();
    for (const [text, requestId] of [["", undefined], ["   \n\t ", undefined], ["a".repeat(2001), undefined],
      ["Hi\u0000", undefined], ["Pay \u202eabc", undefined], ["Hi \ud83d", undefined], [42, undefined],
      [undefined, undefined], ["Hello", "short"], ["Hello", "bad id with spaces"], ["Hello", 1234567890123456]]) {
      const response = await sendChat("client", text, requestId ?? newChatRequestId()).expect(400);
      assert.equal(response.body.code, "invalid-argument");
    }
    await request(api).post("/support-chat/client/messages").set(bearer("client"))
      .send({ text: "Hello", request_id: newChatRequestId(), type: "photo" }).expect(400);
    await request(api).post("/support-chat/client/messages").set(bearer("client")).send([]).expect(400);
    await assertNoChatWrites(false);
    assert.equal((await chatAudits()).length, 0);
    // 2,000 emoji are accepted.
    await sendChat("client", "😀".repeat(2000)).expect(201);
  });

  it("returns the stored message for an identical retry and refuses different text under the same request ID", async () => {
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

  it("creates one message for concurrent identical requests and gapless sequences for concurrent sends", async () => {
    await openChat();
    await sendChat("client", "First").expect(201);   // the conversation exists from here on
    const requestId = newChatRequestId();
    const identical = await Promise.all(Array.from({ length: 6 }, () => sendChat("client", "Same message", requestId)));
    for (const response of identical) {
      assert([200, 201, 503].includes(response.status), String(response.status));
      if (response.status === 503) assert.equal(response.body.code, "support-chat-busy");
    }
    assert(identical.filter(response => response.status === 201).length <= 1);
    const replay = (await sendChat("client", "Same message", requestId)).body.data.message;
    assert.equal(replay.id, supportChatMessageId("client", "client", requestId));
    for (const response of identical.filter(response => response.status < 300)) {
      assert.deepEqual(response.body.data.message, replay);
    }
    assert.equal((await storedMessages()).filter(doc => doc.id === replay.id).length, 1);
    assert.equal((await sentAudits()).filter(event => event.get("record_ids")[0] === replay.id).length, 1);

    // Different messages at once: each accepted one gets the next sequence number, with no gaps or repeats.
    const distinct = await Promise.all(Array.from({ length: 6 }, (_, index) =>
      sendChat(index % 2 ? "staff" : "client", `Message ${index}`)));
    for (const response of distinct) {
      assert([201, 503].includes(response.status), String(response.status));
    }
    const stored = await storedMessages();
    assert.deepEqual(stored.map(doc => doc.get("sequence")), Array.from({ length: stored.length }, (_, index) => index + 1));
    assert.equal(stored.length, 2 + distinct.filter(response => response.status === 201).length);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), stored.length);
    assert.equal((await sentAudits()).length, stored.length);
  });

  // Support Chat rate limit (B4 step 4): 30 new messages per sender in 61 seconds, by Firestore read time.
  const rateLog = (uid: string) => db.doc(`support_chat_rate_limits/${uid}`);
  const recentEntries = (count: number, millisAgo = 1_000) =>
    Array.from({ length: count }, (_, index) => Timestamp.fromMillis(Date.now() - millisAgo - index * 10));

  it("refuses the 31st message in the window with 429 and writes nothing", async () => {
    await openChat();
    await sendChat("client", "First").expect(201);
    const conversationBefore = (await db.doc("conversations/client").get()).data();
    await rateLog("client").set({ sent_at: recentEntries(30) });
    const response = await sendChat("client", "One too many").expect(429);
    assert.deepEqual(response.body, { code: "rate-limited",
      error: "You are sending messages too quickly. Wait a moment and try again." });
    const retryAfter = Number(response.headers["retry-after"]);
    assert(Number.isInteger(retryAfter) && retryAfter >= 1 && retryAfter <= 61, String(retryAfter));
    assert.deepEqual((await db.doc("conversations/client").get()).data(), conversationBefore);
    assert.equal((await storedMessages()).length, 1);
    assert.equal((await sentAudits()).length, 1);
    assert.equal((await rateLog("client").get()).get("sent_at").length, 30);
    // The limit is per sender: staff can still reply.
    await sendChat("staff", "Staff reply").expect(201);
    // Once the entries are older than the window, the client can send again and the log is pruned.
    await rateLog("client").set({ sent_at: recentEntries(30, 62_000) });
    await sendChat("client", "Back again").expect(201);
    const log = (await rateLog("client").get()).data()!;
    assert.deepEqual(Object.keys(log), ["sent_at"]);
    assert.equal(log.sent_at.length, 1);
    // The stored entry is the Firestore read time: close to, never after, the message's commit time.
    const latest = (await storedMessages()).at(-1)!.get("created_at") as Timestamp;
    assert(log.sent_at[0].toMillis() <= latest.toMillis() && latest.toMillis() - log.sent_at[0].toMillis() < 5_000);
    // A malformed log fails closed.
    await rateLog("client").set({ sent_at: ["not a time"] });
    assert.equal((await sendChat("client", "Hello")).status, 503);
    assert.equal((await storedMessages()).length, 3);
  });

  it("uses no rate-limit slot for an identical retry", async () => {
    await openChat();
    await sendChat("client", "First").expect(201);
    await rateLog("client").set({ sent_at: recentEntries(28) });
    const requestId = newChatRequestId();
    const message = (await sendChat("client", "The 30th message", requestId).expect(201)).body.data.message;
    assert.equal((await rateLog("client").get()).get("sent_at").length, 29);
    for (let attempt = 0; attempt < 3; attempt++) {
      assert.deepEqual((await sendChat("client", "The 30th message", requestId).expect(200)).body.data.message, message);
    }
    assert.equal((await rateLog("client").get()).get("sent_at").length, 29);
    await sendChat("client", "Really the 30th").expect(201);
    // The window is full: new messages are refused, retries of sent ones still return them.
    await sendChat("client", "The 31st").expect(429);
    await sendChat("client", "The 30th message", requestId).expect(200);
    assert.equal((await rateLog("client").get()).get("sent_at").length, 30);
    assert.equal((await storedMessages()).length, 3);
    assert.equal((await sentAudits()).length, 3);
  });

  it("accepts at most 30 of 40 concurrent sends; contention is 503, never 429", async () => {
    await openChat();
    await sendChat("client", "First").expect(201);
    await rateLog("client").delete();
    const responses = await Promise.all(Array.from({ length: 40 }, (_, index) => sendChat("client", `Burst ${index}`)));
    const byStatus = new Map<number, number>();
    for (const response of responses) {
      byStatus.set(response.status, (byStatus.get(response.status) ?? 0) + 1);
      assert([201, 429, 503].includes(response.status), `${response.status} ${JSON.stringify(response.body)}`);
      if (response.status === 429) {
        assert.equal(response.body.code, "rate-limited");
        assert(Number(response.headers["retry-after"]) >= 1);
      }
      if (response.status === 503) {
        assert.equal(response.body.code, "support-chat-busy");
        assert.equal(response.headers["retry-after"], "1");
      }
    }
    const accepted = byStatus.get(201) ?? 0;
    assert(accepted >= 1 && accepted <= 30, JSON.stringify([...byStatus]));
    const stored = await storedMessages();
    assert.equal(stored.length, 1 + accepted);
    assert.deepEqual(stored.map(doc => doc.get("sequence")), Array.from({ length: stored.length }, (_, index) => index + 1));
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), stored.length);
    assert.equal((await sentAudits()).length, stored.length);
    assert.equal((await rateLog("client").get()).get("sent_at").length, accepted);
    // Refused sends saved nothing, so sending the same request again is safe; the log decides the outcome.
    const more = await sendChat("client", "After the burst");
    assert.equal(more.status, accepted === 30 ? 429 : 201);
    console.log(`B4 step 4 burst: ${JSON.stringify(Object.fromEntries(byStatus))}`);

    // With 25 slots already used, a second burst of 40 can add at most 5, whatever the contention.
    await rateLog("client").set({ sent_at: recentEntries(25) });
    const before = (await storedMessages()).length;
    const second = await Promise.all(Array.from({ length: 40 }, (_, index) => sendChat("client", `Second burst ${index}`)));
    for (const response of second) assert([201, 429, 503].includes(response.status), String(response.status));
    const secondAccepted = second.filter(response => response.status === 201).length;
    assert(secondAccepted <= 5, String(secondAccepted));
    assert.equal((await storedMessages()).length, before + secondAccepted);
    assert.equal((await rateLog("client").get()).get("sent_at").length, 25 + secondAccepted);
    // Fill the window, then every send in a burst is refused with 429.
    await rateLog("client").set({ sent_at: recentEntries(30) });
    const full = await Promise.all(Array.from({ length: 10 }, (_, index) => sendChat("client", `Full ${index}`)));
    for (const response of full) assert([429, 503].includes(response.status), String(response.status));
    assert(full.some(response => response.status === 429));
    assert.equal((await storedMessages()).length, before + secondAccepted);
    console.log(`B4 step 4 second burst accepted ${secondAccepted}; full window: ${full.map(r => r.status).join(",")}`);
  });

  // Support Chat state and history (B4 step 5).
  const chatState = (uid: string, clientId = "client") =>
    request(api).get(`/support-chat/${clientId}`).set(bearer(uid));
  const chatHistory = (uid: string, query: Record<string, string> = {}, clientId = "client") =>
    request(api).get(`/support-chat/${clientId}/messages`).query(query).set(bearer(uid));
  const readAudits = async () => (await chatAudits()).filter(event => event.get("action") === "chat.read");
  /** Everything a read must leave unchanged: messages, the conversation and the rate logs. */
  const chatSnapshot = async () => JSON.stringify({
    messages: (await storedMessages()).map(doc => [doc.id, doc.data()]),
    conversation: (await db.doc("conversations/client").get()).data() ?? null,
    rateLogs: (await db.collection("support_chat_rate_limits").get()).docs.map(doc => [doc.id, doc.data()]),
  });
  /** The stored sequences of API messages (the API itself no longer returns them). */
  const sequencesOf = (messages: { id: string }[]) => Promise.all(messages.map(async message =>
    (await db.doc(`conversations/client/messages/${message.id}`).get()).get("sequence") as number));
  /** The ID (and so the cursor) of the stored message with this sequence. */
  const idAt = async (sequence: number) =>
    (await db.collection("conversations/client/messages").where("sequence", "==", sequence).get()).docs[0]!.id;
  async function readAllPages(uid: string, limit: string) {
    const pages: number[][] = [];
    let before: string | null | undefined;
    do {
      const query: Record<string, string> = { limit };
      if (before) query.before = before;
      const page = (await chatHistory(uid, query).expect(200)).body.data;
      if (page.next_before !== null) assert.match(page.next_before, /^[a-f0-9]{64}$/);
      pages.push(await sequencesOf(page.messages));
      before = page.next_before;
    } while (before);
    return pages;
  }

  it("returns the locked state and refuses history before unlock, writing nothing", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: true }).expect(200);
    for (const uid of ["client", "staff"]) {
      assert.deepEqual((await chatState(uid).expect(200)).body, { data: { support_chat: { status: "locked" } } });
      const history = await chatHistory(uid).expect(409);
      assert.equal(history.body.code, "support-chat-locked");
    }
    assert.equal((await db.doc("conversations/client").get()).exists, false);
    assert.equal((await db.collection("conversations/client/messages").get()).size, 0);
    assert.equal((await chatAudits()).length, 0);
  });

  it("lets the client and assigned staff read the chat state and history with content-free read audits", async () => {
    await openChat();
    // The first read unlocks a client whose plan was published before publication recorded it (B3).
    const firstState = (await chatState("client").expect(200)).body.data.support_chat;
    assert.equal(firstState.status, "unlocked");
    assert.equal(firstState.can_send, true);
    assert.deepEqual(Object.keys(firstState.conversation).sort(), ["client_id", "created_at", "last_client_message_at",
      "last_message_at", "last_staff_message_at", "message_count", "unlocked_at"]);
    assert.equal(firstState.conversation.message_count, 0);
    assert.deepEqual((await chatAudits()).map(event => event.get("action")).sort(), ["chat.conversation_created", "chat.read"]);
    // Empty history.
    assert.deepEqual((await chatHistory("staff").expect(200)).body, { data: { messages: [], next_before: null } });

    await sendChat("client", "Hello, I had lunch: rice and dal.").expect(201);
    await sendChat("staff", "Thanks, call 9801234567 if needed.").expect(201);
    const before = await chatSnapshot();
    const auditsBefore = new Set((await readAudits()).map(event => event.id));
    for (const uid of ["client", "staff"]) {
      const state = (await chatState(uid).expect(200)).body.data.support_chat;
      assert.equal(state.conversation.message_count, 2);
      assert.notEqual(state.conversation.last_client_message_at, null);
      assert.notEqual(state.conversation.last_staff_message_at, null);
      const page = (await chatHistory(uid).expect(200)).body.data;
      assert.equal(page.next_before, null);
      assert.deepEqual(page.messages.map((message: { text: string }) => message.text),
        ["Hello, I had lunch: rice and dal.", "Thanks, call 9801234567 if needed."]);
      for (const message of page.messages) {
        assert.deepEqual(Object.keys(message).sort(),
          ["created_at", "id", "sender_id", "sender_name", "sender_role", "text", "type"]);
      }
      assert(!JSON.stringify(page).includes("request_fingerprint"));
      assert(!JSON.stringify(page).includes("sent_at"));
    }
    // Reads change no message, conversation or rate log; each read wrote one chat.read event.
    assert.equal(await chatSnapshot(), before);
    const reads = (await readAudits()).filter(event => !auditsBefore.has(event.id));
    assert.equal(reads.length, 4);
    const messageIds = (await storedMessages()).map(doc => doc.id).sort();
    for (const event of reads) {
      const keys = Object.keys(event.data()).sort();
      assert.equal(event.get("target_type"), "support_chat");
      assert.equal(event.get("target_id"), "client");
      assert.equal(event.get("client_id"), "client");
      if (keys.includes("record_ids")) assert.deepEqual([...event.get("record_ids")].sort(), messageIds);
      assert.deepEqual(keys.filter(key => key !== "record_ids"), ["action", "actor_id", "actor_name", "actor_role",
        "client_id", "correlation_id", "id", "occurred_at", "outcome", "target_id", "target_type"]);
    }
    assert.equal(reads.filter(event => event.get("record_ids")).length, 2);
    const audits = JSON.stringify((await db.collection("audit_events").get()).docs.map(doc => doc.data()));
    for (const secret of ["rice", "dal", "9801234567", ...(await storedMessages()).map(doc => doc.get("request_fingerprint"))]) {
      assert(!audits.includes(secret), secret);
    }
  });

  it("refuses chat reads to everyone but the client and current, assigned, active staff", async () => {
    await openChat(["staff", "ceo"]);
    await sendChat("client", "Private message").expect(201);
    await extraStaff("other-staff");
    const reads = (await readAudits()).length;
    await request(api).get("/support-chat/client").expect(401);
    await request(api).get("/support-chat/client/messages").expect(401);
    const refusedAll = async (uid: string, clientId = "client") => {
      for (const response of [await chatState(uid, clientId), await chatHistory(uid, {}, clientId)]) {
        denied(response);
        assert(!JSON.stringify(response.body).includes("Private message"));
      }
    };
    // The dietitian and an admin on the care team, another client and unassigned staff.
    for (const uid of ["dietitian", "ceo", "other", "other-staff"]) await refusedAll(uid);
    await refusedAll("client", "other");
    // Removed staff lose access at once; the newly assigned staff member can read.
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["other-staff"] }).expect(200);
    await refusedAll("staff");
    await chatHistory("other-staff").expect(200);
    // Inactive accounts are refused.
    await db.doc("users/other-staff").update({ account_status: "inactive" });
    await refusedAll("other-staff");
    await db.doc("users/client").update({ account_status: "inactive" });
    await refusedAll("client");
    assert.equal((await readAudits()).length, reads + 1);
  });

  it("keeps the client's history readable without Support Chat consent and refuses staff, apart from meal-photo consent", async () => {
    await openChat();
    await sendChat("client", "Before withdrawal").expect(201);
    await sendChat("staff", "Staff reply").expect(201);
    const patch = (body: Record<string, unknown>) =>
      request(api).patch("/privacy/preferences").set(bearer("client")).send(body).expect(200);
    // Consent withdrawn; meal-photo and nutrition-record sharing on.
    await patch({ share_support_chat: false, share_meal_photos: true, share_nutrition_records: true });
    const state = (await chatState("client").expect(200)).body.data.support_chat;
    assert.equal(state.status, "unlocked");
    assert.equal(state.can_send, false);
    assert.equal((await chatHistory("client").expect(200)).body.data.messages.length, 2);
    denied(await sendChat("client", "Again"), "support-chat-sharing-required");
    denied(await chatState("staff"));
    denied(await chatHistory("staff"));
    // Consent back on: staff read again; meal photos off does not matter.
    await patch({ share_support_chat: true, share_meal_photos: false });
    assert.equal((await chatHistory("staff").expect(200)).body.data.messages.length, 2);
    assert.equal((await chatState("client").expect(200)).body.data.support_chat.can_send, true);
  });

  it("pages history oldest first without repeats or gaps, also while messages arrive", async () => {
    await openChat();
    for (let index = 1; index <= 12; index++) await sendChat(index % 3 ? "client" : "staff", `Message ${index}`).expect(201);
    const sequences = (from: number, to: number) => Array.from({ length: to - from + 1 }, (_, index) => from + index);
    assert.deepEqual(await readAllPages("client", "5"), [sequences(8, 12), sequences(3, 7), sequences(1, 2)]);
    assert.deepEqual(await readAllPages("staff", "4"), [sequences(9, 12), sequences(5, 8), sequences(1, 4)]);
    assert.deepEqual(await readAllPages("client", "50"), [sequences(1, 12)]);
    assert.deepEqual(await readAllPages("client", "12"), [sequences(1, 12)]);   // exactly one full page
    // Default page size is 50.
    assert.equal((await chatHistory("client").expect(200)).body.data.messages.length, 12);

    // New messages between pages do not shift older pages.
    const first = (await chatHistory("client", { limit: "5" }).expect(200)).body.data;
    assert.deepEqual(await sequencesOf(first.messages), sequences(8, 12));
    await sendChat("staff", "Arrived while paging").expect(201);
    await sendChat("client", "Also new").expect(201);
    const second = (await chatHistory("client", { limit: "5", before: String(first.next_before) }).expect(200)).body.data;
    assert.deepEqual(await sequencesOf(second.messages), sequences(3, 7));
    const third = (await chatHistory("client", { limit: "5", before: String(second.next_before) }).expect(200)).body.data;
    assert.deepEqual(await sequencesOf(third.messages), sequences(1, 2));
    assert.equal(third.next_before, null);
    // The newest page now starts with the new messages.
    const newest = (await chatHistory("client", { limit: "2" }).expect(200)).body.data;
    assert.deepEqual(newest.messages.map((message: { text: string }) => message.text), ["Arrived while paging", "Also new"]);
    // The cursor is the oldest message's ID, never its sequence.
    assert.equal(newest.next_before, await idAt(13));
    assert.equal(newest.next_before, newest.messages[0].id);
  });

  it("quotes only visible messages in Support Chat replies and safely replays the same reply", async () => {
    await openChat();
    const original = (await sendChat("staff", "Please bring your notes.").expect(201)).body.data.message;
    const key = newChatRequestId();
    const reply = (target: string, uid = "client") => request(api).post("/support-chat/client/messages")
      .set(bearer(uid)).send({ text: "Got it.", request_id: key, reply_to_message_id: target });
    const first = (await reply(original.id).expect(201)).body.data.message;
    assert.deepEqual(first.reply_to, {
      message_id: original.id, sender_id: "staff", sender_name: "FitNep staff", excerpt: "Please bring your notes.",
    });
    assert.equal(first.reply_to_message_id, undefined);
    assert.deepEqual((await reply(original.id).expect(200)).body.data.message, first);
    await reply("a".repeat(64)).expect(409);
    await reply("a".repeat(64), "staff").expect(400);
    assert.equal((await storedMessages()).length, 2);
    const page = (await chatHistory("staff", { limit: "1" }).expect(200)).body.data;
    assert.deepEqual(page.messages, [first]);
    const stored = (await storedMessages())[1]!;
    assert.equal(stored.get("reply_to_message_id"), original.id);
    assert.equal(stored.get("reply_to"), undefined);

    await shareMealPhotos();
    await plainPhoto().expect(201);
    const photo = (await storedMessages()).at(-1)!;
    const photoReply = (uid: string) => request(api).post("/support-chat/client/messages").set(bearer(uid))
      .send({ text: "Thanks.", request_id: newChatRequestId(), reply_to_message_id: photo.id });
    const quotedPhoto = (await photoReply("staff").expect(201)).body.data.message;
    assert.equal(quotedPhoto.reply_to.excerpt, "Meal photo");
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_meal_photos: false }).expect(200);
    await photoReply("staff").expect(400);
    const hidden = (await chatHistory("staff", { limit: "1" }).expect(200)).body.data.messages[0];
    assert.equal(hidden.id, quotedPhoto.id);
    assert.equal(hidden.reply_to, undefined);
  });

  it("pages attachment metadata only for opted-in Support Chat participants", async () => {
    await openChat();
    const older = (await sendChat("client", "Before the file").expect(201)).body.data.message;
    const conversation = db.doc("conversations/client");
    const attachmentId = "a".repeat(64);
    const attachment = { file_name: "Care notes.pdf", content_type: "application/pdf", size_bytes: 510 };
    const createdAt = Timestamp.now();
    const batch = db.batch();
    batch.create(conversation.collection("messages").doc(attachmentId), {
      kind: "support_chat_message", client_id: "client", type: "attachment", sequence: 2,
      sender_id: "staff", sender_role: "staff", sender_name: "FitNep staff", created_at: createdAt,
      attachment: { ...attachment, storage_key: "private-key" },
    });
    batch.update(conversation, { message_count: 2, last_message_at: createdAt, last_staff_message_at: createdAt });
    await batch.commit();
    const newer = (await sendChat("staff", "After the file").expect(201)).body.data.message;

    const legacyPage = (await chatHistory("client").expect(200)).body.data;
    assert.deepEqual(legacyPage, { messages: [older, newer], next_before: null });
    const response = await chatHistory("staff", { include_attachments: "true", limit: "2" })
      .expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(response.body.data, {
      messages: [{
        id: attachmentId, type: "attachment", sender_id: "staff", sender_role: "staff",
        sender_name: "FitNep staff", created_at: createdAt.toDate().toISOString(), attachment,
      }, newer],
      next_before: attachmentId,
    });
    const previousPage = (await chatHistory("staff", { include_attachments: "true", before: attachmentId })
      .expect(200)).body.data;
    assert.deepEqual(previousPage, { messages: [older], next_before: null });
    denied(await chatHistory("other", { include_attachments: "true" }));
  });

  it("refuses invalid cursors and page sizes without reading or auditing", async () => {
    await openChat();
    await sendChat("client", "Hello").expect(201);
    const reads = (await readAudits()).length;
    const invalid: Record<string, string>[] = [{ before: "0" }, { before: "-1" }, { before: "1.5" }, { before: "abc" },
      { before: "" }, { before: "1" }, { before: "A".repeat(64) }, { before: "a".repeat(63) },
      { limit: "0" }, { limit: "51" }, { limit: "ten" }, { after: "1" }, { cursor: "x" }];
    for (const query of invalid) {
      const response = await chatHistory("client", query).expect(400);
      assert.equal(response.body.code, "invalid-argument", JSON.stringify(query));
    }
    const repeated = await request(api).get("/support-chat/client/messages?before=2&before=3").set(bearer("client"))
      .expect(400);
    assert.equal(repeated.body.code, "invalid-argument");
    await request(api).get("/support-chat/bad.id/messages").set(bearer("client")).expect(400);
    assert.equal((await readAudits()).length, reads);
  });

  it("never returns malformed stored message records", async () => {
    await openChat();
    await sendChat("client", "Valid one").expect(201);
    await sendChat("staff", "Valid two").expect(201);
    const messages = db.collection("conversations/client/messages");
    const valid = (await storedMessages())[0]!.data();
    // Damaged documents with whole-number sequences are left out; their fields never appear.
    await messages.doc("wrong-kind").set({ ...valid, sequence: 3, kind: "other", text: "Leaked wrong kind" });
    await messages.doc("wrong-role").set({ ...valid, sequence: 4, sender_role: "admin", text: "Leaked role" });
    await messages.doc("wrong-client").set({ ...valid, sequence: 5, client_id: "other", text: "Leaked client" });
    await messages.doc("no-time").set({ ...valid, sequence: 6, created_at: "yesterday", text: "Leaked time" });
    await messages.doc("text-sequence").set({ ...valid, sequence: "7", text: "Leaked string sequence" });
    await messages.doc("no-sequence").set({ ...valid, sequence: null, text: "Leaked null sequence" });
    const page = (await chatHistory("client").expect(200)).body;
    assert.deepEqual(page.data.messages.map((message: { text: string }) => message.text), ["Valid one", "Valid two"]);
    assert(!JSON.stringify(page).includes("Leaked"));
    // Paging over them still reaches every valid message.
    // Damaged documents are skipped while filling a page (B5 step 3), so no page comes back empty.
    assert.deepEqual(await readAllPages("client", "2"), [[1, 2]]);
    // A sequence that is not a whole number fails the read rather than risk an unstable cursor.
    await messages.doc("fraction").set({ ...valid, sequence: 2.5, text: "Leaked fraction" });
    const failed = await chatHistory("client");
    assert.equal(failed.status, 503);
    assert(!JSON.stringify(failed.body).includes("Leaked"));
  });

  const chatPng = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
  function chatAttachmentApi(write: SupportChatAttachmentStorage["write"],
    read: SupportChatAttachmentStorage["read"] = async () => { throw new Error("Unexpected download."); }) {
    return request(createNotificationApp({ ...createFitnepDependencies(auth, db), chatAttachmentStorage: { read, write } }));
  }

  const sendAttachment = (target: ReturnType<typeof chatAttachmentApi>, uid: string, key: string,
    name = "Care notes.png", bytes = chatPng) =>
    target.post("/support-chat/client/attachments").set(bearer(uid)).set("X-FitNep-Upload-Id", key)
      .set("X-FitNep-File-Name", encodeURIComponent(name)).type("image/png").send(bytes);

  it("blocks the download of an attachment deleted earlier and prevents an upload retry from restoring it", async () => {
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

  it("refuses to delete an attachment or a meal photo for everyone, and hides an attachment for one viewer only", async () => {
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

  it("hides a meal photo only from the person who chose Delete for me, for the client and for staff", async () => {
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

  it("shows meal photos again that Delete for me had hidden from everyone, except to those who hid them", async () => {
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

  it("sends a Support Chat attachment exactly once and leaves older clients' history compatible", async () => {
    await openChat();
    const writes: string[] = [];
    const media = chatAttachmentApi(async (id, fileName, contentType, bytes) => {
      writes.push(id);
      assert.equal(contentType, "image/png");
      return { file_name: fileName, content_type: "image/png", size_bytes: bytes.length };
    });
    const key = newChatRequestId();
    const text = (await sendChat("staff", "Care notes", key).expect(201)).body.data.message;
    const first = (await sendAttachment(media, "staff", key, "आहार.png").expect("Cache-Control", "no-store").expect(201))
      .body.data.message;
    const replay = (await sendAttachment(media, "staff", key, "आहार.png").expect(200)).body.data.message;
    assert.deepEqual(first, {
      id: first.id, type: "attachment", sender_id: "staff", sender_role: "staff", sender_name: "FitNep staff",
      created_at: first.created_at, attachment: { file_name: "आहार.png", content_type: "image/png", size_bytes: chatPng.length },
    });
    assert.deepEqual(replay, first);
    for (const [name, bytes] of [["Changed.png", chatPng], ["आहार.png", Buffer.from("different")]] as const) {
      assert.deepEqual((await sendAttachment(media, "staff", key, name, bytes).expect(409)).body, {
        code: "request-conflict", error: "This upload ID is already in use for a different attachment.",
      });
    }
    assert.equal(writes.length, 1);
    const stored = await storedMessages();
    assert.deepEqual(stored.map(doc => doc.id), [text.id, first.id]);
    assert.equal(stored[1]!.get("attachment_asset_id"), writes[0]);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), 2);
    assert.equal((await db.doc("support_chat_rate_limits/staff").get()).get("sent_at").length, 2);
    const audits = await sentAudits();
    assert.deepEqual(audits.map(doc => doc.get("record_ids")[0]).sort(), [text.id, first.id].sort());
    assert(!JSON.stringify(audits.map(doc => doc.data())).includes("आहार.png"));
    assert.deepEqual((await chatHistory("client").expect(200)).body.data.messages, [text]);
    assert.deepEqual((await chatHistory("client", { include_attachments: "true" }).expect(200)).body.data.messages,
      [text, first]);
  });

  it("sends, downloads and reopens private Support Chat voice messages and UTF-8 files", async () => {
    await openChat();
    const text = (await sendChat("client", "Previous message").expect(201)).body.data.message;
    const store = new Map<string, Buffer>();
    const media = chatAttachmentApi(async (id, name, type, input) => {
      const { details, bytes } = await prepareSupportChatAttachment(name, type, input);
      store.set(id, bytes);
      return details;
    }, async id => store.get(id)!);
    // A canonical 100 ms mono PCM recording at 16 kHz.
    const header = Buffer.from("52494646a40c000057415645666d74201000000001000100803e0000007d00000200100064617461800c0000", "hex");
    const voice = Buffer.concat([header, Buffer.alloc(3200)]);
    const sentIds: string[] = [];
    for (const [name, type, bytes] of [
      ["Voice message.wav", "audio/wav", voice],
      ["Care.txt", "text/plain", Buffer.from("नमस्ते 👋")],
    ] as const) {
      const sent = await media.post("/support-chat/client/attachments").set(bearer("staff"))
        .set("X-FitNep-Upload-Id", newChatRequestId()).set("X-FitNep-File-Name", encodeURIComponent(name))
        .type(type).send(type === "text/plain" ? bytes.toString("utf8") : bytes).expect(201);
      const message = sent.body.data.message;
      sentIds.push(message.id);
      assert.deepEqual(message.attachment, { file_name: name, content_type: type, size_bytes: bytes.length });
      const download = await media.get(`/support-chat/client/attachments/${message.id}`).set(bearer("client"))
        .expect("Cache-Control", "no-store").expect(200);
      assert(download.headers["content-type"]?.startsWith(type));
      assert.deepEqual(type === "text/plain" ? Buffer.from(download.text) : download.body, bytes);
    }
    // A fresh reader still sees the whole conversation after upload and download.
    const reopened = await chatHistory("client", { include_attachments: "true" }).expect(200);
    assert.deepEqual(reopened.body.data.messages.map((message: { id: string }) => message.id),
      [text.id, ...sentIds]);
  });

  it("recovers a Support Chat attachment after lost storage confirmation without duplicating the file", async () => {
    await openChat();
    const assets = new Set<string>();
    const writes: string[] = [];
    const media = chatAttachmentApi(async (id, fileName, _contentType, bytes) => {
      writes.push(id);
      if (!assets.has(id)) {
        assets.add(id);
        throw new SupportChatAttachmentError(503, "Attachment storage is temporarily unavailable.");
      }
      return { file_name: fileName, content_type: "image/png", size_bytes: bytes.length };
    });
    const key = newChatRequestId();
    await sendAttachment(media, "client", key).expect(503);
    await assertNoChatWrites(false);
    await sendAttachment(media, "client", key, "Changed.png").expect(409);
    await sendAttachment(media, "client", key).expect(201);
    await sendAttachment(media, "client", key).expect(200);
    assert.equal(writes.length, 2);
    assert.equal(assets.size, 1);
    assert.equal((await storedMessages()).length, 1);
    assert.equal((await sentAudits()).length, 1);
    assert.equal((await db.doc("support_chat_rate_limits/client").get()).get("sent_at").length, 1);
    assert((await db.collection("conversations/client/attachment_uploads").get()).empty);
  });

  it("guards a concurrent Support Chat attachment send and checks sharing again before publishing", async () => {
    await openChat();
    let markStarted!: () => void;
    let finishUpload!: () => void;
    const started = new Promise<void>(resolve => { markStarted = resolve; });
    const uploading = new Promise<void>(resolve => { finishUpload = resolve; });
    let writes = 0;
    const media = chatAttachmentApi(async (_id, fileName, _contentType, bytes) => {
      writes++;
      markStarted();
      await uploading;
      return { file_name: fileName, content_type: "image/png", size_bytes: bytes.length };
    });
    const key = newChatRequestId();
    const first = sendAttachment(media, "client", key).then(result => result);
    await Promise.race([started, first.then(result => assert.fail(`Upload did not start: ${result.status}.`))]);
    try {
      const duplicate = await sendAttachment(media, "client", key).expect("Retry-After", "1").expect(503);
      assert.equal(duplicate.body.code, "support-chat-busy");
      await request(api).patch("/privacy/preferences").set(bearer("client"))
        .send({ share_support_chat: false }).expect(200);
    } finally {
      finishUpload();
      await first;
    }
    assert.equal((await first).body.code, "support-chat-sharing-required");
    assert.equal(writes, 1);
    await assertNoChatWrites(false);
    await sendAttachment(media, "client", key).expect(403);
    assert.equal(writes, 1);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: true }).expect(200);
    await sendAttachment(media, "client", key).expect(201);
    await sendAttachment(media, "client", key).expect(200);
    assert.equal((await storedMessages()).length, 1);
  });

  it("rejects unauthorized, locked and oversized Support Chat attachment requests before storage", async () => {
    let writes = 0;
    const media = chatAttachmentApi(async () => {
      writes++;
      throw new Error("Storage must not be called.");
    });
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: true }).expect(200);
    const key = newChatRequestId();
    assert.equal((await sendAttachment(media, "client", key).expect(409)).body.code, "support-chat-locked");
    await openChat([]);
    for (const uid of ["other", "dietitian", "staff", "ceo"]) {
      denied(await sendAttachment(media, uid, key));
    }
    await sendAttachment(media, "client", key, "Large.png", Buffer.alloc(maxSupportChatAttachmentBytes + 1))
      .expect(413);
    assert.equal(writes, 0);
    await assertNoChatWrites(false);
  });

  it("downloads a Support Chat attachment with private headers only for the client and assigned staff", async () => {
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

  it("stops a Support Chat attachment download when staff assignment changes during storage I/O", async () => {
    await openChat();
    const media = chatAttachmentApi(async (_id, fileName, _contentType, bytes) => {
      return { file_name: fileName, content_type: "image/png", size_bytes: bytes.length };
    }, async () => {
      await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
        .send({ dietitian_id: "dietitian", staff_ids: [] }).expect(200);
      return chatPng;
    });
    const message = (await sendAttachment(media, "client", newChatRequestId()).expect(201)).body.data.message;
    const response = await media.get(`/support-chat/client/attachments/${message.id}`).set(bearer("staff"));
    denied(response);
    assert.equal(response.headers["content-disposition"], undefined);
    assert.equal((await readAudits()).length, 0);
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
  /** Every meal-photo record has exactly one photo message, and every photo message a record. */
  async function assertOneMessagePerPhoto() {
    const records = (await photoRecords()).map(doc => doc.id).sort();
    const messages = await photoMessages();
    assert.deepEqual(messages.map(doc => doc.get("photo_record_id")).sort(), records);
    for (const doc of messages) assert.equal(doc.id, supportChatPhotoMessageId("client", doc.get("photo_record_id")));
  }
  function cloudinaryFake() {
    const assets = new Map<string, Buffer>();
    const control: { failure?: "after" } = {};
    const storage = {
      async write(id: string, photo: Buffer) {
        if (assets.has(id)) throw new Error("Upload unavailable.");
        assets.set(id, photo);
        if (control.failure === "after") throw new Error("Lost storage response.");
      },
      async read(id: string) {
        if (control.failure === "after") throw new PrivateRecordsError(503, "Read unavailable.");
        const photo = assets.get(id);
        if (!photo) throw new PrivateRecordsError(404, "Photo not found.");
        return photo;
      },
    };
    const deps = createFitnepDependencies(auth, db, storage);
    return { deps, control, assets, media: () => request(createNotificationApp(deps)) };
  }

  it("adds one meal-photo message per new photo with the next sequence and counters, using the unlock fallback", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    assert.equal((await db.doc("conversations/client").get()).exists, false);
    // The first photo unlocks the conversation through the B3 fallback, in the same commit.
    const first = (await scheduledPhoto("chat-photo-upload-0001", meal).expect(201)).body.data.record;
    assert.deepEqual(Object.keys(first).sort(), ["details", "id", "recorded_at"]);   // upload response unchanged
    let conversation = (await db.doc("conversations/client").get()).data()!;
    assert.equal(conversation.kind, "support_chat");
    assert.equal(conversation.unlocked_plan_id, "meal-photo-plan");
    assert.equal(conversation.message_count, 1);
    assert.deepEqual((await chatAudits()).map(event => event.get("action")).sort(),
      ["chat.conversation_created", "chat.message_sent"]);
    const [message] = await photoMessages();
    assert.equal(message!.id, supportChatPhotoMessageId("client", first.id));
    const stored = message!.data();
    assert.deepEqual(Object.keys(stored).sort(), ["client_id", "content_type", "created_at", "kind", "meal",
      "photo_record_id", "photo_recorded_at", "sender_id", "sender_name", "sender_role", "sequence", "type"]);
    assert.deepEqual([stored.kind, stored.type, stored.sequence, stored.sender_id, stored.sender_role, stored.sender_name,
      stored.photo_record_id, stored.content_type],
      ["support_chat_message", "meal_photo", 1, "client", "client", "Client", first.id, "image/png"]);
    assert.deepEqual(stored.meal, meal);
    assert.equal(stored.photo_recorded_at.toDate().toISOString(), first.recorded_at);
    assert(conversation.last_message_at.isEqual(stored.created_at));
    assert(conversation.last_client_message_at.isEqual(stored.created_at));
    assert.equal(conversation.last_staff_message_at, null);

    // Retries of the same upload return the same record and add nothing.
    for (let attempt = 0; attempt < 3; attempt++) {
      assert.deepEqual((await scheduledPhoto("chat-photo-upload-0001", meal).expect(201)).body.data.record, first);
    }
    await scheduledPhoto("chat-photo-upload-0001", meal, otherPng(1)).expect(409);
    assert.equal((await photoMessages()).length, 1);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), 1);
    // A text, then a second photo of the same meal and an unscheduled photo: each gets the next sequence.
    await sendChat("staff", "Looks balanced").expect(201);
    const second = (await scheduledPhoto("chat-photo-upload-0002", meal, otherPng(2)).expect(201)).body.data.record;
    const plain = (await plainPhoto(otherPng(3)).expect(201)).body.data.record;
    const all = await storedMessages();
    assert.deepEqual(all.map(doc => [doc.get("sequence"), doc.get("type")]),
      [[1, "meal_photo"], [2, "text"], [3, "meal_photo"], [4, "meal_photo"]]);
    assert.equal(all[2]!.get("photo_record_id"), second.id);
    assert.deepEqual(all[2]!.get("meal"), meal);
    assert.equal(all[3]!.get("photo_record_id"), plain.id);
    assert.equal(all[3]!.get("meal"), null);
    conversation = (await db.doc("conversations/client").get()).data()!;
    assert.equal(conversation.message_count, 4);
    assert(conversation.last_client_message_at.isEqual(all[3]!.get("created_at")));
    assert(conversation.last_staff_message_at.isEqual(all[1]!.get("created_at")));
    await assertOneMessagePerPhoto();
    // Photo messages never use the text rate log.
    assert.equal((await rateLog("client").get()).exists, false);
    assert.equal((await chatAudits()).filter(event => event.get("action") === "chat.conversation_created").length, 1);
  });

  it("saves photos while Support Chat is locked without creating a conversation or message, and never adds them later", async () => {
    await shareMealPhotos();
    const locked = (await plainPhoto().expect(201)).body.data.record;
    assert.equal((await db.doc("conversations/client").get()).exists, false);
    assert.equal((await db.collection("conversations/client/messages").get()).size, 0);
    assert.equal((await chatAudits()).length, 0);
    // Unlocking later does not backfill it; only photos after the unlock become messages.
    const meal = await seedMealPhotoPlan();
    const after = (await scheduledPhoto("chat-photo-after-unlock", meal).expect(201)).body.data.record;
    const messages = await photoMessages();
    assert.deepEqual(messages.map(doc => doc.get("photo_record_id")), [after.id]);
    assert(!messages.some(doc => doc.get("photo_record_id") === locked.id));
    assert.equal(messages[0]!.get("sequence"), 1);
  });

  it("adds the message without Support Chat consent and keeps the upload rules unchanged", async () => {
    const meal = await seedMealPhotoPlan();
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    // Support Chat consent alone never allows an upload; nothing is written.
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_support_chat: true }).expect(200);
    denied(await scheduledPhoto("chat-photo-no-consent", meal), "meal-photo-sharing-required");
    assert.equal((await db.doc("conversations/client").get()).exists, false);
    // Share meal photos on, Support Chat consent off: the photo and its message are saved.
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_support_chat: false, share_meal_photos: true }).expect(200);
    await scheduledPhoto("chat-photo-chat-consent-off", meal).expect(201);
    await assertOneMessagePerPhoto();
    assert.equal((await photoMessages()).length, 1);
    // Staff, the dietitian and admins still cannot upload; invalid photos write nothing.
    for (const uid of ["staff", "dietitian", "ceo"]) {
      const response = await request(api).post("/clients/client/records/meal-photos/scheduled").set(bearer(uid))
        .set("X-FitNep-Upload-Id", "chat-photo-wrong-role-" + uid).set("X-FitNep-Scheduled-Meal", JSON.stringify(meal))
        .type("png").send(chatPng);
      assert.equal(response.status, 403, uid);
    }
    await scheduledPhoto("chat-photo-bad-meal-00001", { ...meal, meal_key: "meal-9" }).expect(400);
    await scheduledPhoto("bad id", meal).expect(400);
    await request(api).post("/clients/client/records/meal-photos").set(bearer("client")).type("png")
      .send(Buffer.from("not an image")).expect(400);
    assert.equal((await photoMessages()).length, 1);
    await assertOneMessagePerPhoto();
  });

  it("keeps photo messages outside the text rate limit", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    await sendChat("client", "First").expect(201);
    await rateLog("client").set({ sent_at: recentEntries(30) });
    const before = (await rateLog("client").get()).data();
    await scheduledPhoto("chat-photo-rate-limit-01", meal).expect(201);
    await plainPhoto(otherPng(4)).expect(201);
    assert.deepEqual((await rateLog("client").get()).data(), before);
    assert.equal((await photoMessages()).length, 2);
    await sendChat("client", "Text is still limited").expect(429);
  });

  it("adds one message when a Cloudinary upload finishes, after recovery and on repeated finishes", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    await sendChat("client", "Before the photos").expect(201);
    const { deps, control, media } = cloudinaryFake();
    const pending = db.collection("private_photo_uploads");

    // Normal finish.
    const finished = (await scheduledPhoto("chat-cloud-finish-0001", meal, chatPng, media()).expect(201)).body.data.record;
    assert.equal((await photoMessages()).length, 1);
    assert.equal((await photoMessages())[0]!.get("photo_record_id"), finished.id);
    // Retries and concurrent duplicates of a finished upload add nothing.
    await Promise.all([scheduledPhoto("chat-cloud-finish-0001", meal, chatPng, media()).expect(201),
      scheduledPhoto("chat-cloud-finish-0001", meal, chatPng, media()).expect(201)]);
    assert.equal((await photoMessages()).length, 1);

    // Concurrent first uploads of the same key: one record, one message.
    await Promise.all([scheduledPhoto("chat-cloud-race-00001", meal, otherPng(5), media()),
      scheduledPhoto("chat-cloud-race-00001", meal, otherPng(5), media())]);
    assert.equal((await photoMessages()).length, 2);

    // The stored upload's response is lost: recovery finishes it with one message, named without the account ID.
    control.failure = "after";
    await scheduledPhoto("chat-cloud-recover-001", meal, otherPng(6), media()).expect(503);
    const reservation = (await pending.get()).docs[0]!;
    assert.equal((await photoMessages()).length, 2);
    control.failure = undefined;
    await reservation.ref.update({ retry_at: Timestamp.fromMillis(Date.now() - 1000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await pending.get()).size, 0);
    const recovered = (await photoMessages()).find(doc => doc.get("photo_record_id") === reservation.id)!;
    assert.equal(recovered.get("sender_name"), "Client");
    const recoveryAudit = (await sentAudits()).find(event => event.get("record_ids")[0] === recovered.id)!;
    assert.equal(recoveryAudit.get("actor_id"), "client");
    assert.equal(recoveryAudit.get("actor_role"), "client");
    assert.equal(recoveryAudit.get("actor_name"), "Client");
    // Recovering again, and retrying the upload, change nothing.
    await deps.privateRecordsStore.recoverPhotoUploads();
    const replay = (await scheduledPhoto("chat-cloud-recover-001", meal, otherPng(6), media()).expect(201)).body.data.record;
    assert.equal(replay.id, reservation.id);
    const all = await storedMessages();
    assert.deepEqual(all.map(doc => doc.get("sequence")), [1, 2, 3, 4]);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), 4);
    assert.equal((await sentAudits()).length, 4);
    await assertOneMessagePerPhoto();
    // The stored photo is still served only through the existing audited route.
    const preview = await media().get(`/clients/client/records/meal-photos/${finished.id}/photo`).set(bearer("staff"));
    assert.equal(preview.status, 200);
    denied(await media().get(`/clients/client/records/meal-photos/${finished.id}/photo`).set(bearer("dietitian")));
  });

  it("answers 503 and saves nothing when transaction contention outlasts a photo upload, then saves a retry once", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    await sendChat("client", "Opening message").expect(201);
    const { deps } = cloudinaryFake();
    let failure: object | undefined;
    // Each transaction runs completely, then fails as Firestore does when its own retries run out.
    const contended = new Proxy(db, {
      get(target, key) {
        if (key === "runTransaction") {
          return (update: (transaction: FirebaseFirestore.Transaction) => Promise<unknown>) =>
            target.runTransaction(async transaction => {
              const result = await update(transaction);
              if (failure) throw failure;
              return result;
            }, { maxAttempts: 1 });
        }
        const value = Reflect.get(target, key, target);
        return typeof value === "function" ? value.bind(target) : value;
      },
    });
    const contendedApi = (storage?: ConstructorParameters<typeof FirestorePrivateRecordsStore>[3]) =>
      request(createNotificationApp({
        ...deps,
        privateRecordsStore: new FirestorePrivateRecordsStore(
          contended, deps.privacyPreferencesRepository, new FirestoreAuditWriter(db), storage),
      }));
    const assets = new Map<string, Buffer>();
    const storage = {
      async write(id: string, photo: Buffer) { assets.set(id, photo); },
      async read(id: string) { return assets.get(id)!; },
    };
    const targets = [contendedApi(), contendedApi(storage)];   // stored in Firestore, and in Cloudinary
    let saved = 1;
    for (const [index, target] of targets.entries()) {
      const key = `chat-contended-000${index}`;
      const upload = () => scheduledPhoto(key, meal, otherPng(40 + index), target);
      failure = Object.assign(new Error("10 ABORTED: Transaction lock timeout."), { code: 10 });
      for (const send of [upload, () => plainPhoto(otherPng(50 + index), target)]) {
        const refused = await send().expect(503);
        assert.deepEqual(refused.body, { error: "Photo storage is temporarily unavailable." });
      }
      assert.equal(assets.size, 0);
      assert.equal((await db.collection("private_photo_uploads").get()).size, 0);
      assert.equal((await photoRecords()).length, saved - 1);
      assert.equal((await storedMessages()).length, saved);
      assert.equal((await sentAudits()).length, saved);

      // Only contention is reported this way: other failures stay server errors.
      failure = new Error("Synthetic defect.");
      const logged = console.error;
      console.error = () => {};
      try {
        await upload().expect(500);
      } finally {
        console.error = logged;
      }
      failure = undefined;
      await upload().expect(201);
      await upload().expect(201);
      saved += 1;
      assert.deepEqual((await storedMessages()).map(doc => doc.get("sequence")),
        Array.from({ length: saved }, (_, position) => position + 1));
    }
    await assertOneMessagePerPhoto();
  });

  it("keeps sequences unique and gapless when photos and texts arrive together, with content-free audits", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    await sendChat("client", "Opening message").expect(201);
    const { media } = cloudinaryFake();
    // Fixed upload and request IDs, so a refused request can be sent again as a client would.
    const sends = [
      ...Array.from({ length: 4 }, (_, index) => () => scheduledPhoto(`chat-mixed-inline-${String(index).padStart(5, "0")}`,
        meal, otherPng(10 + index))),
      ...Array.from({ length: 4 }, (_, index) => () => scheduledPhoto(`chat-mixed-cloud-${String(index).padStart(6, "0")}`,
        meal, otherPng(20 + index), media())),
      ...Array.from({ length: 6 }, (_, index) => () => sendChat(index % 2 ? "staff" : "client", `Mixed text ${index}`,
        `mixed-text-request-${index}`)),
    ];
    const responses = await Promise.all(sends.map(send => send()));
    for (const response of responses) assert([201, 503].includes(response.status), `${response.status} ${JSON.stringify(response.body)}`);
    // Accepted ones are all stored, and a refused text stored nothing.
    const accepted = responses.filter(response => response.status === 201).length;
    const burst = await storedMessages();
    assert.equal(burst.length, accepted + 1);
    // Sending every request again, one at a time, saves the refused ones and repeats none.
    for (const send of sends) assert([200, 201].includes((await send()).status));
    const stored = await storedMessages();
    assert.equal(stored.length, sends.length + 1);
    assert.equal((await photoMessages()).length, 8);
    // Messages saved in the burst keep their place; the later ones follow them.
    assert.deepEqual(stored.slice(0, burst.length).map(doc => doc.id), burst.map(doc => doc.id));
    // Sequence order is also the order in which the server saved them.
    const savedAt = stored.map(doc => doc.createTime.toMillis());
    assert.deepEqual(savedAt, [...savedAt].sort((first, second) => first - second));
    assert.deepEqual(stored.map(doc => doc.get("sequence")), Array.from({ length: stored.length }, (_, index) => index + 1));
    assert.equal(new Set(stored.map(doc => doc.id)).size, stored.length);
    assert.equal((await db.doc("conversations/client").get()).get("message_count"), stored.length);
    assert.equal((await sentAudits()).length, stored.length);
    await assertOneMessagePerPhoto();
    // Audit events hold identifiers only: no image data, text, fingerprints or upload IDs.
    const audits = JSON.stringify((await db.collection("audit_events").get()).docs.map(doc => doc.data()));
    const records = await photoRecords();
    for (const secret of [chatPng.toString("base64"), "Mixed text", "Opening message", "chat-mixed-", "image/png",
      ...records.map(doc => doc.get("request_fingerprint")).filter(Boolean)]) {
      assert(!audits.includes(secret), secret);
    }
    console.log(`B5 step 2 mixed burst: ${JSON.stringify(responses.map(response => response.status))}`);
  });

  // Meal photos in Support Chat history (B5 step 3).
  const sharing = (body: Record<string, boolean>) =>
    request(api).patch("/privacy/preferences").set(bearer("client")).send(body).expect(200);
  const historyTypes = async (uid: string) => ((await chatHistory(uid).expect(200)).body.data.messages as
    { type: string; text?: string }[]).map(message => message.type === "text" ? message.text : "photo");
  /** Adds `count` valid photo messages straight to Firestore, continuing the conversation's sequence. */
  async function seedPhotoMessages(count: number, prefix: string) {
    const conversation = db.doc("conversations/client");
    let sequence = (await conversation.get()).get("message_count") as number;
    const batch = db.batch();
    for (let index = 0; index < count; index++) {
      const recordId = `${prefix}-${index}`;
      batch.create(db.doc(`conversations/client/messages/${supportChatPhotoMessageId("client", recordId)}`),
        mealPhotoMessageRecord({ clientId: "client", sequence: ++sequence, senderName: "Client", photoRecordId: recordId,
          contentType: "image/png", meal: null, photoRecordedAt: Timestamp.now(), createdAt: Timestamp.now() }));
    }
    batch.update(conversation, { message_count: sequence });
    await batch.commit();
  }

  it("returns text and photo messages to the client and to staff with both consents, and hides photos from staff otherwise", async () => {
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

  it("pages staff history past runs of hidden photos, including whole batches, without gaps or repeats", async () => {
    await openChat();
    await sendChat("client", "T1").expect(201);                 // 1
    await seedPhotoMessages(55, "hidden-run-a");                 // 2–56
    await sendChat("staff", "T2").expect(201);                  // 57
    await seedPhotoMessages(3, "hidden-run-b");                  // 58–60
    await sendChat("client", "T3").expect(201);                 // 61
    await seedPhotoMessages(2, "hidden-run-c");                  // 62–63 (newest)
    await sharing({ share_meal_photos: false });
    const staffPages = async (limit: string) => {
      const pages: (string | number)[][] = [];
      let before: string | null | undefined;
      do {
        const query: Record<string, string> = { limit };
        if (before) query.before = before;
        const page = (await chatHistory("staff", query).expect(200)).body.data;
        // The cursor is the oldest visible message's own ID: nothing about the hidden photos.
        if (page.next_before !== null) assert.equal(page.next_before, page.messages[0].id);
        assert(!JSON.stringify(page).includes("sequence"));
        pages.push(page.messages.map((message: { text: string }) => message.text));
        before = page.next_before;
      } while (before);
      return pages;
    };
    assert.deepEqual(await staffPages("1"), [["T3"], ["T2"], ["T1"]]);
    assert.deepEqual(await staffPages("2"), [["T2", "T3"], ["T1"]]);
    assert.deepEqual(await staffPages("50"), [["T1", "T2", "T3"]]);
    // Starting just below T2, the first 50 messages read are all hidden photos; T1 is still found and ends the history.
    const belowT2 = (await chatHistory("staff", { before: await idAt(57), limit: "1" }).expect(200)).body.data;
    assert.deepEqual(await sequencesOf(belowT2.messages), [1]);
    assert.equal(belowT2.next_before, null);
    // The cursor is the ID of the oldest visible message on the page (T3, sequence 61).
    assert.equal((await chatHistory("staff", { limit: "1" }).expect(200)).body.data.next_before, await idAt(61));
    // Nothing visible below the first message: an empty final page.
    assert.deepEqual((await chatHistory("staff", { before: await idAt(1) }).expect(200)).body.data,
      { messages: [], next_before: null });

    // The client sees every message once across pages.
    const clientSequences: number[] = [];
    let before: string | null = null;
    do {
      const query: Record<string, string> = { limit: "7" };
      if (before) query.before = before;
      const page = (await chatHistory("client", query).expect(200)).body.data;
      clientSequences.unshift(...await sequencesOf(page.messages));
      before = page.next_before;
    } while (before);
    assert.deepEqual(clientSequences, Array.from({ length: 63 }, (_, index) => index + 1));

    // New messages during paging do not shift older pages.
    const first = (await chatHistory("staff", { limit: "1" }).expect(200)).body.data;
    assert.deepEqual(first.messages.map((message: { text: string }) => message.text), ["T3"]);
    await sendChat("staff", "T4").expect(201);
    await seedPhotoMessages(4, "hidden-run-d");
    const second = (await chatHistory("staff", { limit: "1", before: String(first.next_before) }).expect(200)).body.data;
    assert.deepEqual(second.messages.map((message: { text: string }) => message.text), ["T2"]);
    const third = (await chatHistory("staff", { limit: "1", before: String(second.next_before) }).expect(200)).body.data;
    assert.deepEqual(third.messages.map((message: { text: string }) => message.text), ["T1"]);
    assert.equal(third.next_before, null);
    assert.deepEqual(await staffPages("2"), [["T3", "T4"], ["T1", "T2"]]);
    // Limit validation is unchanged.
    for (const limit of ["0", "51"]) await chatHistory("staff", { limit }).expect(400);
  });

  it("leaves damaged text and photo records out of every history page", async () => {
    await openChat();
    await shareMealPhotos();
    await sendChat("client", "Valid text").expect(201);
    await seedPhotoMessages(1, "valid-photo");
    const messages = db.collection("conversations/client/messages");
    const photo = (await photoMessages())[0]!.data();
    await messages.doc("photo-with-text").set({ ...photo, sequence: 3, text: "Leaked photo text" });
    await messages.doc("photo-with-fingerprint").set({ ...photo, sequence: 4, request_fingerprint: "Leakedfp" });
    await messages.doc("photo-bad-type").set({ ...photo, sequence: 5, content_type: "image/gif", photo_record_id: "Leaked-gif" });
    await messages.doc("photo-staff-sender").set({ ...photo, sequence: 6, sender_id: "staff", sender_role: "staff",
      photo_record_id: "Leaked-staff" });
    await messages.doc("unknown-type").set({ ...photo, sequence: 7, type: "video", photo_record_id: "Leaked-video" });
    await messages.doc("text-bad-role").set({ kind: "support_chat_message", client_id: "client", sequence: 8, type: "text",
      sender_id: "x", sender_role: "admin", sender_name: "X", text: "Leaked text", request_fingerprint: "f",
      created_at: Timestamp.now() });
    await db.doc("conversations/client").update({ message_count: 8 });
    await sendChat("staff", "Valid reply").expect(201);   // 9
    for (const uid of ["client", "staff"]) {
      for (const limit of ["1", "2", "50"]) {
        const seen: number[] = [];
        let before: string | null = null;
        do {
          const query: Record<string, string> = { limit };
          if (before) query.before = before;
          const page = (await chatHistory(uid, query).expect(200)).body;
          assert(!JSON.stringify(page).includes("Leaked"), `${uid} ${limit}`);
          assert(page.data.messages.length > 0);
          seen.unshift(...await sequencesOf(page.data.messages));
          before = page.data.next_before;
        } while (before);
        assert.deepEqual(seen, [1, 2, 9], `${uid} ${limit}`);
      }
    }
    // A damaged message is never accepted as a cursor.
    for (const damaged of ["photo-with-text", "unknown-type"]) {
      await chatHistory("client", { before: damaged }).expect(400);
    }
  });

  // B5 privacy fixes: opaque cursors and staff state without hidden photo activity.
  it("accepts only unmodified cursors from the same conversation", async () => {
    await openChat();
    for (let index = 1; index <= 5; index++) await sendChat("client", `Cursor message ${index}`).expect(201);
    const first = (await chatHistory("client", { limit: "2" }).expect(200)).body.data;
    const cursor: string = first.next_before;
    assert.match(cursor, /^[a-f0-9]{64}$/);
    assert.equal(cursor, first.messages[0].id);
    // Not a number, not Base64 or JSON of one.
    assert(!/^\d+$/.test(cursor));
    assert(!Buffer.from(cursor, "base64").toString("utf8").includes("sequence"));
    assert.equal((await storedMessages()).find(doc => doc.id === cursor)?.get("sequence"), 4);   // only stored internally
    assert.deepEqual((await chatHistory("client", { limit: "2", before: cursor }).expect(200)).body.data.messages
      .map((message: { text: string }) => message.text), ["Cursor message 2", "Cursor message 3"]);
    // Any change to the cursor is refused, without a read audit.
    const reads = (await readAudits()).length;
    const flipped = cursor.slice(0, -1) + (cursor.endsWith("0") ? "1" : "0");
    for (const tampered of [flipped, cursor.toUpperCase(), cursor + "0", cursor.slice(1), "0".repeat(64),
      Buffer.from("3").toString("base64"), JSON.stringify({ sequence: 3 })]) {
      const response = await chatHistory("client", { before: tampered }).expect(400);
      assert.equal(response.body.code, "invalid-argument");
    }
    assert.equal((await readAudits()).length, reads);
    // A cursor from this client's conversation is refused in another client's conversation.
    // Another client's unlocked conversation (the stored B3 shape).
    await db.doc("conversations/other").set({ kind: "support_chat", client_id: "other", created_at: Timestamp.now(),
      unlocked_at: Timestamp.now(), unlocked_plan_id: "other-plan", last_message_at: null, last_client_message_at: null,
      last_staff_message_at: null });
    await request(api).get("/support-chat/other/messages").set(bearer("other")).expect(200);
    const foreign = await request(api).get("/support-chat/other/messages").query({ before: cursor }).set(bearer("other"))
      .expect(400);
    assert.equal(foreign.body.code, "invalid-argument");
    // The client's own cursor still works.
    await chatHistory("client", { before: cursor }).expect(200);
  });

  it("gives staff text-only state values while meal photos are hidden, and full values otherwise", async () => {
    await openChat();
    await shareMealPhotos();
    const meal = await seedMealPhotoPlan();
    const stateOf = async (uid: string) => (await chatState(uid).expect(200)).body.data.support_chat.conversation;
    const createdAt = async (sequence: number) => ((await db.collection("conversations/client/messages")
      .where("sequence", "==", sequence).get()).docs[0]!.get("created_at") as Timestamp).toDate().toISOString();
    await sendChat("client", "Client text").expect(201);                                  // 1
    await sendChat("staff", "Staff text").expect(201);                                    // 2
    await scheduledPhoto("chat-state-photo-00001", meal).expect(201);                      // 3

    // Both consents on: staff and client see the full values.
    const full = await stateOf("client");
    assert.equal(full.message_count, 3);
    assert.equal(full.last_message_at, await createdAt(3));
    assert.equal(full.last_client_message_at, await createdAt(3));
    assert.equal(full.last_staff_message_at, await createdAt(2));
    assert.deepEqual(await stateOf("staff"), full);

    // Share meal photos off: staff see the text-only values; the shape is unchanged.
    await sharing({ share_meal_photos: false });
    const hidden = await stateOf("staff");
    assert.deepEqual(Object.keys(hidden).sort(), Object.keys(full).sort());
    assert.deepEqual(hidden, { ...full, message_count: 2, last_message_at: await createdAt(2),
      last_client_message_at: await createdAt(1) });
    assert.deepEqual(await stateOf("client"), full);

    // A later photo changes nothing staff can see while photos are hidden.
    await sharing({ share_meal_photos: true });
    await scheduledPhoto("chat-state-photo-00002", meal, otherPng(40)).expect(201);       // 4
    await sharing({ share_meal_photos: false });
    assert.deepEqual(await stateOf("staff"), hidden);
    // The client keeps the full values after withdrawing either consent.
    const clientFull = await stateOf("client");
    assert.equal(clientFull.message_count, 4);
    assert.equal(clientFull.last_client_message_at, await createdAt(4));
    await sharing({ share_support_chat: false });
    assert.deepEqual(await stateOf("client"), clientFull);
    denied(await chatState("staff"));
    await sharing({ share_support_chat: true });

    // A text message stored without a type still counts as visible (only meal photos are hidden).
    const untypedAt = Timestamp.fromMillis(Date.now());
    await db.doc("conversations/client/messages/untyped-text").set({ kind: "support_chat_message", client_id: "client",
      sequence: 5, sender_id: "client", sender_role: "client", sender_name: "Client", text: "Old text",
      request_fingerprint: messageFingerprint("Old text"), created_at: untypedAt });
    await db.doc("conversations/client").update({ message_count: 5, last_message_at: untypedAt,
      last_client_message_at: untypedAt });
    const withUntyped = await stateOf("staff");
    assert.equal(withUntyped.message_count, 3);
    assert.equal(withUntyped.last_message_at, untypedAt.toDate().toISOString());
    assert.equal(withUntyped.last_client_message_at, untypedAt.toDate().toISOString());
    // With photos shown again, staff get the stored values.
    await sharing({ share_meal_photos: true });
    assert.deepEqual(await stateOf("staff"), await stateOf("client"));
    assert.equal((await stateOf("staff")).message_count, 5);
  });

  it("reads valid legacy text messages without a type in history and state, and never malformed ones", async () => {
    await openChat();
    await shareMealPhotos();
    const messages = db.collection("conversations/client/messages");
    const base = Date.now() - 60_000;
    const at = (offset: number) => Timestamp.fromMillis(base + offset * 1000);
    const legacyText = (sequence: number, role: "client" | "staff", text: string) => ({
      kind: "support_chat_message", client_id: "client", sequence, sender_id: role, sender_role: role,
      sender_name: role === "client" ? "Client" : "Sita Staff", text, request_fingerprint: messageFingerprint(text),
      created_at: at(sequence),
    });
    await sendChat("client", "Typed text").expect(201);                                          // 1
    // Real IDs (as B4 stored them), so they also work as history cursors.
    const legacyClientId = supportChatMessageId("client", "client", "legacy-request-client-1");
    const legacyStaffId = supportChatMessageId("staff", "client", "legacy-request-staff-01");
    await messages.doc(legacyClientId).set(legacyText(2, "client", "Legacy client text"));
    await messages.doc(legacyStaffId).set(legacyText(3, "staff", "Legacy staff text"));
    await db.doc("conversations/client").update({ message_count: 3 });
    await seedPhotoMessages(1, "legacy-photo");                                                  // 4
    const stateOf = async (uid: string) => (await chatState(uid).expect(200)).body.data.support_chat.conversation;
    const iso = (sequence: number) => at(sequence).toDate().toISOString();

    // History: legacy messages come back as type "text" for the client and for staff.
    assert.deepEqual(await historyTypes("client"), ["Typed text", "Legacy client text", "Legacy staff text", "photo"]);
    const page = (await chatHistory("client").expect(200)).body.data.messages;
    assert.deepEqual(page.slice(1, 3).map((message: { id: string; type: string }) => [message.id, message.type]),
      [[legacyClientId, "text"], [legacyStaffId, "text"]]);
    assert.deepEqual(Object.keys(page[1]).sort(),
      ["created_at", "id", "sender_id", "sender_name", "sender_role", "text", "type"]);
    await sharing({ share_meal_photos: false });
    assert.deepEqual(await historyTypes("staff"), ["Typed text", "Legacy client text", "Legacy staff text"]);
    // Paging one at a time passes through legacy messages without gaps; a legacy ID is a valid cursor.
    const seen: string[] = [];
    let before: string | null = null;
    do {
      const query: Record<string, string> = { limit: "1" };
      if (before) query.before = before;
      const data = (await chatHistory("staff", query).expect(200)).body.data;
      seen.unshift(...data.messages.map((message: { text: string }) => message.text));
      before = data.next_before;
    } while (before);
    assert.deepEqual(seen, ["Typed text", "Legacy client text", "Legacy staff text"]);

    // State for staff with photos hidden agrees with that history: 3 visible messages, the
    // newest visible one is the legacy staff text, the newest client one the legacy client text.
    const hidden = await stateOf("staff");
    assert.equal(hidden.message_count, 3);
    assert.equal(hidden.last_message_at, iso(3));
    assert.equal(hidden.last_client_message_at, iso(2));

    // Malformed documents, newer than everything else: never text, in history or in state times.
    await messages.doc("no-type-photo-fields").set({ ...legacyText(5, "client", "Malformed A"), photo_record_id: "p1",
      content_type: "image/png", meal: null });
    await messages.doc("null-type").set({ ...legacyText(6, "client", "Malformed B"), type: null });
    const noFingerprint: Record<string, unknown> = legacyText(7, "client", "Malformed C");
    delete noFingerprint.request_fingerprint;
    await messages.doc("no-fingerprint").set(noFingerprint);
    const noText: Record<string, unknown> = legacyText(8, "client", "Malformed D");
    delete noText.text;
    await messages.doc("no-text").set(noText);
    await db.doc("conversations/client").update({ message_count: 8 });
    for (const uid of ["client", "staff"]) {
      const body = JSON.stringify((await chatHistory(uid).expect(200)).body);
      assert(!body.includes("Malformed"), uid);
    }
    assert.deepEqual(await historyTypes("staff"), ["Typed text", "Legacy client text", "Legacy staff text"]);
    const afterMalformed = await stateOf("staff");
    assert.equal(afterMalformed.last_message_at, iso(3));
    assert.equal(afterMalformed.last_client_message_at, iso(2));
    // message_count is the stored count minus photo messages for every reader's purposes: it
    // still includes the malformed documents (as the client's stored count does).
    assert.equal(afterMalformed.message_count, 8 - 1);
    await sharing({ share_meal_photos: true });
    assert.deepEqual(await historyTypes("staff"), ["Typed text", "Legacy client text", "Legacy staff text", "photo"]);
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
