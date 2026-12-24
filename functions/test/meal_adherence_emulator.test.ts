import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { getAuth, Auth } from "firebase-admin/auth";
import { initializeApp, deleteApp, App } from "firebase-admin/app";
import { getFirestore, Firestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { FirestoreAccountService } from "../src/account_service";
import { daysSince, flagIntervals, weightOverdue } from "../src/client_flags";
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
const offsetMillis = nepalOffsetMinutes * 60_000;

const scheduledMeal = (title: string, time: string) => ({
  title,
  time,
  items: [{ food_id: title.toLowerCase(), name: title, amount: 1, unit: "serving" }],
});

const defaultPlanDays = () => [
  { day: 1, meals: [scheduledMeal("Breakfast", "08:00")] },
  {
    day: 2,
    meals: [
      scheduledMeal("Breakfast", "07:30"),
      scheduledMeal("Snack", "10:30"),
      scheduledMeal("Lunch", "13:00"),
      scheduledMeal("Dinner", "19:30"),
    ],
  },
  { day: 3, meals: [] },
  { day: 4, meals: [scheduledMeal("Breakfast", "08:00")] },
];

it("Given configurable client flags, when Nepal midnight passes, then the day count increases even before UTC midnight", () => {
  const midnight = Date.parse("2026-12-21T18:15:00Z");
  assert.equal(daysSince(midnight, midnight - 1), 1);
  assert.equal(daysSince(midnight - 1, midnight - 60000), 0);
  assert.deepEqual(flagIntervals({ meal_days: 1, inactive_days: 0, weight_days: 2.5 }),
    { meal_days: 1, inactive_days: 7, weight_days: 7 });
  assert.equal(weightOverdue(midnight, midnight - dayMillis, undefined, null, 2), false);
  assert.equal(weightOverdue(midnight, midnight - 2 * dayMillis, undefined, null, 2), true);
});

it("Given weekly weight flags, when the due time passes, then a weight logged on the due date clears the flag", () => {
  const first = Date.parse("2026-12-15T08:00:00+05:45");
  const schedule = { first_due_at: Timestamp.fromMillis(first), every_days: 7 };
  const next = first + 7 * dayMillis;
  assert.equal(weightOverdue(next - 1, first, "2026-12-15", schedule, 1), false);
  assert.equal(weightOverdue(next + 1, first, "2026-12-15", schedule, 1), true);
  assert.equal(weightOverdue(next + 1, first, "2026-12-22", schedule, 1), false);
});

suite("Meal adherence with Firestore transactions, rules and care-team access", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  let today = "";

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project });
    auth = getAuth(app);
    db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  after(async () => {
    await deleteApp(app);
  });

  beforeEach(async () => {
    const reset = await fetch(
      `http://${authHost}/emulator/v1/projects/${project}/accounts`,
      { method: "DELETE" },
    );
    assert.ok(reset.ok, `Could not clear Auth emulator: ${reset.status}`);
    await resetFirestoreEmulator(dbHost!, project);
    tokens = {};
    const users: [string, UserRole][] = [
      ["ceo", "admin"],
      ["staff", "staff"],
      ["dietitian", "dietitian"],
      ["other-dietitian", "dietitian"],
      ["client", "client"],
      ["other-client", "client"],
    ];
    for (const [uid, role] of users) {
      await auth.createUser({
        uid,
        email: uid + "@fitnep.test",
        password: "Password!123",
        emailVerified: true,
      });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
          age: 21,
          privacy_policy_accepted: true,
          privacy_policy_version: privacyPolicyVersion,
        });
      }
      const signedIn = await fetch(
        "http://" + authHost +
          "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo",
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            email: uid + "@fitnep.test",
            password: "Password!123",
            returnSecureToken: true,
          }),
        },
      );
      tokens[uid] = ((await signedIn.json()) as { idToken: string }).idToken;
    }
    await activatePackage("client");
    await activatePackage("other-client");
    await assignClient("client", "dietitian", ["staff"]);
    today = nepalCalendarDate(Date.now());
  });

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });

  const denied = (
    response: { status: number; body: { code?: string } },
    code = "permission-denied",
  ) => {
    assert.equal(response.status, 403);
    assert.equal(response.body.code, code);
  };

  const todayStartMillis = () => Date.parse(today) - offsetMillis;
  const dateAt = (days: number) =>
    new Date(Date.parse(today) + days * dayMillis).toISOString().slice(0, 10);

  it("Given assigned clients, when staff reload flags after logging or access changes, then each visible unresolved flag appears once", async () => {
    const flags = async () => (await request(api).get("/staff/client-flags").set(bearer("staff"))
      .expect(200)).body.data.clients;
    await request(api).get("/staff/client-flags").set(bearer("client")).expect(403);
    await setSharing({ share_meal_adherence: true, share_nutrition_records: true,
      share_activity_data: true, share_support_chat: true });
    const old = Timestamp.fromMillis(Date.now() - 10 * dayMillis);
    await db.doc("users/client").update({ created_at: old, last_activity_at: old });
    await db.doc("settings/client_flags").set({ inactive_days: 10, meal_days: 2 });
    const initial = await flags();
    assert.equal(initial.length, 1);
    assert.deepEqual(await flags(), initial);
    assert.equal(initial[0].days_inactive, 10);
    assert.equal(initial[0].missing_meals, true);
    assert.equal(initial[0].overdue_weight, true);
    assert.equal(initial[0].can_chat, true);
    await assignClient("other-client", "dietitian", ["staff"]);
    await db.doc("privacy_preferences/other-client").set({ share_activity_data: true });
    await db.doc("users/other-client").update({ last_activity_at: Timestamp.fromMillis(Date.now() - 14 * dayMillis) });
    assert.deepEqual((await flags()).map((row: { days_inactive: number }) => row.days_inactive), [14, 10]);
    await assignClient("other-client", "dietitian", []);
    await setSharing({ meal_adherence_excluded_member_ids: ["staff"], share_support_chat: false });
    assert.equal((await flags())[0].missing_meals, false);
    assert.equal((await flags())[0].can_chat, false);
    await setSharing({ meal_adherence_excluded_member_ids: [] });
    await db.doc(`client_meal_logs/client/days/${today}/plans/p:1`).set({
      client_id: "client", scheduled_date: today, statuses: { lunch: "logged" },
    });
    assert.equal((await flags())[0].missing_meals, false);
    await db.doc(`clients/client/weight_records/${today}`).set({ measurement_date: today, weight_kg: 60 });
    await db.doc("users/client").update({ last_activity_at: Timestamp.now() });
    assert.deepEqual(await flags(), []);
    await db.doc("users/client").update({ last_activity_at: old });
    await assignClient("client", "dietitian", []);
    assert.deepEqual(await flags(), []);
  });

  async function activatePackage(clientId: string) {
    await db
      .collection("customer_purchases")
      .doc(clientId)
      .collection("purchases")
      .doc("active-package")
      .set({
        is_active: true,
        purchased_at: Timestamp.fromMillis(Date.now() - 86_400_000),
        expires_at: Timestamp.fromMillis(Date.now() + 86_400_000),
      });
  }

  async function assignClient(
    clientId: string,
    dietitianId: string | null,
    staffIds: string[],
  ) {
    await request(api)
      .put(`/admin/clients/${clientId}/assignment`)
      .set(bearer("ceo"))
      .send({ dietitian_id: dietitianId, staff_ids: staffIds })
      .expect(200);
  }

  async function setSharing(fields: Record<string, unknown>) {
    await request(api)
      .patch("/privacy/preferences")
      .set(bearer("client"))
      .send(fields)
      .expect(200);
  }

  async function seedOnboarding(clientId: string, completedAt: number) {
    await db.doc(`client_intakes/${clientId}`).set(
      {
        client_id: clientId,
        version: 1,
        status: "submitted",
        submitted_at: Timestamp.fromMillis(completedAt - 1_800_000),
      },
      { merge: true },
    );
    await db.doc(`consultations/attended-${clientId}`).set({
      client_id: clientId,
      status: "completed",
      completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(completedAt - 900_000),
      completed_at: Timestamp.fromMillis(completedAt),
    });
  }

  async function publishPlan({
    planId = "plan-1",
    version = 1,
    title = "Adherence plan",
    publishedAt,
    days,
    clientId = "client",
  }: {
    planId?: string;
    version?: number;
    title?: string;
    publishedAt: number;
    days: unknown[];
    clientId?: string;
  }) {
    const document = db.doc(`diet_plans/${planId}`);
    const data = {
      client_id: clientId,
      status: "published",
      version,
      title,
      created_at: Timestamp.fromMillis(publishedAt - dayMillis),
      published_at: Timestamp.fromMillis(publishedAt),
      days,
    };
    await document.set(data);
    await document
      .collection("versions")
      .doc(String(version))
      .set({ ...data, plan_id: planId });
  }

  function writeMeal(
    fields: Record<string, unknown>,
    {
      uid = "client",
      planId = "plan-1",
      planVersion = 1,
      date = today,
    }: { uid?: string; planId?: string; planVersion?: number; date?: string } = {},
  ) {
    return request(api)
      .put("/clients/client/daily-meals")
      .set(bearer(uid))
      .send({
        plan_id: planId,
        plan_version: planVersion,
        scheduled_date: date,
        ...fields,
      });
  }

  const getClientMeals = (date?: string) => {
    const call = request(api).get("/clients/client/daily-meals").set(bearer("client"));
    return date ? call.query({ date }) : call;
  };

  const getDietitianMeals = (date?: string, uid = "dietitian") => {
    const call = request(api)
      .get("/dietitian/assigned-clients/client/meal-adherence")
      .set(bearer(uid));
    return date ? call.query({ date }) : call;
  };

  it("keeps client and dietitian adherence consistent, counts each meal once and handles pending or empty days", async () => {
    const todayStart = todayStartMillis();
    const yesterdayStart = todayStart - dayMillis;
    await seedOnboarding("client", yesterdayStart - 60_000);
    await publishPlan({ publishedAt: yesterdayStart, days: defaultPlanDays() });
    await setSharing({ share_meal_adherence: true, share_meal_photos: true });

    await writeMeal({
      meal_key: "meal-0",
      status: "logged",
      adherence_status: "followed",
      tracking_state: "logged",
      meal_name: "Breakfast",
      note: "   ",
      photo_url: null,
    }).expect(200);
    await writeMeal({
      meal_key: "meal-1",
      status: "skipped",
      adherence_status: "skipped",
      tracking_state: "logged",
      meal_name: "Snack",
      note: null,
      photo_url: null,
    }).expect(200);

    const partialClient = (await getClientMeals().expect(200)).body.data;
    assert.deepEqual(partialClient.adherence, {
      scheduled_meals: 4,
      reported_meals: 2,
      pending_meals: 2,
      earned_points: 100,
      eligible_points: 200,
      percentage: 50,
      is_complete: false,
    });
    const partialDietitian = (await getDietitianMeals().expect(200)).body.data;
    assert.deepEqual(partialDietitian.adherence, partialClient.adherence);
    assert.equal(partialDietitian.reported_meals, 2);
    assert.equal(partialDietitian.pending_meals, 2);
    const pendingMeal = partialDietitian.meals.find(
      (meal: { key: string }) => meal.key === "meal-2",
    );
    assert.equal(pendingMeal.tracking_state, "pending");
    assert.equal(pendingMeal.adherence_status, null);

    await writeMeal({
      meal_key: "meal-2",
      status: "logged",
      adherence_status: "partly_followed",
      tracking_state: "logged",
      meal_name: "Lunch",
      note: "  Ate half  ",
      photo_url: null,
    }).expect(200);
    await writeMeal({
      meal_key: "meal-3",
      status: "logged",
      adherence_status: "replaced",
      tracking_state: "logged",
      meal_name: "Dinner",
      note: "Dal and rice instead",
      photo_url: "https://example.com/dinner.jpg",
    }).expect(200);

    const completeClient = (await getClientMeals().expect(200)).body.data;
    assert.deepEqual(completeClient.adherence, {
      scheduled_meals: 4,
      reported_meals: 4,
      pending_meals: 0,
      earned_points: 200,
      eligible_points: 400,
      percentage: 50,
      is_complete: true,
    });
    const completeDietitian = (await getDietitianMeals().expect(200)).body.data;
    assert.deepEqual(completeDietitian.adherence, completeClient.adherence);
    assert.equal(completeDietitian.plan.id, "plan-1");
    assert.equal(completeDietitian.plan.version, 1);
    assert.equal(completeDietitian.plan.title, "Adherence plan");
    assert.equal(completeDietitian.day, 2);
    assert.deepEqual(
      completeDietitian.meals.map((meal: Record<string, unknown>) => [
        meal.key,
        meal.name,
        meal.scheduled_time,
        meal.plan_version,
        meal.tracking_state,
        meal.adherence_status,
      ]),
      [
        ["meal-0", "Breakfast", "07:30", 1, "logged", "followed"],
        ["meal-1", "Snack", "10:30", 1, "logged", "skipped"],
        ["meal-2", "Lunch", "13:00", 1, "logged", "partly_followed"],
        ["meal-3", "Dinner", "19:30", 1, "logged", "replaced"],
      ],
    );
    assert.equal(completeDietitian.meals[0].note, null);
    assert.equal(completeDietitian.meals[0].photo_url, null);
    assert.equal(completeDietitian.meals[2].note, "Ate half");
    assert.equal(completeDietitian.meals[2].photo_url, null);
    assert.equal(completeDietitian.meals[3].note, "Dal and rice instead");
    assert.equal(completeDietitian.meals[3].photo_url, null);

    await writeMeal({
      meal_key: "meal-2",
      status: "logged",
      adherence_status: "followed",
      tracking_state: "logged",
      meal_name: "Lunch",
      note: "Ate full lunch",
      photo_url: null,
      edit: true,
    }).expect(200);
    const editedClient = (await getClientMeals().expect(200)).body.data;
    assert.equal(editedClient.adherence.earned_points, 250);
    assert.equal(editedClient.adherence.percentage, 62.5);
    const editedDietitian = (await getDietitianMeals().expect(200)).body.data;
    assert.deepEqual(editedDietitian.adherence, editedClient.adherence);
    const editedMeal = editedDietitian.meals.find(
      (meal: { key: string }) => meal.key === "meal-2",
    );
    assert.equal(editedMeal.adherence_status, "followed");
    assert.equal(editedMeal.note, "Ate full lunch");
    assert.equal(editedMeal.history.length, 1);
    assert.equal(editedMeal.history[0].previous_status, "partly_followed");
    assert.equal(editedMeal.history[0].updated_status, "followed");
    assert.equal(editedMeal.history[0].previous_note, "Ate half");
    assert.equal(editedMeal.history[0].updated_note, "Ate full lunch");
    assert.ok(!Number.isNaN(Date.parse(editedMeal.history[0].edited_at)));

    const duplicate = await writeMeal({
      meal_key: "meal-2",
      status: "logged",
      adherence_status: "followed",
      tracking_state: "logged",
      meal_name: "Lunch",
      note: "Duplicate attempt",
    }).expect(200);
    assert.equal(duplicate.body.data.already_recorded, true);
    const afterDuplicate = (await getDietitianMeals().expect(200)).body.data;
    assert.deepEqual(afterDuplicate.adherence, editedDietitian.adherence);
    const log = await db
      .doc(`client_meal_logs/client/days/${today}/plans/plan-1:1`)
      .get();
    assert.equal(Object.keys(log.get("records") as Record<string, unknown>).length, 4);
    assert.equal(log.get("statuses")["meal-2"], "logged");

    const tomorrow = dateAt(1);
    const emptyDietitian = (
      await getDietitianMeals(tomorrow).expect(200)
    ).body.data;
    assert.equal(emptyDietitian.plan.version, 1);
    assert.deepEqual(emptyDietitian.adherence, {
      scheduled_meals: 0,
      reported_meals: 0,
      pending_meals: 0,
      earned_points: 0,
      eligible_points: 0,
      percentage: 0,
      is_complete: false,
    });
    assert.deepEqual(emptyDietitian.meals, []);
    assert.equal(emptyDietitian.reported_meals, 0);
    assert.equal(emptyDietitian.pending_meals, 0);
    const emptyClient = (await getClientMeals(tomorrow).expect(200)).body.data;
    assert.equal(emptyClient.plan, null);
    assert.equal(emptyClient.scheduled_date, tomorrow);
  });

  it("enforces assignment, sharing consent, member exclusions and photo sharing", async () => {
    const todayStart = todayStartMillis();
    const yesterdayStart = todayStart - dayMillis;
    await seedOnboarding("client", yesterdayStart - 60_000);
    await publishPlan({ publishedAt: yesterdayStart, days: defaultPlanDays() });

    denied(await getDietitianMeals(), "meal-adherence-sharing-required");
    denied(await getDietitianMeals(undefined, "staff"), "meal-adherence-sharing-required");
    denied(await getDietitianMeals(undefined, "other-dietitian"));
    denied(await getDietitianMeals(undefined, "ceo"));
    denied(await getDietitianMeals(undefined, "client"));
    denied(await getDietitianMeals(undefined, "other-client"));

    await setSharing({ share_meal_adherence: true, share_meal_photos: false });
    await writeMeal({
      meal_key: "meal-0",
      status: "logged",
      adherence_status: "followed",
      tracking_state: "logged",
      meal_name: "Breakfast",
      note: "Client note",
      photo_url: "https://example.com/photo.jpg",
    }).expect(200);
    await writeMeal({
      meal_key: "meal-0",
      status: "logged",
      adherence_status: "followed",
      tracking_state: "logged",
      meal_name: "Breakfast",
      note: "Edited note",
      photo_url: "https://example.com/photo2.jpg",
      edit: true,
    }).expect(200);

    const dietitianRead = (await getDietitianMeals().expect(200)).body.data;
    const meal0 = dietitianRead.meals.find(
      (meal: { key: string }) => meal.key === "meal-0",
    );
    assert.equal(meal0.note, "Edited note");
    assert.equal(meal0.photo_url, null);
    assert.equal(meal0.history.length, 1);
    assert.equal(meal0.history[0].previous_photo_url, null);
    assert.equal(meal0.history[0].updated_photo_url, null);
    await getDietitianMeals(undefined, "staff").expect(200);
    denied(await getDietitianMeals(undefined, "other-dietitian"));
    denied(await getDietitianMeals(undefined, "ceo"));
    denied(await getDietitianMeals(undefined, "client"));

    await setSharing({ share_meal_photos: true });
    const withPhoto = (await getDietitianMeals().expect(200)).body.data;
    const photoMeal = withPhoto.meals.find(
      (meal: { key: string }) => meal.key === "meal-0",
    );
    assert.equal(photoMeal.photo_url, null);
    assert.equal(photoMeal.history[0].updated_photo_url, null);

    await setSharing({ meal_adherence_excluded_member_ids: ["staff"] });
    denied(await getDietitianMeals(undefined, "staff"));
    await getDietitianMeals().expect(200);
    await setSharing({ meal_adherence_excluded_member_ids: ["dietitian"] });
    denied(await getDietitianMeals());
    await getDietitianMeals(undefined, "staff").expect(200);
    await setSharing({ meal_adherence_excluded_member_ids: [] });

    await setSharing({ share_meal_adherence: false });
    denied(await getDietitianMeals(), "meal-adherence-sharing-required");
    denied(await getDietitianMeals(undefined, "staff"), "meal-adherence-sharing-required");
    await setSharing({ share_meal_adherence: true });

    await assignClient("client", "other-dietitian", []);
    denied(await getDietitianMeals());
    denied(await getDietitianMeals(undefined, "staff"));
    await getDietitianMeals(undefined, "other-dietitian").expect(200);
    await assignClient("client", null, []);
    denied(await getDietitianMeals(undefined, "other-dietitian"));
  });

  it("preserves historical plan versions, closes expired edits and edits legacy status records safely", async context => {
    const todayStart = todayStartMillis();
    const yesterdayStart = todayStart - dayMillis;
    const yesterday = dateAt(-1);
    await seedOnboarding("client", yesterdayStart - 60_000);
    await publishPlan({
      version: 1,
      title: "Original plan",
      publishedAt: yesterdayStart,
      days: [
        {
          day: 1,
          meals: [
            scheduledMeal("Breakfast", "08:00"),
            scheduledMeal("Lunch", "13:00"),
          ],
        },
        {
          day: 2,
          meals: [
            scheduledMeal("Breakfast", "07:30"),
            scheduledMeal("Dinner", "19:00"),
          ],
        },
        { day: 3, meals: [] },
      ],
    });
    await setSharing({ share_meal_adherence: true });

    const yesterdayClock = context.mock.method(
      Date,
      "now",
      () => yesterdayStart + 10 * 3_600_000,
    );
    try {
      await writeMeal(
        {
          meal_key: "meal-0",
          status: "logged",
          adherence_status: "partly_followed",
          tracking_state: "logged",
          meal_name: "Breakfast",
          note: "Followed old version",
          local_date: yesterday,
          timezone: "Asia/Kathmandu",
        },
        { date: yesterday, planVersion: 1 },
      ).expect(200);
    } finally {
      yesterdayClock.mock.restore();
    }

    await publishPlan({
      version: 2,
      title: "Revised plan",
      publishedAt: Date.now(),
      days: [
        { day: 1, meals: [scheduledMeal("Lunch", "12:30")] },
        { day: 2, meals: [scheduledMeal("Breakfast", "07:00")] },
      ],
    });

    const historicalClient = (
      await getClientMeals(yesterday).expect(200)
    ).body.data;
    assert.equal(historicalClient.plan.version, 1);
    assert.equal(historicalClient.records["meal-0"].plan_version, 1);
    assert.equal(historicalClient.records["meal-0"].note, "Followed old version");
    assert.equal(historicalClient.adherence.reported_meals, 1);
    assert.equal(historicalClient.adherence.percentage, 50);

    const historicalDietitian = (
      await getDietitianMeals(yesterday).expect(200)
    ).body.data;
    assert.equal(historicalDietitian.plan.id, "plan-1");
    assert.equal(historicalDietitian.plan.version, 1);
    assert.equal(historicalDietitian.plan.title, "Original plan");
    assert.equal(historicalDietitian.adherence.reported_meals, 1);
    assert.equal(historicalDietitian.adherence.pending_meals, 1);
    assert.equal(historicalDietitian.adherence.percentage, 50);
    const reportedMeal = historicalDietitian.meals.find(
      (meal: { key: string }) => meal.key === "meal-0",
    );
    assert.equal(reportedMeal.plan_version, 1);
    assert.equal(reportedMeal.plan_id, "plan-1");
    assert.equal(reportedMeal.note, "Followed old version");
    assert.equal(
      historicalDietitian.meals.find(
        (meal: { key: string }) => meal.key === "meal-1",
      ).tracking_state,
      "pending",
    );

    const currentDietitian = (await getDietitianMeals().expect(200)).body.data;
    assert.equal(currentDietitian.plan.version, 2);
    assert.equal(currentDietitian.plan.title, "Revised plan");
    assert.equal(currentDietitian.meals.length, 1);
    assert.equal(currentDietitian.meals[0].plan_version, 2);

    const expired = await writeMeal(
      {
        meal_key: "meal-0",
        status: "logged",
        adherence_status: "followed",
        tracking_state: "logged",
        meal_name: "Breakfast",
        note: "Too late",
        edit: true,
      },
      { date: yesterday, planVersion: 1 },
    );
    assert.equal(expired.status, 400);
    assert.match(expired.body.error, /edit window.*closed/i);
    const unchanged = (await getDietitianMeals(yesterday).expect(200)).body.data;
    assert.equal(
      unchanged.meals.find((meal: { key: string }) => meal.key === "meal-0")
        .adherence_status,
      "partly_followed",
    );

    await db
      .doc(`client_meal_logs/client/days/${today}/plans/plan-1:2`)
      .set({
        client_id: "client",
        plan_id: "plan-1",
        plan_version: 2,
        scheduled_date: today,
        statuses: { "meal-0": "logged" },
      });
    const beforeLegacy = (await getDietitianMeals().expect(200)).body.data;
    assert.equal(beforeLegacy.adherence.reported_meals, 1);
    assert.equal(beforeLegacy.adherence.percentage, 100);
    assert.equal(beforeLegacy.meals[0].tracking_state, "logged");
    assert.equal(beforeLegacy.meals[0].adherence_status, "followed");

    await writeMeal(
      {
        meal_key: "meal-0",
        status: "logged",
        adherence_status: "partly_followed",
        tracking_state: "logged",
        meal_name: "Lunch",
        note: "Legacy edit",
        photo_url: "https://example.com/legacy.jpg",
        edit: true,
      },
      { planVersion: 2 },
    ).expect(200);

    const afterLegacy = (await getDietitianMeals().expect(200)).body.data;
    assert.equal(afterLegacy.adherence.percentage, 50);
    const legacyMeal = afterLegacy.meals[0];
    assert.equal(legacyMeal.plan_version, 2);
    assert.equal(legacyMeal.adherence_status, "partly_followed");
    assert.equal(legacyMeal.note, "Legacy edit");
    assert.equal(legacyMeal.photo_url, null);
    assert.equal(legacyMeal.history.length, 1);
    assert.equal(legacyMeal.history[0].previous_status, "followed");
    assert.equal(legacyMeal.history[0].updated_status, "partly_followed");
    assert.equal(legacyMeal.history[0].previous_note, null);
    assert.equal(legacyMeal.history[0].updated_note, "Legacy edit");
  });

  it("denies direct Firestore access to meal logs, privacy preferences and assignments for every role", async () => {
    const todayStart = todayStartMillis();
    await seedOnboarding("client", todayStart - dayMillis - 60_000);
    await publishPlan({ publishedAt: todayStart - dayMillis, days: defaultPlanDays() });
    const base = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/`;
    const paths = [
      `client_meal_logs/client/days/${today}/plans/plan-1:1`,
      "privacy_preferences/client",
      "client_assignments/client",
    ];
    for (const uid of ["client", "dietitian", "staff", "ceo", "other-client"]) {
      for (const path of paths) {
        assert.equal(
          (await fetch(base + path, { headers: bearer(uid) })).status,
          403,
          `${uid} read ${path}`,
        );
        assert.equal(
          (
            await fetch(base + path, {
              method: "PATCH",
              headers: { ...bearer(uid), "Content-Type": "application/json" },
              body: JSON.stringify({
                fields: { share_meal_adherence: { booleanValue: true } },
              }),
            })
          ).status,
          403,
          `${uid} write ${path}`,
        );
      }
    }
  });
});
