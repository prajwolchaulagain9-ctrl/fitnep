import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { planFoodDetails } from "../src/food_catalogue";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import type { PlanDaySelection } from "../src/diet_plan_days";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { createFitnepDependencies } from "../src/api_factory";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

function catalogueDetails(foodId: string) {
  return planFoodDetails(foodCatalogueSeed.find(food => food.id === foodId)!);
}

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Day-wise diet plan content across the real workflow", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";

  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "diet-plan-days");
    auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" });
    assert(reset.ok);
    await resetFirestoreEmulator(firestoreHost!);
    const roles = { dietitian: "dietitian", staff: "staff", admin: "admin", client: "client", "other-client": "client" };
    for (const [uid, role] of Object.entries(roles)) {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, password, emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      const signedIn = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }),
      });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", version: 1,
      assigned_at: new Date(Date.now()).toISOString(), assigned_by_id: "admin",
      team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 },
    });
    await db.doc("client_intakes/client").set({
      client_id: "client", version: 1, status: "submitted", allergies: [],
      submitted_at: Timestamp.fromMillis(Date.now() - 3_600_000),
    });
    await db.doc("customer_purchases/client/purchases/verified").set({
      purchased_at: Timestamp.fromMillis(Date.now() - 86_400_000),
      expires_at: Timestamp.fromMillis(Date.now() + 86_400_000),
    });
    await db.doc("consultations/attended").set({
      client_id: "client", status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(Date.now() - 2_700_000),
      completed_at: Timestamp.fromMillis(Date.now() - 1_800_000),
    });
    const privacy = new FirestorePrivacyAcceptanceStore(db);
    for (const uid of ["client", "other-client"]) {
      await privacy.recordForClient(uid, {
        age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
      });
    }
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });
  });
  after(() => deleteApp(app));

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const planPath = (id: string) => `/clients/client/diet-plans/${id}`;
  const act = (id: string, uid: string, action: string, version: number) =>
    request(api).patch(planPath(id)).set(bearer(uid)).send({ action, version });

  function fifteenDays(): PlanDaySelection[] {
    return Array.from({ length: 15 }, (_, index) => ({
      meals: [
        { title: "Breakfast", time: "07:30", ...(index === 0 ? { reminder_id: "meal-breakfast" } : {}),
          ...(index === 3 ? { note: "Oat porridge with milk" } : {}), items: [
          { food_id: "oatmeal-cooked-water", amount: 50 },
          { food_id: "dudh-cow", amount_text: "150–200 ml" },
        ] },
        { title: "Lunch", items: [
          { food_id: "bhat-cooked", amount: 150.5 },
          { food_id: "dal-cooked", amount_text: "1 bowl" },
        ] },
        { title: "Dinner", items: [
          { food_id: "chiura-taichin", amount_text: "50–60 gms" },
          { food_id: "rohu-raw", amount: 120 + index },
        ] },
      ],
    }));
  }

  it("creates, edits, versions and publishes a 15-day plan without losing any content", async () => {
    const plansPath = "/clients/client/diet-plans";
    const mealsPath = "/clients/client/daily-meals";
    const reminderPath = `${mealsPath}?scope=plan`;
    const revision = async (uid: string) =>
      (await db.doc(`users/${uid}/preferences/notifications`).get()).get("meal_reminder_revision");
    const created = await request(api).post(plansPath).set(bearer("dietitian"))
      .send({ title: "Fifteen-day plan", description: "General dietary guidance.", draft: true,
        days: fifteenDays() }).expect(201);
    const id = created.body.data.plan.id as string;
    const detailPath = `/diet-plans/${id}`;
    const clientPlans = async () =>
      (await request(api).get(plansPath).set(bearer("client")).expect(200)).body.data.plans;
    assert.deepEqual(created.body.data.plan.days[0].meals[0].items, [
      { food_id: "oatmeal-cooked-water", amount: 50, ...catalogueDetails("oatmeal-cooked-water") },
      { food_id: "dudh-cow", amount_text: "150–200 ml", ...catalogueDetails("dudh-cow") },
    ]);
    assert.deepEqual(created.body.data.plan.days[0].meals[2].items[0],
      { food_id: "chiura-taichin", amount_text: "50–60 gms", ...catalogueDetails("chiura-taichin") });
    assert.equal(created.body.data.plan.days[3].meals[0].note, "Oat porridge with milk");
    assert.equal(created.body.data.plan.days.length, 15);
    assert.equal(created.body.data.plan.days[14].meals[2].items[1].amount, 134);

    const edited = fifteenDays();
    edited[4]!.meals[2]!.items[1] = { food_id: "rohu-raw", amount: 175 };
    edited[4]!.meals[2]!.note = "Updated dinner";
    edited[9]!.meals[1]!.items[0] = { food_id: "bhat-cooked", amount_text: "1–1.5 cups" };
    const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Fifteen-day plan", description: "General dietary guidance.", draft: true,
        version: 1, days: edited }).expect(200);
    assert.equal(saved.body.data.plan.version, 2);
    assert.deepEqual(saved.body.data.plan.days[4].meals[2], {
      title: "Dinner", note: "Updated dinner", items: [
        { food_id: "chiura-taichin", amount_text: "50–60 gms", ...catalogueDetails("chiura-taichin") },
        { food_id: "rohu-raw", amount: 175, ...catalogueDetails("rohu-raw") },
      ],
    });
    assert.deepEqual(saved.body.data.plan.days[9].meals[1].items[0],
      { food_id: "bhat-cooked", amount_text: "1–1.5 cups", ...catalogueDetails("bhat-cooked") });

    const firstVersion = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;
    assert.equal(firstVersion.status, "draft");
    assert.equal(firstVersion.food_items, undefined);
    assert.deepEqual(firstVersion.days[4].meals[2].items[1].amount, 124);
    assert.equal(firstVersion.days[4].meals[2].note, undefined);

    await act(id, "dietitian", "submit", 2).expect(200);
    assert.deepEqual(await clientPlans(), []);
    await request(api).get(detailPath).set(bearer("client")).expect(403);
    const unpublished = await request(api).get(reminderPath).set(bearer("client")).expect(200);
    const { today } = (await request(api).get(mealsPath).set(bearer("client")).expect(200)).body.data;
    assert.match(today, /^\d{4}-\d{2}-\d{2}$/);
    assert.deepEqual(unpublished.body.data, { scope: "plan", today, plan: null, plan_period: null });
    assert.equal(await revision("client"), undefined);
    for (const uid of ["dietitian", "admin"]) await act(id, uid, "publish", 2).expect(403);
    await act(id, "staff", "publish", 2).expect(200);
    assert.equal(await revision("client"), 1);

    const secondVersion = (await db.doc(`diet_plans/${id}/versions/2`).get()).data()!;
    assert.equal(secondVersion.status, "published");
    assert.deepEqual(secondVersion.days, saved.body.data.plan.days);

    const stored = (await db.doc(`diet_plans/${id}`).get()).data()!;
    assert.equal(stored.status, "published");
    assert.equal(stored.food_items, undefined);
    assert.equal(stored.title, "Fifteen-day plan");
    assert.equal(stored.description, "General dietary guidance.");
    assert.deepEqual(stored.published.days, saved.body.data.plan.days);
    assert.equal(stored.published.days.length, 15);

    const clientView = async () =>
      (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    const published = await clientView();
    assert.equal(published.id, id);
    assert.equal(published.status, "published");
    assert.equal(published.version, 2);
    assert.equal(published.published_at, stored.published_at.toDate().toISOString());
    assert.deepEqual(published.days, saved.body.data.plan.days);
    assert.equal(published.title, "Fifteen-day plan");
    assert.equal(published.description, "General dietary guidance.");
    assert.deepEqual(await clientPlans(), [published]);

    await request(api).get(reminderPath).set(bearer("dietitian")).expect(403);
    const reminders = (await request(api).get(reminderPath).set(bearer("client")).expect(200)).body.data;
    assert.equal(reminders.scope, "plan");
    assert.equal(reminders.plan.id, id);
    assert.equal(reminders.plan.days[14].meals[0].time, "07:30");
    assert.equal(Date.parse(reminders.plan_period.end) - Date.parse(reminders.plan_period.start), 14 * 86_400_000);
    assert(!("statuses" in reminders) && !("scheduled_date" in reminders));
    const daily = (await request(api).get(mealsPath).set(bearer("client")).expect(200)).body.data;
    assert.equal(reminders.today, daily.today);
    const logMeal = async () => (await request(api).put(mealsPath).set(bearer("client")).send({
      plan_id: id, plan_version: 2, scheduled_date: daily.scheduled_date, meal_key: "meal-0", status: "logged",
    }).expect(200)).body.data;
    assert.deepEqual(await logMeal(), { status: "logged", already_recorded: false });
    assert.deepEqual(await logMeal(), { status: "logged", already_recorded: true });
    assert.equal(await revision("client"), 2);
    const logged = (await request(api).get(reminderPath).set(bearer("client")).expect(200)).body.data;
    assert.equal(logged.today, daily.today);
    assert.equal(logged.scheduled_date, daily.scheduled_date);
    assert.deepEqual(logged.statuses, { "meal-0": "logged" });

    const listed = await request(api).get(plansPath).set(bearer("dietitian")).expect(200);
    assert.deepEqual(listed.body.data.plans[0].days, saved.body.data.plan.days);
    assert.equal(typeof listed.body.data.plans[0].updated_at, "string");

    await request(api).get("/clients/other-client/diet-plans").set(bearer("other-client")).expect(200);
    await request(api).get(plansPath).set(bearer("other-client")).expect(403);
    await request(api).get(detailPath).set(bearer("other-client")).expect(403);

    edited[0]!.meals[0]!.note = "Unpublished breakfast note";
    edited[0]!.meals[0]!.time = "08:30";
    edited[0]!.meals.pop();
    edited[0]!.meals.reverse();
    const revised = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Unpublished revision", draft: true, version: 2,
        revision_reason: "Client requested breakfast changes", days: edited }).expect(200);
    assert.equal(revised.body.data.plan.status, "draft");
    assert.equal(revised.body.data.plan.version, 3);
    assert.equal(revised.body.data.plan.days[0].meals[1].note, "Unpublished breakfast note");
    assert.deepEqual(await clientPlans(), [published]);
    assert.deepEqual(await clientView(), published);

    await act(id, "dietitian", "submit", 3).expect(200);
    assert.deepEqual(await clientPlans(), [published]);
    assert.deepEqual(await clientView(), published);
    assert.equal(await revision("client"), 2);
    await act(id, "staff", "publish", 3).expect(200);
    assert.equal(await revision("client"), 3);
    assert.equal(await revision("other-client"), undefined);

    const updated = await clientView();
    assert.equal(updated.id, id);
    assert.equal(updated.version, 3);
    assert.equal(updated.status, "published");
    assert(Date.parse(updated.published_at) >= Date.parse(published.published_at));
    assert.equal(updated.days.length, 15);
    assert.equal(updated.days[0].meals[1].note, "Unpublished breakfast note");
    assert.deepEqual(updated.days, revised.body.data.plan.days);
    assert.deepEqual(await clientPlans(), [updated]);
    const refreshed = (await request(api).get(reminderPath).set(bearer("client")).expect(200)).body.data;
    assert.equal(refreshed.plan.days[0].meals.length, 2);
    assert.equal(refreshed.plan.days[0].meals[1].time, "08:30");
    assert.equal(refreshed.plan.days[0].meals[1].reminder_id, "meal-breakfast");
    assert.deepEqual(refreshed.statuses, { "meal-1": "logged" });
    const refreshedDay = (await request(api).get(mealsPath).set(bearer("client")).expect(200)).body.data;
    assert.deepEqual(refreshedDay.statuses, refreshed.statuses);
    await request(api).put(mealsPath).set(bearer("client")).send({
      plan_id: id, plan_version: 3, scheduled_date: refreshedDay.scheduled_date, meal_key: "meal-1", status: "logged",
    }).expect(200, { data: { status: "logged", already_recorded: true } });
    assert.equal(await revision("client"), 3);
    const unrelated = await request(api).get("/clients/other-client/diet-plans").set(bearer("other-client")).expect(200);
    assert.deepEqual(unrelated.body.data.plans, []);
    await request(api).get(detailPath).set(bearer("other-client")).expect(403);
  });

  it("requires and records a revision reason for a published plan", async () => {
    const plansPath = "/clients/client/diet-plans";
    const created = await request(api).post(plansPath).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        days: fifteenDays() }).expect(201);
    const id = created.body.data.plan.id as string;
    await act(id, "dietitian", "submit", 1).expect(200);
    await act(id, "staff", "publish", 1).expect(200);
    const detailPath = `/diet-plans/${id}`;
    const published = (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    const firstVersionBefore = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;

    const edited = fifteenDays();
    edited[0]!.meals[1]!.items[0] = { food_id: "bhat-cooked", amount: 175 };
    const missingReason = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 1, days: edited }).expect(400);
    assert.match(missingReason.body.error, /reason for revising/i);
    const blankReason = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 1, revision_reason: "   ", days: edited }).expect(400);
    assert.match(blankReason.body.error, /Reason for revision/i);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      published);

    const reason = "Increase the lunch portion after the consultation";
    const revised = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 1, revision_reason: reason, days: edited }).expect(200);
    assert.equal(revised.body.data.plan.status, "draft");
    assert.equal(revised.body.data.plan.version, 2);
    assert.equal(revised.body.data.plan.revision_reason, reason);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      published);
    // A repeated revision request cannot fork a second draft.
    const duplicate = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 1, revision_reason: reason, days: edited }).expect(400);
    assert.match(duplicate.body.error, /version changed/i);

    const revisedVersion = (await db.doc(`diet_plans/${id}/versions/2`).get()).data()!;
    assert.equal(revisedVersion.status, "draft");
    assert.equal(revisedVersion.previous_version, 1);
    assert.equal(revisedVersion.revision_reason, reason);
    assert.deepEqual(revisedVersion.days, revised.body.data.plan.days);
    assert.deepEqual((await db.doc(`diet_plans/${id}/versions/1`).get()).data(), firstVersionBefore);

    // Continuing the same revision later updates the saved draft version and
    // keeps its original reason without asking for it again.
    edited[1]!.meals[0]!.note = "Saved from a later editing session";
    const resumed = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 2, days: edited }).expect(200);
    assert.equal(resumed.body.data.plan.status, "draft");
    assert.equal(resumed.body.data.plan.version, 2);
    assert.equal(resumed.body.data.plan.revision_reason, reason);
    assert.equal((await db.doc(`diet_plans/${id}/versions/2`).get()).get("revision_reason"), reason);
    assert.deepEqual((await db.collection(`diet_plans/${id}/versions`).get()).docs.map(doc => doc.id).sort(),
      ["1", "2"]);
    await request(api).get(`${detailPath}/versions/2`).set(bearer("client")).expect(403);
    const history = (await request(api).get(`${detailPath}/versions`).set(bearer("dietitian"))
      .expect(200)).body.data.versions;
    assert.equal(history.find((entry: { version: number }) => entry.version === 2).revision_reason, reason);
    assert.equal(history.find((entry: { version: number }) => entry.version === 2).previous_version, 1);
    assert.equal(history.find((entry: { version: number }) => entry.version === 1).previous_version, undefined);

    await act(id, "dietitian", "submit", 2).expect(200);
    const review = (await request(api).get(detailPath).set(bearer("staff")).expect(200)).body.data.diet_plan;
    assert.equal(review.revision_reason, reason);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      published);
    await act(id, "staff", "publish", 2).expect(200);
    const updated = (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    assert.equal(updated.version, 2);
    assert.equal(updated.revision_reason, undefined);
    assert.deepEqual(updated.days, resumed.body.data.plan.days);
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("revision_reason"), undefined);
    // Publishing clears the old reason, so a later revision must supply a new one.
    const staleReason = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true, version: 2, days: edited });
    assert.equal(staleReason.status, 400);
    assert.match(staleReason.body.error, /reason for revising/i);

    const secondReason = "Adjust dinner after the follow-up consultation";
    const secondEdited = fifteenDays();
    secondEdited[14]!.meals[2]!.note = "Lighter dinner";
    const secondRevision = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Published plan", description: "Original plan.", draft: true,
        version: 2, revision_reason: secondReason, days: secondEdited }).expect(200);
    assert.equal(secondRevision.body.data.plan.status, "draft");
    assert.equal(secondRevision.body.data.plan.version, 3);
    assert.equal(secondRevision.body.data.plan.revision_reason, secondReason);
    assert.equal((await db.doc(`diet_plans/${id}/versions/2`).get()).get("revision_reason"), reason);
    assert.equal((await db.doc(`diet_plans/${id}/versions/1`).get()).get("revision_reason"), undefined);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      updated);
    const twoRevisions = (await request(api).get(`${detailPath}/versions`).set(bearer("dietitian"))
      .expect(200)).body.data.versions;
    assert.equal(twoRevisions.find((entry: { version: number }) => entry.version === 2).revision_reason, reason);
    assert.equal(twoRevisions.find((entry: { version: number }) => entry.version === 3).revision_reason, secondReason);
    await act(id, "dietitian", "submit", 3).expect(200);
    assert.equal((await request(api).get(detailPath).set(bearer("staff")).expect(200))
      .body.data.diet_plan.revision_reason, secondReason);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      updated);
    await act(id, "staff", "publish", 3).expect(200);
    const latest = (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    assert.equal(latest.version, 3);
    assert.equal(latest.revision_reason, undefined);
    assert.equal(latest.days[14].meals[2].note, "Lighter dinner");
  });

  it("sends a revised plan through review, return and publication without exposing drafts", async () => {
    const plansPath = "/clients/client/diet-plans";
    const created = await request(api).post(plansPath).set(bearer("dietitian"))
      .send({ title: "Reviewed plan", description: "Initial guidance.", draft: true,
        days: fifteenDays() }).expect(201);
    const id = created.body.data.plan.id as string;
    const detailPath = `/diet-plans/${id}`;
    const planRef = db.doc(`diet_plans/${id}`);
    const clientView = async () =>
      (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    await act(id, "dietitian", "submit", 1).expect(200);
    await act(id, "staff", "publish", 1).expect(200);
    const published = await clientView();
    const publishedVersion = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;
    const waitForNotice = async (eventKey: string) => {
      for (let attempt = 0; attempt < 40; attempt++) {
        const notices = await db.collection("notifications").where("event_key", "==", eventKey).get();
        if (!notices.empty) return;
        await new Promise(resolve => setTimeout(resolve, 100));
      }
      assert.fail(`Notification ${eventKey} was not delivered.`);
    };

    const firstReason = "Add the client's requested evening snack";
    const revisedDays = fifteenDays();
    revisedDays[2]!.meals.push({ title: "Evening snack", time: "17:30", items: [
      { food_id: "bhat-cooked", amount: 80 },
    ] });
    // Save an unfinished revision first. The empty day must not be submit-ready,
    // but the draft has to remain available for the dietitian to continue later.
    const incompleteDays = fifteenDays();
    incompleteDays[7]!.meals = [];
    incompleteDays[6]!.meals[0]!.items = [];
    const incompleteDraft = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Reviewed plan", description: "Initial guidance.", draft: true, version: 1,
        revision_reason: firstReason, days: incompleteDays }).expect(200);
    assert.equal(incompleteDraft.body.data.plan.status, "draft");
    assert.equal(incompleteDraft.body.data.plan.version, 2);
    assert.deepEqual(incompleteDraft.body.data.plan.days[7].meals, []);
    assert.equal(incompleteDraft.body.data.plan.revision_reason, firstReason);
    const unfinished = await act(id, "dietitian", "submit", 2).expect(400);
    assert.match(unfinished.body.error, /Add at least one meal to day 8/);
    assert.match(unfinished.body.error, /Add at least one food to day 7, meal 1/);

    const revised = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Reviewed plan", description: "Initial guidance.", draft: true, version: 2,
        days: revisedDays }).expect(200);
    assert.equal(revised.body.data.plan.version, 2);
    assert.equal(revised.body.data.plan.revision_reason, firstReason);

    // The reason is part of the submission requirements, not only the editor.
    await planRef.update({ revision_reason: null });
    const missingSubmitReason = await act(id, "dietitian", "submit", 2).expect(400);
    assert.match(missingSubmitReason.body.error, /reason for revising this plan/i);
    await planRef.update({ revision_reason: firstReason });
    const submitted = await act(id, "dietitian", "submit", 2).expect(200);
    assert.equal(submitted.body.data.plan.status, "submitted");
    const submittedHead = (await planRef.get()).data()!;
    assert.equal(submittedHead.saved_by_id, "dietitian");
    assert.equal(submittedHead.latest_submission_version, 2);
    assert(submittedHead.submitted_at instanceof Timestamp);
    const submittedVersion = (await db.doc(`diet_plans/${id}/versions/2`).get()).data()!;
    assert.equal(submittedVersion.status, "submitted");
    assert.equal(submittedVersion.revision_reason, firstReason);
    assert.equal(typeof submittedVersion.submission_id, "string");
    assert.deepEqual(await clientView(), published);
    await db.doc("users/staff").update({ "permissions.plans_review": true });
    const reviewQueue = (await request(api).get("/admin/plan-reviews").set(bearer("staff"))
      .expect(200)).body.data.reviews;
    const revisedReview = reviewQueue.find((entry: { plan_id: string }) => entry.plan_id === id);
    assert.equal(revisedReview.version, 2);
    assert.equal(revisedReview.title, "Reviewed plan");
    await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Edited while submitted", description: "Should fail.", draft: true,
        version: 2, revision_reason: firstReason, days: revisedDays }).expect(400);
    const duplicateSubmit = await act(id, "dietitian", "submit", 2).expect(409);
    assert.equal(duplicateSubmit.body.code, "plan-already-submitted");

    await new HostedWorkflowDelivery(db, () => Date.now() + 1_000).drain();
    await waitForNotice(`plan-review:2:${id}:staff`);
    const review = (await request(api).get(detailPath).set(bearer("staff")).expect(200)).body.data.diet_plan;
    assert.equal(review.revision_reason, firstReason);

    const returnNote = "Add a vegetarian dinner option on day 3";
    const returned = await request(api).patch(planPath(id)).set(bearer("staff"))
      .send({ action: "return", version: 2, reason: returnNote }).expect(200);
    assert.equal(returned.body.data.plan.status, "returned");
    assert.equal(returned.body.data.plan.return_reason, returnNote);
    assert.deepEqual(await clientView(), published);
    const returnedVersion = (await db.doc(`diet_plans/${id}/versions/2`).get()).data()!;
    assert.equal(returnedVersion.status, "returned");
    assert.equal(returnedVersion.return_reason, returnNote);
    assert.equal(returnedVersion.revision_reason, firstReason);
    const returnedHistory = (await request(api).get(`${detailPath}/versions`).set(bearer("dietitian"))
      .expect(200)).body.data.versions;
    const returnedEntry = returnedHistory.find((entry: { version: number }) => entry.version === 2);
    assert.equal(returnedEntry.status, "returned");
    assert.equal(returnedEntry.previous_version, 1);
    assert.equal(returnedEntry.saved_by_id, "dietitian");
    assert.equal(returnedEntry.saved_by_name, "dietitian@fitnep.test");
    assert.equal(typeof returnedEntry.saved_at, "string");
    assert.equal(returnedEntry.revision_reason, firstReason);
    assert.equal(returnedEntry.submission.submission_id, submittedVersion.submission_id);
    assert.equal(typeof returnedEntry.submission.submitted_at, "string");
    assert.equal(returnedEntry.submission.dietitian_id, "dietitian");
    assert.equal(returnedEntry.submission.dietitian_name, "dietitian@fitnep.test");
    assert.equal(returnedEntry.submission.previous_status, "draft");
    assert.equal(returnedEntry.submission.new_status, "submitted");
    assert.equal(returnedEntry.review.status, "returned");
    assert.equal(returnedEntry.review.decided_by_id, "staff");
    assert.equal(returnedEntry.review.decided_by_name, "staff@fitnep.test");
    assert.equal(typeof returnedEntry.review.decided_at, "string");
    assert.equal(returnedEntry.review.comments, returnNote);
    assert.equal(returnedEntry.review.reason, returnNote);

    const returnedWithoutReason = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Reviewed plan", description: "Initial guidance.", draft: true, version: 2,
        days: revisedDays }).expect(400);
    assert.match(returnedWithoutReason.body.error, /reason for revising this plan/i);
    const secondReason = "Address the reviewer's vegetarian dinner request";
    const correctedDays = fifteenDays();
    correctedDays[2]!.meals[2] = { title: "Dinner", time: "19:30", items: [
      { food_id: "dal-cooked", amount_text: "1 bowl" },
    ] };
    const corrected = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Reviewed plan", description: "Initial guidance.", draft: true, version: 2,
        revision_reason: secondReason, days: correctedDays }).expect(200);
    assert.equal(corrected.body.data.plan.status, "draft");
    assert.equal(corrected.body.data.plan.version, 3);
    assert.equal(corrected.body.data.plan.return_reason, returnNote);
    assert.deepEqual(await clientView(), published);

    await act(id, "dietitian", "submit", 3).expect(200);
    assert.deepEqual(await clientView(), published);
    await new HostedWorkflowDelivery(db, () => Date.now() + 2_000).drain();
    await waitForNotice(`plan-review:3:${id}:staff`);
    await act(id, "staff", "publish", 3).expect(200);
    const latest = await clientView();
    assert.equal(latest.version, 3);
    assert.equal(latest.days[2].meals[2].items[0].food_id, "dal-cooked");
    assert.deepEqual((await db.doc(`diet_plans/${id}/versions/1`).get()).data(), publishedVersion);
    assert.equal((await db.doc(`diet_plans/${id}/versions/2`).get()).get("revision_reason"), firstReason);
    const finalHistory = (await request(api).get(`${detailPath}/versions`).set(bearer("dietitian"))
      .expect(200)).body.data.versions;
    const firstEntry = finalHistory.find((entry: { version: number }) => entry.version === 1);
    const secondEntry = finalHistory.find((entry: { version: number }) => entry.version === 2);
    const thirdEntry = finalHistory.find((entry: { version: number }) => entry.version === 3);
    assert.equal(firstEntry.revision_reason, undefined);
    assert.equal(secondEntry.revision_reason, firstReason);
    assert.equal(secondEntry.review.comments, returnNote);
    assert.equal(thirdEntry.status, "published");
    assert.equal(thirdEntry.previous_version, 2);
    assert.equal(thirdEntry.revision_reason, secondReason);
    assert.equal(thirdEntry.saved_by_id, "dietitian");
    assert.equal(thirdEntry.saved_by_name, "dietitian@fitnep.test");
    assert.equal(thirdEntry.submission.previous_status, "draft");
    assert.equal(thirdEntry.review.status, "approved");
    assert.equal(thirdEntry.review.decided_by_id, "staff");
    assert.equal(thirdEntry.review.decided_by_name, "staff@fitnep.test");
    assert.equal(thirdEntry.review.comments, null);
    await act(id, "staff", "publish", 3).expect(400);
    await new HostedWorkflowDelivery(db, () => Date.now() + 3_000).drain();
    await waitForNotice(`plan:${id}:published:v3`);
  });

  it("creates a separate draft version when a published catalogue plan is revised", async () => {
    const fields = { title: "Catalogue plan", description: "Original catalogue guidance." };
    const mealDays = Array.from({ length: 15 }, () => ({
      meals: [{ food_ids: ["bhat-cooked"] }],
    }));
    await db.doc("client_intakes/client").update({ dietary_restrictions: [] });
    await Promise.all([
      db.doc("food_catalog/bhat-cooked").set({ name: "Bhat", allergens: [], restriction_conflicts: [] }),
      db.doc("food_catalog/dal-cooked").set({ name: "Dal", allergens: [], restriction_conflicts: [] }),
    ]);
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ ...fields, draft: true, meal_days: mealDays });
    assert.equal(created.status, 201, created.text);
    const id = created.body.data.plan.id as string;
    const planPath = `/clients/client/diet-plans/${id}`;
    const detailPath = `/diet-plans/${id}`;
    const act = (uid: string, action: string, revision: number) =>
      request(api).patch(planPath).set(bearer(uid)).send({ action, revision });

    const submitted = (await act("dietitian", "submit", created.body.data.plan.revision).expect(200)).body.data.plan;
    const published = (await act("staff", "publish", submitted.revision).expect(200)).body.data.plan;
    const publishedVersion = (await db.doc(`diet_plans/${id}/versions/${published.version}`).get()).data()!;
    const clientBefore = (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    assert.equal(clientBefore.version, published.version);

    const reason = "Update the published catalogue meals";
    const revisedDays = mealDays.map((day, index) => index === 0
      ? { meals: [{ food_ids: ["bhat-cooked", "dal-cooked"] }] }
      : day);
    const revised = await request(api).patch(planPath).set(bearer("dietitian"))
      .send({ ...fields, title: "Catalogue plan revised", draft: true,
        revision_reason: reason, revision: published.revision, meal_days: revisedDays }).expect(200);
    const draft = revised.body.data.plan;
    const draftVersion = published.version + 1;
    assert.equal(draft.status, "draft");
    assert.equal(draft.version, draftVersion);
    assert.equal(draft.previous_version, published.version);
    assert.equal(draft.revision_reason, reason);
    assert.deepEqual(draft.meal_days[0], { meals: [{ food_ids: ["bhat-cooked", "dal-cooked"] }] });

    const storedDraft = (await db.doc(`diet_plans/${id}/versions/${draftVersion}`).get()).data()!;
    assert.equal(storedDraft.status, "draft");
    assert.equal(storedDraft.previous_version, published.version);
    assert.equal(storedDraft.revision_reason, reason);
    assert.equal(storedDraft.client_id, "client");
    assert.deepEqual((await db.doc(`diet_plans/${id}/versions/${published.version}`).get()).data(), publishedVersion);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      clientBefore);
    await request(api).get(`${detailPath}/versions/${draftVersion}`).set(bearer("client")).expect(403);

    const duplicate = await request(api).patch(planPath).set(bearer("dietitian"))
      .send({ ...fields, title: "Duplicate draft", draft: true, revision_reason: reason,
        revision: published.revision, meal_days: revisedDays }).expect(400);
    assert.match(duplicate.body.error, /plan changed/i);

    const editedDays = [...revisedDays];
    editedDays[1] = { meals: [{ food_ids: ["dal-cooked"] }] };
    const edited = await request(api).patch(planPath).set(bearer("dietitian"))
      .send({ ...fields, title: "Catalogue plan revised", draft: true,
        revision_reason: reason, revision: draft.revision, meal_days: editedDays }).expect(200);
    assert.equal(edited.body.data.plan.version, draftVersion);
    assert.equal((await db.collection(`diet_plans/${id}/versions`).get()).size,
      published.version + 1);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      clientBefore);

    const resubmitted = (await act("dietitian", "submit", edited.body.data.plan.revision).expect(200)).body.data.plan;
    assert.equal(resubmitted.version, draftVersion + 1);
    const republished = (await act("staff", "publish", resubmitted.revision).expect(200)).body.data.plan;
    const clientAfter = (await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan;
    assert.equal(clientAfter.version, draftVersion + 2);
    assert.equal(clientAfter.title, "Catalogue plan revised");
    assert.equal((await db.doc(`diet_plans/${id}/versions/${draftVersion}`).get()).get("status"), "draft");
    assert.deepEqual((await db.doc(`diet_plans/${id}/versions/${published.version}`).get()).data(), publishedVersion);

    const secondRevision = await request(api).patch(planPath).set(bearer("dietitian"))
      .send({ ...fields, title: "Catalogue plan revised again", draft: true,
        revision_reason: "Another client update", revision: republished.revision, meal_days: editedDays }).expect(200);
    const secondDraft = secondRevision.body.data.plan;
    assert.equal(secondDraft.version, republished.version + 1);
    assert.equal(secondDraft.previous_version, republished.version);
    assert.equal((await db.doc(`diet_plans/${id}/versions/${secondDraft.version}`).get()).get("previous_version"),
      republished.version);
    assert.deepEqual((await request(api).get(detailPath).set(bearer("client")).expect(200)).body.data.diet_plan,
      clientAfter);
  });

  it("keeps legacy flat plans unchanged and refuses to convert their layout", async () => {
    const foods = [{ food_id: "bhat-cooked", amount: 150.5 }, { food_id: "dal-cooked", amount_text: "1 bowl" }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Flat plan", description: "Legacy layout.", draft: true, food_items: foods }).expect(201);
    const id = created.body.data.plan.id as string;
    assert.equal(created.body.data.plan.days, undefined);
    assert.deepEqual(created.body.data.plan.food_items, [
      { food_id: "bhat-cooked", amount: 150.5, ...catalogueDetails("bhat-cooked") },
      { food_id: "dal-cooked", amount_text: "1 bowl", ...catalogueDetails("dal-cooked") },
    ]);

    const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Flat plan", description: "Legacy layout.", draft: true, version: 1,
        food_items: [{ food_id: "bhat-cooked", amount: 175 }] }).expect(200);
    assert.equal(saved.body.data.plan.version, 2);
    assert.equal(saved.body.data.plan.days, undefined);

    await act(id, "dietitian", "submit", 2).expect(200);
    await act(id, "staff", "publish", 2).expect(200);

    const published = (await db.doc(`diet_plans/${id}`).get()).data()!;
    assert.equal(published.days, undefined);
    assert.deepEqual(published.food_items, saved.body.data.plan.food_items);
    assert.deepEqual(published.published.food_items, saved.body.data.plan.food_items);
    assert.equal(published.published.days, undefined);

    const incompatible = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Flat plan", description: "Legacy layout.", draft: true, version: 3,
        revision_reason: "Try a day-wise layout",
        days: fifteenDays() });
    assert.equal(incompatible.status, 400);
    assert.match(incompatible.body.error, /different meal layout/);
    const unchanged = (await db.doc(`diet_plans/${id}`).get()).data()!;
    assert.equal(unchanged.version, 2);
    assert.equal(unchanged.days, undefined);
    assert.deepEqual(unchanged.food_items, saved.body.data.plan.food_items);

    // A plan record written before day-wise support is served as-is.
    await db.doc("diet_plans/pre-days-plan").set({
      client_id: "client", title: "Stored legacy plan", description: "No migration required.",
      status: "published", version: 1, food_items: saved.body.data.plan.food_items,
      published: { title: "Stored legacy plan", description: "No migration required.",
        status: "published", version: 1, dietitian_name: "Dietitian",
        food_items: saved.body.data.plan.food_items },
      created_at: Timestamp.fromMillis(Date.now() - 900_000),
    });
    const legacyView = await request(api).get("/diet-plans/pre-days-plan").set(bearer("client")).expect(200);
    assert.equal(legacyView.body.data.diet_plan.title, "Stored legacy plan");
    assert.equal(legacyView.body.data.diet_plan.days, undefined);
    assert.deepEqual(legacyView.body.data.diet_plan.food_items, saved.body.data.plan.food_items);
    const legacyList = await request(api).get("/clients/client/diet-plans").set(bearer("dietitian")).expect(200);
    const storedLegacy = legacyList.body.data.plans.find((plan: { id: string }) => plan.id === "pre-days-plan");
    assert.equal(storedLegacy.days, undefined);
    assert.deepEqual(storedLegacy.food_items, saved.body.data.plan.food_items);
  });

  it("checks every food on every day against the current allergy list before submitting", async () => {
    const days = fifteenDays();
    days[7]!.meals[1]!.items.push({ food_id: "dudh-cow", amount_text: "1 glass" });
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Allergy plan", description: "Checks deep meals.", draft: true, days }).expect(201);
    const id = created.body.data.plan.id as string;

    await db.doc("client_intakes/client").update({ allergies: ["Dairy"] });
    const conflict = await act(id, "dietitian", "submit", 1);
    assert.equal(conflict.status, 400);
    assert.match(conflict.body.error, /Dudh \(cow's milk\)/);
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "draft");
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("version"), 1);

    await db.doc("client_intakes/client").update({ allergies: [] });
    await act(id, "dietitian", "submit", 1).expect(200);
    await act(id, "staff", "publish", 1).expect(200);
    const published = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert.deepEqual(published.body.data.diet_plan.days[7].meals[1].items[2],
      { food_id: "dudh-cow", amount_text: "1 glass", ...catalogueDetails("dudh-cow") });
  });

  it("validates revised meals against current intake and keeps earlier published versions unchanged", async () => {
    const safeDays = (): PlanDaySelection[] => Array.from({ length: 15 }, () => ({
      meals: [
        { title: "Breakfast", items: [{ food_id: "oatmeal-cooked-water", amount: 50 }] },
        { title: "Lunch", items: [
          { food_id: "bhat-cooked", amount: 150 },
          { food_id: "dal-cooked", amount_text: "1 bowl" },
        ] },
        { title: "Dinner", items: [{ food_id: "chiura-taichin", amount_text: "50â€“60 gms" }] },
      ],
    }));
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Safe plan", description: "Version one.", draft: true, days: safeDays() }).expect(201);
    const id = created.body.data.plan.id as string;
    await act(id, "dietitian", "submit", 1).expect(200);
    await act(id, "staff", "publish", 1).expect(200);
    const clientView = async () => (await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200))
      .body.data.diet_plan;
    const versionOneClient = await clientView();
    const versionOneHistory = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;

    await db.doc("client_intakes/client").update({
      allergies: ["Dairy"], restrictions: { dietary_restrictions: "Vegetarian" },
    });
    const revisedDays = safeDays();
    revisedDays[1]!.meals[1]!.items.push(
      { food_id: "dudh-cow", amount: 150 },
      { food_id: "rohu-raw", amount: 120 },
    );
    const revise = (version: number, days: PlanDaySelection[], extra: object = {}) =>
      request(api).patch(planPath(id)).set(bearer("dietitian")).send({
        title: "Safe plan", description: "Revision in progress.", draft: true, version, days, ...extra,
      });
    const draftV2 = (await revise(1, revisedDays, {
      revision_reason: "Client requested dietary changes",
    }).expect(200)).body.data.plan;
    assert.equal(draftV2.status, "draft");
    assert.equal(draftV2.version, 2);
    assert.deepEqual(await clientView(), versionOneClient);

    const blocked = await act(id, "dietitian", "submit", 2);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Day 2, Lunch - Dudh \(cow's milk\)\. Allergy conflict: milk\./);
    assert.match(blocked.body.error,
      /Day 2, Lunch - Rahu machha \(raw rohu\)\. Conflicts with the client's vegetarian diet\./);
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "draft");

    const acknowledgementReason = "Written reason for this revision";
    const acknowledgedDraft = (await revise(2, revisedDays, {
      food_acknowledgements: [
        { food_id: "dudh-cow", conflict: "allergy:milk", reason: acknowledgementReason },
        { food_id: "rohu-raw", conflict: "restriction:vegetarian", reason: "Temporary vegetarian exception" },
      ],
    }).expect(200)).body.data.plan;
    assert.equal(acknowledgedDraft.version, 2);
    const findItem = (plan: { days: { meals: { items: { food_id: string }[] }[] }[] },
      foodId: string) => plan.days[1]!.meals[1]!.items.find(item => item.food_id === foodId) as
      { acknowledgements?: { conflict: string; reason: string }[] };
    assert.deepEqual(findItem(acknowledgedDraft, "dudh-cow").acknowledgements,
      [{ conflict: "allergy:milk", reason: acknowledgementReason }]);
    assert.deepEqual(findItem(acknowledgedDraft, "rohu-raw").acknowledgements,
      [{ conflict: "restriction:vegetarian", reason: "Temporary vegetarian exception" }]);

    const savedLater = (await revise(2, revisedDays, {
      description: "Still editing later.",
    }).expect(200)).body.data.plan;
    assert.equal(savedLater.version, 2);
    assert.deepEqual(findItem(savedLater, "dudh-cow").acknowledgements,
      [{ conflict: "allergy:milk", reason: acknowledgementReason }]);

    await db.doc("client_intakes/client").update({ restrictions: { dietary_restrictions: "Vegan" } });
    const veganBlocked = await act(id, "dietitian", "submit", 2);
    assert.equal(veganBlocked.status, 400);
    assert.match(veganBlocked.body.error,
      /Day 2, Lunch - Dudh \(cow's milk\)\. Conflicts with the client's vegan diet\./);
    assert.match(veganBlocked.body.error,
      /Day 2, Lunch - Rahu machha \(raw rohu\)\. Conflicts with the client's vegan diet\./);

    const veganDraft = (await revise(2, revisedDays, {
      food_acknowledgements: [
        { food_id: "dudh-cow", conflict: "restriction:vegan", reason: "Vegan exception documented" },
        { food_id: "rohu-raw", conflict: "restriction:vegan", reason: "Vegan exception documented" },
      ],
    }).expect(200)).body.data.plan;
    assert.equal(veganDraft.version, 2);
    assert.deepEqual(findItem(veganDraft, "dudh-cow").acknowledgements, [
      { conflict: "allergy:milk", reason: acknowledgementReason },
      { conflict: "restriction:vegan", reason: "Vegan exception documented" },
    ]);

    const submitted = (await act(id, "dietitian", "submit", 2).expect(200)).body.data.plan;
    assert.equal(submitted.status, "submitted");
    assert.equal(submitted.version, 2);
    assert.deepEqual(await clientView(), versionOneClient);

    await db.doc("client_intakes/client").update({ allergies: ["Dairy", "Fish"] });
    const publishBlocked = await act(id, "staff", "publish", 2);
    assert.equal(publishBlocked.status, 400);
    assert.match(publishBlocked.body.error,
      /Day 2, Lunch - Rahu machha \(raw rohu\)\. Allergy conflict: fish\./);
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "submitted");

    await db.doc("client_intakes/client").update({ allergies: ["Dairy"] });
    const published = (await act(id, "staff", "publish", 2).expect(200)).body.data.plan;
    assert.equal(published.status, "published");
    assert.equal(published.version, 2);

    const stored = (await db.doc(`diet_plans/${id}`).get()).data()!;
    assert.equal(stored.published.version, 2);
    assert.equal(stored.published_revision, true);
    assert(!JSON.stringify(stored.published).includes("acknowledgements"));
    assert(!JSON.stringify(stored.published).includes(acknowledgementReason));
    assert.deepEqual((await db.doc(`diet_plans/${id}/versions/1`).get()).data(), versionOneHistory);

    const updated = await clientView();
    assert.equal(updated.version, 2);
    assert(!JSON.stringify(updated).includes("acknowledgements"));
    assert(!JSON.stringify(updated).includes(acknowledgementReason));
    assert(!JSON.stringify(updated).includes("Vegan exception documented"));
  });

  it("revises an approved day-wise plan but still waits on an approved plan with no content", async () => {
    const days = [{ meals: [{ title: "Breakfast", items: [
      { food_id: "chiura-taichin", amount_text: "50–60 gms" },
    ] }] }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Approved plan", description: "Revise me.", draft: true, days }).expect(201);
    const id = created.body.data.plan.id as string;
    await act(id, "dietitian", "submit", 1).expect(200);
    // Approved under the earlier two-step workflow.
    await db.doc(`diet_plans/${id}`).update({ status: "approved" });

    const revisedDays = [{ meals: [{ title: "Breakfast", note: "Soaked overnight", items: [
      { food_id: "chiura-taichin", amount_text: "60–70 gms" },
      { food_id: "dudh-cow", amount: 150 },
    ] }] }];
    const revised = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Approved plan", description: "Revise me.", draft: true, version: 1,
        revision_reason: "Add milk to breakfast",
        days: revisedDays }).expect(200);
    assert.equal(revised.body.data.plan.status, "draft");
    assert.equal(revised.body.data.plan.version, 2);
    assert.deepEqual(revised.body.data.plan.days, [{ meals: [{
      title: "Breakfast", note: "Soaked overnight", items: [
        { food_id: "chiura-taichin", amount_text: "60–70 gms", ...catalogueDetails("chiura-taichin") },
        { food_id: "dudh-cow", amount: 150, ...catalogueDetails("dudh-cow") },
      ],
    }] }]);
    const approvedVersion = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;
    assert.deepEqual(approvedVersion.days, created.body.data.plan.days);
    const revisedVersion = (await db.doc(`diet_plans/${id}/versions/2`).get()).data()!;
    assert.equal(revisedVersion.status, "draft");
    assert.deepEqual(revisedVersion.days, revised.body.data.plan.days);

    // A pre-existing approved notes-only plan must keep its review state.
    const emptyId = "approved-legacy-plan";
    await db.doc(`diet_plans/${emptyId}`).set({
      client_id: "client", assigned_by_id: "dietitian", title: "Empty plan",
      description: "No content yet.", status: "approved", version: 1,
    });
    const blocked = await request(api).patch(planPath(emptyId)).set(bearer("dietitian"))
      .send({ title: "Empty plan", description: "No content yet.", draft: true, version: 1, days });
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Wait for the current plan decision/);
  });

  it("stores custom foods with numeric and text quantities without leaking an amount", async () => {
    const details = { name: "Custom smoothie", standard_portion_size: 200, standard_portion_unit: "ml",
      calories_kcal: 150, protein_g: 7, carbohydrates_g: 12, fat_g: 5, allergen_tags: ["Milk", "milk"] };
    const food = (await request(api).post("/food-catalogue/custom").set(bearer("dietitian"))
      .send(details).expect(201)).body.data.food;
    assert.deepEqual(food.allergen_tags, ["milk"]);

    const days = [
      { meals: [{ title: "Breakfast", items: [{ food_id: food.id, amount: 175 }] }] },
      { meals: [{ title: "Snack", items: [{ food_id: food.id, amount_text: "1–2 tbsp" }] }] },
    ];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Custom food plan", description: "Both quantity modes.", draft: true, days }).expect(201);
    const id = created.body.data.plan.id as string;
    assert.deepEqual(created.body.data.plan.days, [
      { meals: [{ title: "Breakfast", items: [
        { food_id: food.id, amount: 175, ...planFoodDetails(food) },
      ] }] },
      { meals: [{ title: "Snack", items: [
        { food_id: food.id, amount_text: "1–2 tbsp", ...planFoodDetails(food) },
      ] }] },
    ]);
    assert(!("amount" in created.body.data.plan.days[1].meals[0].items[0]));

    await act(id, "dietitian", "submit", 1).expect(200);
    await act(id, "staff", "publish", 1).expect(200);
    const retrieved = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert.deepEqual(retrieved.body.data.diet_plan.days, created.body.data.plan.days);
    assert.equal(retrieved.body.data.diet_plan.days[0].meals[0].items[0].amount, 175);
    assert.equal(retrieved.body.data.diet_plan.days[1].meals[0].items[0].amount_text, "1–2 tbsp");
    assert(!("amount" in retrieved.body.data.diet_plan.days[1].meals[0].items[0]));
  });
});
