import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { after, before, describe, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { createFitnepDependencies } from "../src/api_factory";
import { recordedIntakeStatus } from "../src/client_intake_service";
import { publishedDietPlanFields } from "../src/client_onboarding_progress";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";

it("requires evidence of intake submission and preserves legacy intake metadata", () => {
  const at = "2025-01-01T00:00:00Z";
  assert.equal(recordedIntakeStatus("sita", undefined), null);
  assert.equal(recordedIntakeStatus("sita", { status: "draft", submitted_at: at }), null);
  assert.equal(recordedIntakeStatus("sita", { status: "submitted" }), null);
  assert.equal(recordedIntakeStatus("sita", { status: "submitted", submitted_at: "2099-01-01T00:00:00Z" }), null);
  assert.equal(recordedIntakeStatus("sita", { status: "submitted", version: 0, submitted_at: at }), null);
  assert.equal(recordedIntakeStatus("sita", { status: "reviewed", client_id: "other", submitted_at: at }), null);
  assert.equal(recordedIntakeStatus("sita", { status: "reviewed", version: 2, submitted_at: at }), "reviewed");
  assert.equal(recordedIntakeStatus("sita", { submitted_at: at, review_action: "clarification_requested" }), "information_requested");
  assert.equal(recordedIntakeStatus("sita", { version: 1, submitted_at: at }), "submitted");
});

it("checks the date of the published snapshot, even when the current version is a draft", () => {
  const completed = Date.parse("2025-01-01T12:00:00Z");
  const legacy = { title: "Older plan", created_at: "2025-01-01T16:00:00Z" };
  assert.equal(publishedDietPlanFields(legacy, null), null);
  assert.equal(publishedDietPlanFields(legacy, completed), legacy);
  assert.equal(publishedDietPlanFields({ ...legacy, status: "published", published_at: "2025-01-01T08:00:00Z" }, completed), null);
  const published = { ...legacy, status: "published" };
  assert.equal(publishedDietPlanFields({ status: "draft", published }, completed), published);
  assert.equal(publishedDietPlanFields({ status: "draft", published: legacy }, completed), null);
  assert.equal(publishedDietPlanFields({ status: "draft", published: { ...legacy, status: "draft" } }, completed), null);
});

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const password = "FitNEP-emulator-test-123!";

(authHost && firestoreHost ? describe : describe.skip)("Six-stage onboarding across real Auth and Firestore", () => {
  const app = () => initializeApp({ projectId: project }, "onboarding-journey");
  let firebase: ReturnType<typeof app>, auth: Auth, db: Firestore;
  let api: ReturnType<typeof request>;
  const runId = randomUUID().slice(0, 8);
  const email = (name: string) => `${name}-${runId}@journey.fitnep.test`;
  const uid = (name: string) => `journey-${name}-${runId}`;
  const tokens: Record<string, string> = {};
  const bearer = (name: string) => ({ Authorization: "Bearer " + tokens[name] });
  const authRequest = (operation: string, body: object) =>
    fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:${operation}?key=demo`, {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
    });

  before(async () => {
    for (const host of [authHost, firestoreHost]) assert.match(host!, /^(localhost|127\.0\.0\.1):\d+$/);
    firebase = app();
    auth = getAuth(firebase);
    db = getFirestore(firebase);
    const dependencies = createFitnepDependencies(auth, db);
    api = request(createNotificationApp({ ...dependencies, manualVerificationEnabled: true }));
    const login = async (name: string) => {
      const response = await authRequest("signInWithPassword", {
        email: email(name), password, returnSecureToken: true,
      });
      assert.equal(response.status, 200);
      tokens[name] = (await response.json() as { idToken: string }).idToken;
      return api.get("/session").set(bearer(name)).expect(200);
    };

    const identity = await authRequest("signUp", {
      email: email("sita"), password, returnSecureToken: true,
    });
    assert.equal(identity.status, 200);
    const { localId } = await identity.json() as { localId: string };
    await auth.updateUser(localId, { emailVerified: true, displayName: "Sita" });
    await login("sita");
    for (const role of ["admin", "staff", "dietitian", "unassigned"] as const) {
      const id = uid(role);
      await auth.createUser({ uid: id, email: email(role), password, emailVerified: true });
      await auth.setCustomUserClaims(id, { role: role === "unassigned" ? "dietitian" : role });
      await dependencies.accounts.provision(await auth.getUser(id));
      await login(role);
    }
    await new FirestorePrivacyAcceptanceStore(db).recordForClient(localId, {
      age: 26, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    await db.doc("package_catalog/journey-basic").set({
      name: "Journey Basic", price_npr: 2000, duration_days: 30, features: ["Nutrition plan"], active: true,
    });
    await db.doc("food_catalog/journey-rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] });
  });
  after(() => firebase && deleteApp(firebase));

  it("keeps all roles in sync through payment, intake, consultation and both publishing workflows", async () => {
    const client = (await auth.getUserByEmail(email("sita"))).uid;
    const base = `/clients/${client}`;
    const plansPath = `${base}/diet-plans`;
    const consultationPath = `${base}/consultations`;
    const ownProgress = async () => (await api.get("/onboarding/me").set(bearer("sita")).expect(200)).body.data.onboarding;
    const check = async (states: string[], step: string, assigned = false) => {
      const own = await ownProgress();
      assert.deepEqual(own.steps.map((entry: { state: string }) => entry.state), states);
      assert.equal(own.current_step, step);
      assert.equal(own.completed_count, states.filter(state => state === "completed").length);
      if (!assigned) return;
      const dietitian = await api.get(`${base}/onboarding`).set(bearer("dietitian")).expect(200);
      const admin = await api.get(`/admin/clients/${client}`).set(bearer("admin")).expect(200);
      const list = await api.get("/clients/assigned").set(bearer("dietitian")).query({ search: "Sita" }).expect(200);
      assert.deepEqual(dietitian.body.data.onboarding, own);
      assert.deepEqual(admin.body.data.client.onboardingProgress, own);
      assert.equal(list.body.data.clients[0].onboarding.completed_count, own.completed_count);
      assert.equal(list.body.data.clients[0].onboarding.current_step, own.current_step);
    };
    const visiblePlans = async () => (await api.get(plansPath).set(bearer("sita")).expect(200)).body.data.plans;
    const draft = (answers: object, revision = 0) => ({
      expected_client_id: client, expected_version: 0, expected_draft_revision: revision,
      guardian_consent_confirmed: false, answers,
    });
    const legacyPlan = uid("premature-plan");
    const beforeIntake = ["completed", "completed", "completed", "not_started", "not_started", "locked"];
    const answers = {
      height_cm: "175", weight_kg: "70", fitness_goals: "Improve my nutrition",
      medical_history: "None", medications: "None", diabetes: "No",
      allergies: "None", dietary_restrictions: "None", food_preferences: "Rice",
    };
    await check(["completed", "not_started", "not_started", "not_started", "not_started", "locked"], "package");
    await api.patch("/profile/me").set(bearer("sita")).send({
      expected_client_id: client, date_of_birth: "1995-01-01", guardian_consent_confirmed: false,
    }).expect(200);
    await api.patch("/privacy/preferences").set(bearer("sita")).send({ share_nutrition_records: true }).expect(200);
    const selection = await api.post("/memberships").set(bearer("sita"))
      .send({ package_id: "journey-basic", request_id: "journey-package-0001" }).expect(200);
    await check(["completed", "completed", "in_progress", "not_started", "not_started", "locked"], "payment");
    const start = (revision: number) => ({ ...draft(answers, revision), request_id: "journey-intake-00001" });
    await api.post("/intakes/me/submit").set(bearer("sita")).send(start(0)).expect(409);
    const membershipId = selection.body.data.membership.id;
    await api.post(`/admin/memberships/${membershipId}/verify-payment`).set(bearer("sita")).send({ reference: "DEMO" }).expect(403);
    await api.post(`/admin/memberships/${membershipId}/verify-payment`).set(bearer("admin")).send({ reference: "DEMO" }).expect(200);
    await api.put(`/admin/clients/${client}/assignment`).set(bearer("admin"))
      .send({ dietitian_id: uid("dietitian"), staff_ids: [uid("staff"), uid("admin")] }).expect(200);
    await db.doc(`diet_plans/${legacyPlan}`).set({
      client_id: client, title: "Old sample plan", description: "Premature publication",
      status: "published", version: 1, created_at: Timestamp.fromMillis(Date.now() - 60_000),
    });
    await db.doc(`consultations/${uid("stale-consultation")}`).set({
      client_id: client, status: "completed", completed_by: uid("dietitian"),
      dietitian_id: uid("dietitian"), created_by: uid("dietitian"),
      created_at: Timestamp.fromMillis(Date.now() - 50_000),
      updated_at: Timestamp.fromMillis(Date.now() - 30_000),
      scheduled_at: Timestamp.fromMillis(Date.now() - 45_000),
      completed_at: Timestamp.fromMillis(Date.now() - 30_000),
    });
    await check(beforeIntake, "intake", true);
    assert.deepEqual(await visiblePlans(), []);
    await api.get(`/diet-plans/${legacyPlan}`).set(bearer("sita")).expect(403);
    await api.get(`${base}/onboarding`).set(bearer("unassigned")).expect(403);

    const appointment = (at: number) => ({
      scheduled_at: new Date(at).toISOString(), mode: "video", duration_minutes: 30,
    });
    const schedule = (at: number) => api.post(consultationPath).set(bearer("dietitian")).send(appointment(at));
    const draftPayload = draft({ height_cm: "175" });
    await api.put("/intakes/me/draft").set(bearer("sita")).send(draftPayload).expect(200);
    const retriedDraft = await api.put("/intakes/me/draft").set(bearer("sita")).send(draftPayload).expect(200);
    assert.equal(retriedDraft.body.data.draft_revision, 1);
    await check(["completed", "completed", "completed", "in_progress", "not_started", "locked"], "intake", true);
    await schedule(Date.now() + 120_000).expect(409);

    const meal = { type: "early_morning", foods: [
      { name: "Oats", portion: "100 gms" }, { name: "Water", portion: "250 ml" },
      { name: "Banana", portion: "1–2 pieces" }, { name: "Seeds", portion: "1 tbsp" },
    ], notes: "Soak oats overnight" };
    const structured = await api.post(plansPath).set(bearer("dietitian")).send({
      title: "Sita's meal plan", description: "Fifteen days of meals", draft: true,
      days: Array.from({ length: 15 }, (_, index) => ({ day: index + 1, meals: [meal] })),
    }).expect(201);
    assert.deepEqual(structured.body.data.plan.days[0].meals[0], meal);
    const planId = structured.body.data.plan.id;
    const savedLegacy = { id: uid("approved-legacy"), revision: 1 };
    await db.doc(`diet_plans/${savedLegacy.id}`).set({
      client_id: client, assigned_by_id: uid("dietitian"), status: "approved",
      title: "Previously approved catalogue plan", description: "Saved before intake", revision: 1, version: 1,
    });
    const act = (plan: { id: string; revision: number; version?: number; days?: unknown }, role: string, action: string) =>
      api.patch(`${plansPath}/${plan.id}`).set(bearer(role)).send({
        action, ...(plan.days ? { version: plan.version } : { revision: plan.revision }),
      });
    const submitPlan = async (plan: Parameters<typeof act>[0]) =>
      (await act(plan, "dietitian", "submit").expect(200)).body.data.plan;
    const blockedSubmission = await act(structured.body.data.plan, "dietitian", "submit").expect(400);
    assert.match(blockedSubmission.body.error, /needs submitted allergy and dietary restriction records/);
    assert.equal((await db.doc(`diet_plans/${planId}`).get()).get("status"), "draft");
    await act(savedLegacy, "admin", "publish").expect(403);
    const blockedPublication = await act(savedLegacy, "staff", "publish").expect(400);
    assert.match(blockedPublication.body.error, /intake must be submitted and the consultation completed/);
    assert.equal((await db.doc(`diet_plans/${savedLegacy.id}`).get()).get("status"), "approved");
    assert.deepEqual(await visiblePlans(), []);

    const submitted = await api.post("/intakes/me/submit").set(bearer("sita")).send(start(1)).expect(200);
    assert.equal(submitted.body.data.version, 1);
    const retry = await api.post("/intakes/me/submit").set(bearer("sita")).send(start(1)).expect(200);
    assert.equal(retry.body.data.version, 1);
    assert.equal((await db.collection(`client_intakes/${client}/versions`).get()).size, 1);
    await check(["completed", "completed", "completed", "completed", "not_started", "locked"], "consultation", true);
    const reviewed = await submitPlan(structured.body.data.plan);
    await act(reviewed, "admin", "publish").expect(403);
    const pendingId = uid("pending-consultation");
    await db.doc(`consultations/${pendingId}`).set({
      ...(await db.doc(`consultations/${uid("stale-consultation")}`).get()).data(),
      status: "pending",
    });
    await api.patch(`/consultations/${pendingId}`).set(bearer("dietitian"))
      .send({ status: "completed" }).expect(409);
    await db.doc(`consultations/${pendingId}`).delete();
    const catalogue = (await api.post(plansPath).set(bearer("dietitian")).send({
      title: "Catalogue plan", description: "A legacy-compatible plan", draft: true,
      meal_days: Array.from({ length: 15 }, () => ({ meals: [{ food_ids: ["journey-rice"] }] })),
    }).expect(201)).body.data.plan;
    const catalogueReviewed = await submitPlan(catalogue);
    await api.post(`/diet-plans/${catalogue.id}/versions/1/restore`).set(bearer("dietitian"))
      .send({ revision: catalogueReviewed.revision, action: "publish" }).expect(403);
    const scheduled = (await schedule(Date.now() + 120_000).expect(201)).body.data.consultation;
    const detail = `/consultations/${scheduled.id}`;
    const consultationInProgress = ["completed", "completed", "completed", "completed", "in_progress", "locked"];
    await check(consultationInProgress, "consultation", true);
    await api.patch(detail).set(bearer("dietitian")).send({ status: "completed" }).expect(409);
    await api.patch(detail).set(bearer("dietitian")).send(appointment(Date.now() + 180_000)).expect(200);
    await check(consultationInProgress, "consultation", true);
    await act(reviewed, "staff", "publish").expect(400);
    await act(catalogueReviewed, "staff", "publish").expect(400);
    await api.patch(detail).set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);
    await check(["completed", "completed", "completed", "completed", "not_started", "locked"], "consultation", true);
    await schedule(Date.now() - 1_000).expect(201).then(async ({ body }) => {
      await api.patch(`/consultations/${body.data.consultation.id}`).set(bearer("dietitian"))
        .send({ status: "completed" }).expect(200);
    });
    await schedule(Date.now() + 120_000).expect(201);
    await check(["completed", "completed", "completed", "completed", "completed", "in_progress"], "plan", true);
    assert.deepEqual(await visiblePlans(), []);
    await act(reviewed, "staff", "publish").expect(200);
    await act(catalogueReviewed, "staff", "publish").expect(200);
    await check(Array(6).fill("completed"), "plan", true);
    assert.deepEqual((await visiblePlans()).map((plan: { id: string }) => plan.id).sort(), [planId, catalogue.id].sort());
    await api.get(`/diet-plans/${planId}`).set(bearer("sita")).expect(200);
    await api.post("/intakes/me/submit").set(bearer("sita")).send({
      ...draft({ ...answers, weight_kg: "71" }),
      expected_version: 1, request_id: "journey-intake-00002",
    }).expect(200);
    await check(Array(6).fill("completed"), "plan", true);
    await api.get(`/diet-plans/${planId}`).set(bearer("sita")).expect(200);
  });
});
