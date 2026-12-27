import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { FieldValue, Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAuditWriter } from "../src/audit";
import { FirestoreAccountService } from "../src/account_service";
import { FirebaseAuthVerifier } from "../src/auth";
import { ClientIntakeService, intakeReviewOperationId } from "../src/client_intake_service";
import { createNotificationApp } from "../src/http_app";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";
import { reconcileAccountAuth } from "../src/account_auth_recovery";
import { PlanAuditContract, planEvents } from "../src/plan_audit_contract";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { FirestoreClientIntakeRepository } from "../src/firestore_client_intake_repository";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";
import { nepalCalendarDate } from "../src/nepal_time";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Day 3 recovery and Day 4 plan contracts", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService, audit: FirestoreAuditWriter;
  const actor = { uid: "admin", role: "admin" as const, roleRevision: 0, displayName: "Admin" };
  let now: number;
  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "day34-recovery");
    auth = getAuth(app); db = getFirestore(app); accounts = new FirestoreAccountService(db, auth); audit = new FirestoreAuditWriter(db);
  });
  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" });
    assert(reset.ok);
    await resetFirestoreEmulator(firestoreHost!);
    for (const [uid, role] of [["admin", "admin"], ["staff", "staff"], ["client", "client"], ["other-client", "client"], ["dietitian", "dietitian"], ["replacement", "dietitian"]] as const) {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
    }
    now = Date.now() + 1000;
    await db.doc("client_assignments/client").set({ active: true, client_id: "client", dietitian_id: "dietitian", version: 1,
      assigned_at: new Date(now).toISOString(), assigned_by_id: "admin", team_member_ids: [] });
    await db.doc("client_intakes/client").set({
      client_id: "client", version: 1, status: "submitted", allergies: ["Private allergy"],
      submitted_at: Timestamp.fromMillis(now - 20_000),
    });
  });
  after(() => deleteApp(app));

  async function seedPublicationPrerequisites(clientId = "client") {
    await db.doc(`customer_purchases/${clientId}/purchases/active`).set({
      purchased_at: Timestamp.fromMillis(now - 86_400_000),
      expires_at: Timestamp.fromMillis(now + 86_400_000),
    });
    await db.doc(`consultations/attended-${clientId}`).set({
      client_id: clientId, status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(now - 16_000),
      completed_at: Timestamp.fromMillis(now - 8_000),
    });
  }

  async function enqueue() {
    let id = "";
    await db.runTransaction(async tx => {
      id = audit.appendWithEvent(tx, { actor, action: "client.assigned", targetType: "assignment", targetId: "client", clientId: "client",
        dietitianId: "dietitian", version: 1, outcome: "succeeded", operationId: "assign-v1", correlationId: "request-1" }, "client.assigned");
    });
    return id;
  }

  it("restart after commitment delivers assignment and available intake exactly once", async () => {
    const id = await enqueue();
    assert.equal((await db.collection("notifications").get()).size, 0);
    assert.equal(await new HostedWorkflowDelivery(db, () => now).drain(), 1);
    assert.equal((await db.collection("notifications").get()).size, 2);
    const immutable = (await db.doc(`workflow_outbox/${id}`).get()).data();
    await db.doc(`outbox_deliveries/${id}`).update({ state: "retry", next_attempt_at: Timestamp.fromMillis(now) });
    assert.equal(await new HostedWorkflowDelivery(db, () => now).drain(), 1);
    assert.equal((await db.collection("notifications").get()).size, 2);
    assert.equal((await db.collection("outbox_handler_receipts").get()).size, 1);
    assert.deepEqual((await db.doc(`workflow_outbox/${id}`).get()).data(), immutable);
    const previews = JSON.stringify((await db.collection("notifications").get()).docs.map(doc => doc.data()));
    assert(!previews.includes("Private allergy"));
  });

  it("a crashed lease is reclaimed, while the old team is never notified after reassignment", async () => {
    const id = await enqueue();
    await db.doc(`outbox_deliveries/${id}`).update({ state: "processing", lease_id: "crashed", next_attempt_at: Timestamp.fromMillis(now + 60_000) });
    assert.equal(await new HostedWorkflowDelivery(db, () => now).drain(), 0);
    await db.doc("client_assignments/client").update({ dietitian_id: "replacement", version: 2 });
    now += 60_001;
    assert.equal(await new HostedWorkflowDelivery(db, () => now).drain(), 1);
    assert.equal((await db.collection("notifications").get()).size, 0);
    assert.equal((await db.doc(`outbox_handler_receipts/${id}`).get()).get("result"), "superseded");
  });

  it("a failed transaction leaves no mutation, audit or delivery to fabricate success", async () => {
    await assert.rejects(db.runTransaction(async tx => {
      tx.create(db.doc("_day34_tests/rolled-back"), { decision: "accepted" });
      audit.appendWithEvent(tx, { actor, action: "client.assigned", targetType: "assignment", targetId: "client", clientId: "client",
        dietitianId: "dietitian", version: 1, outcome: "succeeded", operationId: "rolled-back", correlationId: "rollback" }, "client.assigned");
      throw new Error("Crash before commit");
    }));
    assert.equal((await db.doc("_day34_tests/rolled-back").get()).exists, false);
    assert.equal((await db.collection("workflow_outbox").get()).size, 0);
    assert.equal((await db.collection("audit_events").where("action", "==", "client.assigned").get()).size, 0);
  });

  it("external Auth failure retains a requested operation, then recovery completes once", async () => {
    await accounts.change(actor, "dietitian", { role: "staff" });
    const operations = await db.collection("account_auth_operations").get();
    assert.equal(operations.size, 1);
    const failing = { getUser: () => { throw new Error("Auth offline"); } } as unknown as Auth;
    assert.equal(await reconcileAccountAuth(failing, db), 0);
    assert.equal((await operations.docs[0]!.ref.get()).get("state"), "requested");
    assert.equal(await reconcileAccountAuth(auth, db), 1);
    assert.equal((await auth.getUser("dietitian")).customClaims?.role, "staff");
    assert.equal((await operations.docs[0]!.ref.get()).get("state"), "completed");
    assert.equal(await reconcileAccountAuth(auth, db), 0);
    assert.equal((await db.collection("audit_events").where("action", "==", "account.auth_synchronized").get()).size, 1);
  });

  it("all six trusted plan event fixtures retain actors, server times and versions without clinical data", async () => {
    const contract = new PlanAuditContract(db);
    const statuses = ["draft", "submitted", "returned", "approved", "published", "draft"];
    for (const [index, event] of planEvents.entries()) {
      const version = event === "revised" ? 2 : 1;
      const operationId = `plan-${event}`;
      await db.doc(`diet_plans/plan-1/versions/${version}`).set({ plan_id: "plan-1", client_id: "client", dietitian_id: "dietitian",
        version, status: statuses[index], last_event: event, last_actor_id: actor.uid, operation_id: operationId, meals: "Private plan content" });
      const append = () => db.runTransaction(tx => contract.append(tx, actor, { planId: "plan-1", version, event, operationId, correlationId: operationId }));
      await append(); await append();
    }
    const events = await db.collection("audit_events").where("target_type", "==", "plan").get();
    assert.equal(events.size, 6);
    assert.deepEqual(events.docs.map(doc => doc.get("action")).sort(), planEvents.map(event => `plan.${event}`).sort());
    for (const event of events.docs) {
      assert.equal(event.get("actor_id"), "admin"); assert(event.get("occurred_at") instanceof Timestamp);
      assert.equal(event.get("version"), event.get("action") === "plan.revised" ? 2 : 1);
    }
    assert(!JSON.stringify(events.docs.map(doc => doc.data())).includes("Private plan content"));
    await assert.rejects(db.runTransaction(tx => contract.append(tx, { uid: "client", role: "client" }, {
      planId: "plan-1", version: 2, event: "revised", operationId: "plan-revised", correlationId: "forged" })), /permission/i);
  });

  it("merged intake reads/reviews honor consent, assignment, ownership and stale versions", async () => {
    const repository = new FirestoreClientIntakeRepository(db);
    const dietitian = { uid: "dietitian", role: "dietitian" as const, roleRevision: 0 };
    await assert.rejects(repository.getForAssignedDietitian("client", dietitian.uid, { actor: dietitian, correlationId: "denied" }), PrivateRecordAuthorizationError);
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });
    const intake = await repository.getForAssignedDietitian("client", dietitian.uid, { actor: dietitian, correlationId: "allowed" });
    assert.equal(intake.version, 1);
    await assert.rejects(repository.updateReviewForAssignedDietitian("client", dietitian.uid,
      { action: "reviewed", status: "reviewed", note: null, expectedVersion: 2 }, { actor: dietitian, correlationId: "stale" }));
    await repository.updateReviewForAssignedDietitian("client", dietitian.uid,
      { action: "missing_information", status: "information_requested", note: "Private request", expectedVersion: 1 }, { actor: dietitian, correlationId: "review" });
    const savedIntake = await db.doc("client_intakes/client").get();
    assert.equal(savedIntake.get("status"), "information_requested");
    assert.equal(savedIntake.get("review_note"), "Private request");
    assert.equal(savedIntake.get("reviewed_by_id"), "dietitian");
    assert.equal((await db.collection("intake_review_history").get()).size, 1);
    assert.equal((await db.collection("workflow_outbox").get()).size, 1);
    assert.equal(await new HostedWorkflowDelivery(db, () => now).drain(), 1);
    const clientNotifications = await db.collection("notifications")
      .where("recipient_id", "==", "client").get();
    assert.equal(clientNotifications.size, 1);
    assert.equal(clientNotifications.docs[0]!.get("type"), "intake");
    assert.equal(clientNotifications.docs[0]!.get("reference_id"), "client");
    assert.equal(clientNotifications.docs[0]!.get("title"), "Intake information requested");
    assert.match(clientNotifications.docs[0]!.get("message"), /additional or clearer information/i);
    assert.equal((await db.collection("notifications")
      .where("recipient_id", "==", "other-client").get()).size, 0);
    const owner = await repository.getForOwner({ uid: "client", role: "client", roleRevision: 0 }, "own");
    assert.equal(owner.review.note, "Private request");
    await db.doc("client_assignments/client").update({ dietitian_id: "replacement", version: 2 });
    await assert.rejects(repository.getForAssignedDietitian("client", dietitian.uid, { actor: dietitian, correlationId: "old-team" }), PrivateRecordAuthorizationError);
    assert(!JSON.stringify((await db.collection("audit_events").get()).docs.map(doc => doc.data())).includes("Private request"));
  });

  it("resumes verified owner drafts without exposing them to the assigned dietitian", async () => {
    const api = request(createNotificationApp({
      authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      clientIntakeService: new ClientIntakeService(new FirestoreClientIntakeRepository(db)),
    }));
    const path = "/intakes/me/draft";
    const [owner, other, dietitian] = await Promise.all(
      ["client", "other-client", "dietitian"].map(uid => intakeTestToken(auth, uid)),
    );
    const save = (payload: object) => api.put(path).auth(owner!, { type: "bearer" }).send(payload);
    const load = (token: string) => api.get(path).auth(token, { type: "bearer" });
    const input = {
      expected_client_id: "client",
      expected_version: 1,
      expected_draft_revision: 0,
      guardian_consent_confirmed: false,
      answers: { age: "17", weight_kg: "62.5", allergies: "Synthetic draft allergy" },
    };
    await load(owner!).expect(403);

    const privacy = new FirestorePrivacyAcceptanceStore(db);
    for (const uid of ["client", "other-client"]) {
      await privacy.recordForClient(uid, {
        age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
      });
    }
    await load(dietitian!).expect(403);
    await api.put(path).auth(other!, { type: "bearer" }).send(input).expect(403);
    await save({ ...input, answers: { ...input.answers, weight_kg: "0" } }).expect(400);
    await save(input).expect(400);
    const draft = db.doc("client_intakes/client/private/draft");
    assert.equal((await draft.get()).exists, false);

    const acceptance = db.doc("privacy_acceptances/client");
    const before = (await acceptance.get()).get("accepted_at") as Timestamp;
    const confirmed = { ...input, guardian_consent_confirmed: true };
    const saved = await save(confirmed).expect(200);
    assert.equal(saved.body.data.membership_active, false);
    const replay = await save(confirmed).expect(200);
    assert.equal(saved.body.data.draft_revision, 1);
    assert.equal(replay.body.data.draft_revision, 1);
    assert.equal(saved.body.data.guardian_consent_confirmed, true);
    assert.equal((await draft.get()).get("client_id"), "client");
    assert((await draft.get()).get("updated_at") instanceof Timestamp);
    const policy = await acceptance.get();
    assert(before.isEqual(policy.get("accepted_at")));
    assert(policy.get("guardian_consent_confirmed_at") instanceof Timestamp);

    const resumed = await load(owner!).expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(resumed.body.data.answers, input.answers);
    assert.equal((await load(other!).expect(200)).body.data.answers.weight_kg, undefined);
    await auth.updateUser("other-client", { emailVerified: false });
    await load(await intakeTestToken(auth, "other-client")).expect(403);
    await save({ ...confirmed, answers: { ...input.answers, weight_kg: "63" } }).expect(409);
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });
    const team = await api.get("/dietitian/assigned-clients/client/intake")
      .auth(dietitian!, { type: "bearer" }).expect(200);
    assert.deepEqual(team.body.data.intake.allergies, ["Private allergy"]);
    const direct = await fetch(
      `http://${firestoreHost}/v1/projects/demo-fitnep/databases/(default)/documents/${draft.path}`,
      { headers: { Authorization: `Bearer ${owner}` } },
    );
    assert.equal(direct.status, 403);
    const auditTrail = await db.collection("audit_events").get();
    assert(auditTrail.docs.some(doc => doc.get("target_id") === "client/intakes/draft"));
    assert(!JSON.stringify(auditTrail.docs.map(doc => doc.data())).includes("Synthetic draft allergy"));
  });

  async function submissionFixture() {
    const api = request(createNotificationApp({
      accounts,
      authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      clientIntakeService: new ClientIntakeService(new FirestoreClientIntakeRepository(db)),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
    }));
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    await db.doc("customer_purchases/client/purchases/intake-membership").set({
      purchased_at: Timestamp.fromMillis(now - 60_000),
      expires_at: Timestamp.fromMillis(now + 86_400_000),
    });
    const owner = await intakeTestToken(auth, "client");
    const draft = {
      expected_client_id: "client", expected_version: 0, expected_draft_revision: 0,
      guardian_consent_confirmed: false,
      answers: {
        full_name: "Test Client", age: "21",
        date_of_birth: `${new Date().getUTCFullYear() - 21}-01-01`,
        contact_email: "client@fitnep.test", contact_phone: "+9779800000000",
        height_cm: "175", weight_kg: "70",
        gender: "Female", current_country: "Nepal",
        emergency_contact_phone: "+9779800000001", package_choice: "Basic",
        dietary_preference: "Non-vegetarian", meal_types: "Breakfast,Lunch,Dinner",
        daily_cooking_time: "1", can_cook_daily: "Yes", meal_complexity: "Simple",
        repeat_meals: "Yes", cook_lunch_dinner_separately: "Yes",
        disliked_foods: "None", two_day_food_intake_log: "Two days of meals",
        daily_energy_levels: "Medium", daily_water_intake: "2",
        average_nightly_sleep_hours: "7", daily_activity_level: "Medium",
        workout_frequency: "3",
        fitness_goals: "Build endurance", medical_history: "None",
        medications: "None", diabetes: "No",
        allergies: "Synthetic allergy", dietary_restrictions: "None",
        food_preferences: "Rice",
      },
    };
    const submit = (payload: object) =>
      api.post("/intakes/me/submit").auth(owner, { type: "bearer" }).send(payload);
    return { api, draft, owner, submit };
  }

  async function seedBmiPlan(daysAgo: number) {
    const offset = (5 * 60 + 45) * 60_000;
    const day = 86_400_000;
    const nepalToday = Math.floor((now + offset) / day) * day;
    const planDay = nepalToday - daysAgo * day;
    const publishedAt = Timestamp.fromMillis(planDay - offset);
    await db.doc("customer_purchases/client/purchases/intake-membership").update({
      purchased_at: Timestamp.fromMillis(publishedAt.toMillis() - 4 * day),
    });
    await db.doc("client_intakes/client").update({ submitted_at: Timestamp.fromMillis(publishedAt.toMillis() - 3 * day) });
    await db.doc("consultations/bmi-consultation").set({
      client_id: "client", status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(publishedAt.toMillis() - 2 * day),
      completed_at: Timestamp.fromMillis(publishedAt.toMillis() - day),
    });
    await db.doc("diet_plans/bmi-plan").set({
      client_id: "client", status: "published",
      first_published_at: publishedAt, published_at: publishedAt, created_at: publishedAt,
    });
    return planDay;
  }

  it("records one BMI check-in per Nepal cycle and safely replaces it on a later submission", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    const planDay = await seedBmiPlan(31);
    const cycleDate = (days: number) => new Date(planDay + days * 86_400_000).toISOString().slice(0, 10);
    const checkIns = db.collection("client_intakes/client/bmi_check_ins");
    const firstCycle = checkIns.doc(cycleDate(15));
    const earlierReading = {
      client_id: "client", plan_id: "bmi-plan", cycle_start_date: firstCycle.id, intake_version: 1,
      recorded_at: Timestamp.fromDate(new Date(firstCycle.id + "T07:00:00+05:45")), height_cm: 175, weight_kg: 69, bmi: 22.5,
    };
    await firstCycle.set(earlierReading);
    const schedule = (token = owner) => api.get("/clients/client/bmi-check-in-schedule").auth(token, { type: "bearer" });
    const input = { ...draft, expected_version: 1 };
    await api.put("/intakes/me/draft").auth(owner, { type: "bearer" }).send(input).expect(200);
    assert.equal((await checkIns.get()).size, 1);
    assert.equal((await schedule().expect(200)).body.data.current_check_in, null);

    const first = { ...input, expected_draft_revision: 1, request_id: "first-bmi-cycle-submission" };
    await Promise.all([submit(first).expect(200), submit(first).expect(200)]);
    const current = checkIns.doc(cycleDate(30));
    assert.equal((await current.get()).get("weight_kg"), 70);
    assert.equal((await current.get()).get("intake_version"), 2);

    await submit({
      ...input, expected_version: 2, request_id: "updated-bmi-cycle-submission",
      answers: { ...input.answers, weight_kg: "72" },
    }).expect(200);
    await submit(first).expect(200);
    const stored = (await current.get()).data()!;
    assert.deepEqual((await schedule().expect(200)).body.data.current_check_in, {
      cycle_start_date: current.id, recorded_at: stored.recorded_at.toDate().toISOString(), intake_version: 3,
      height_cm: 175, weight_kg: 72, bmi: 23.5,
    });
    assert.equal((await checkIns.get()).size, 2);
    assert.deepEqual((await firstCycle.get()).data(), earlierReading);
    await schedule(await intakeTestToken(auth, "other-client")).expect(403);
  });

  it("saves an intake before the first BMI due date without creating a check-in", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    await seedBmiPlan(2);
    await submit({ ...draft, expected_version: 1, request_id: "before-first-bmi-check-in" }).expect(200);
    const { data } = (await api.get("/clients/client/bmi-check-in-schedule").auth(owner, { type: "bearer" }).expect(200)).body;
    assert(data.schedule);
    assert.equal(data.current_check_in, null);
    assert.equal((await db.collection("client_intakes/client/bmi_check_ins").get()).size, 0);
  });

  for (const age of [17, 18]) {
    it(`records a standalone BMI check-in at age ${age}`, async () => {
      const { api, draft, owner, submit } = await submissionFixture();
      const planDay = await seedBmiPlan(16);
      const cycle = new Date(planDay + 15 * 86_400_000).toISOString().slice(0, 10);
      const head = db.doc("client_intakes/client");
      await head.update({ "health_information.height_cm": 175 });
      const savedDraft = { client_id: "client", revision: 1, answers: { weight_kg: "66" } };
      await head.collection("private").doc("draft").set(savedDraft);
      const today = nepalCalendarDate(Date.now());
      await db.doc("users/client").update({ date_of_birth: `${Number(today.slice(0, 4)) - age}${today.slice(4)}` });
      const schedule = () => api.get("/clients/client/bmi-check-in-schedule").auth(owner, { type: "bearer" });
      assert.equal((await schedule().expect(200)).body.data.height_required, age < 18);
      const record = (data: object, token = owner, date = cycle) =>
        api.put(`/clients/client/bmi-check-ins/${date}`).auth(token, { type: "bearer" }).send(data);
      const input = { weight_kg: 72, ...(age < 18 ? { height_cm: 180 } : {}) };
      await record(input, await intakeTestToken(auth, "other-client")).expect(403);
      if (age < 18) {
        await record(input).expect(403);
        await db.doc("privacy_acceptances/client").update({
          guardian_consent_confirmed: true, guardian_consent_confirmed_at: Timestamp.now(),
        });
        await record({ weight_kg: 72 }).expect(400);
        await record({ weight_kg: 72, height_cm: 0 }).expect(400);
      } else {
        await record({ ...input, height_cm: 180 }).expect(409);
      }
      await record({ ...input, weight_kg: 0 }).expect(400);
      await record(input, owner, today).expect(409);
      await Promise.all([record(input).expect(200), record(input).expect(200)]);
      await record({ ...input, weight_kg: 73 }).expect(409);

      const height = age < 18 ? 180 : 175;
      const { current_check_in: reading } = (await schedule().expect(200)).body.data;
      assert.equal(reading.height_cm, height);
      assert.equal(reading.weight_kg, 72);
      assert.equal(reading.bmi, age < 18 ? 22.2 : 23.5);
      assert.equal((await head.get()).get("version"), 1);
      assert.deepEqual((await head.collection("private").doc("draft").get()).data(), savedDraft);
      assert.equal((await db.collection("audit_events").where("action", "==", "bmi_check_in.recorded").get()).size, 1);

      const history = () => api.get("/clients/client/weight-history").auth(owner, { type: "bearer" });
      const row = { id: `bmi-${cycle}`, details: { weight_kg: 72, height_cm: height }, recorded_at: reading.recorded_at };
      assert.deepEqual((await history().expect(200)).body.data.records, [row]);

      if (age === 18) {
        await db.doc("users/client").update({ date_of_birth: draft.answers.date_of_birth });
        await submit({ ...draft, expected_version: 1, expected_draft_revision: 1, request_id: "after-bmi-check-in" }).expect(200);
        assert.deepEqual((await schedule().expect(200)).body.data.current_check_in, reading);
        const batch = db.batch();
        const timestamp = Timestamp.fromDate(new Date(reading.recorded_at));
        for (let index = 0; index < 49; index++) {
          batch.create(head.collection("versions").doc(`same-time-${index}`), {
            client_id: "client", submitted_at: timestamp, health_information: { weight_kg: 70 },
          });
        }
        await batch.commit();
        const firstPage = (await history().expect(200)).body.data;
        assert.equal(firstPage.records.length, 50);
        assert(!firstPage.records.some((record: { id: string }) => record.id === row.id));
        const secondPage = (await history().query({ after: firstPage.next_cursor }).expect(200)).body.data;
        assert(secondPage.records.some((record: { id: string }) => record.id === row.id));
        const afterCheckIn = (await history().query({ after: row.id }).expect(200)).body.data.records;
        assert.deepEqual(afterCheckIn.map((record: { id: string }) => record.id), ["1"]);
      }
    });
  }

  it("keeps the weight reminder schedule owner-only and completes only the submitted period", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    const other = await intakeTestToken(auth, "other-client");
    const preferences = db.doc("users/client/preferences/notifications");
    const otherPreferences = db.doc("users/other-client/preferences/notifications");
    await preferences.set({ weight_reminders_enabled: true, meal_reminders_enabled: false });
    const save = (payload: object, token = owner) => api.put("/clients/client/weight-reminder-schedule")
      .auth(token, { type: "bearer" }).send(payload);
    const next = { every_days: 14, first_due_at: new Date(Date.now() + 2 * 86_400_000).toISOString() };
    await save(next, other).expect(403);
    await save({ first_due_at: next.first_due_at }).expect(400);
    await save({ ...next, every_days: 0 }).expect(400);
    await save({ ...next, first_due_at: "2020-01-01T00:00:00Z" }).expect(400);
    await save(next).expect(200, { data: { saved: true } });
    assert.equal((await preferences.get()).get("weight_reminder_schedule.every_days"), 14);
    assert.equal((await preferences.get()).get("weight_reminder_completed_period"), undefined);

    const activeSchedule = { every_days: 1, first_due_at: Timestamp.fromMillis(Date.now() - 86_400_000) };
    await preferences.update({ weight_reminder_schedule: activeSchedule });
    await otherPreferences.set({ weight_reminders_enabled: true, weight_reminder_schedule: activeSchedule });
    const input = { ...draft, expected_version: 1 };
    await api.put("/intakes/me/draft").auth(owner, { type: "bearer" }).send(input).expect(200);
    assert.equal((await preferences.get()).get("weight_reminder_completed_period"), undefined);

    const operation = { ...input, expected_draft_revision: 1, request_id: "submit-weight-reminder-intake" };
    await submit(operation).expect(200);
    const replayed = await submit(operation).expect(200);
    assert.equal(replayed.body.data.version, 2);
    const submitted = await db.doc("client_intakes/client/versions/2").get();
    assert.equal(submitted.get("health_information.weight_kg"), 70);
    const offset = (5 * 60 + 45) * 60_000;
    const expected = Math.floor((submitted.get("submitted_at").toMillis() + offset) / 86_400_000) * 86_400_000 - offset;
    const complete = await preferences.get();
    assert.equal(complete.get("weight_reminder_completed_period").toMillis(), expected);
    assert.equal(complete.get("weight_kg"), undefined);
    assert.equal((await otherPreferences.get()).get("weight_reminder_completed_period"), undefined);
    const legacyDate = Timestamp.fromMillis(submitted.get("submitted_at").toMillis() - 86_400_000);
    await db.doc("client_intakes/client/versions/legacy-height").set({
      client_id: "client", submitted_at: legacyDate, health_information: { height_cm: 170 },
    });
    await db.doc("client_intakes/client/versions/legacy-weight").set({
      client_id: "client", submitted_at: legacyDate, health_information: { weight_kg: 68 },
    });
    const history = await api.get("/clients/client/weight-history").auth(owner, { type: "bearer" }).expect(200);
    assert.deepEqual(history.body.data.records.filter((record: { id: string }) => record.id === "2"), [
      { id: "2", details: { weight_kg: 70, height_cm: 175 }, recorded_at: submitted.get("submitted_at").toDate().toISOString() },
    ]);
    assert.deepEqual(Object.fromEntries(history.body.data.records
      .filter((record: { id: string }) => record.id.startsWith("legacy-"))
      .map((record: { id: string; details: object }) => [record.id, record.details])),
      { "legacy-height": { height_cm: 170 }, "legacy-weight": { weight_kg: 68 } });
    await api.get("/clients/client/weight-history").auth(other, { type: "bearer" }).expect(403);

    await save(next).expect(200);
    const rescheduled = await preferences.get();
    assert.equal(rescheduled.get("weight_reminder_completed_period"), undefined);
    assert.equal(rescheduled.get("weight_reminders_enabled"), true);
    assert.equal(rescheduled.get("meal_reminders_enabled"), false);
  });

  it("submits one version per operation, preserves history, and blocks stale review", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    const dietitian = await intakeTestToken(auth, "dietitian");
    const replacement = await intakeTestToken(auth, "replacement");
    const unrelated = await intakeTestToken(auth, "other-client");
    const legacyInput = { ...draft, expected_version: 1 };
    const index = (token: string) => api.get("/clients/client/intake/versions").auth(token, { type: "bearer" });
    const legacyList = await index(owner).expect(200);
    assert.deepEqual(legacyList.body.data, {
      client_id: "client", versions: [{ version: 1, submitted_at: new Date(now - 20_000).toISOString() }], next_before: null,
    });
    await api.put("/intakes/me/draft").auth(owner, { type: "bearer" }).send(legacyInput).expect(200);
    const input = { ...legacyInput, expected_draft_revision: 1, request_id: "submit-intake-version-two" };
    await submit({ ...input, answers: { ...input.answers, allergies: "" } }).expect(400);
    await submit({ ...input, answers: { ...input.answers, weight_kg: "0" } }).expect(400);
    await api.post("/intakes/me/submit").auth(unrelated, { type: "bearer" }).send(input).expect(403);

    const [saved, replay] = await Promise.all([submit(input).expect(200), submit(input).expect(200)]);
    assert.equal(saved.body.data.version, 2);
    assert.equal(replay.body.data.version, 2);
    assert.equal(saved.body.data.draft_revision, 0);
    assert.equal((await db.doc("client_intakes/client/private/draft").get()).exists, false);
    assert.equal((await db.collection("workflow_outbox").get()).size, 1);
    const preserved = db.doc("client_intakes/client/versions/1");
    const original = (await preserved.get()).data();
    assert.deepEqual(original?.allergies, ["Private allergy"]);
    const v2 = db.doc("client_intakes/client/versions/2");
    const frozen = (await v2.get()).data();
    assert.equal(frozen?.health_information.BMI, 22.9);
    assert.equal(frozen?.health_information.date_of_birth, draft.answers.date_of_birth);
    const displayed = await api.get("/clients/client/intake/versions/2").auth(owner, { type: "bearer" }).expect(200);
    const labels = displayed.body.data.intake.sections.flatMap((section: { fields: { label: string }[] }) =>
      section.fields.map(field => field.label.toLowerCase()));
    assert(!labels.includes("date of birth"));
    assert(!labels.includes("contact email"));
    assert(frozen?.submitted_at instanceof Timestamp);
    await submit({ ...input, answers: { ...input.answers, weight_kg: "71" } }).expect(409);
    await submit({ ...input, request_id: "different-stale-request" }).expect(409);

    const oldVersion = "/clients/client/intake/versions/1";
    await api.get(oldVersion).auth(owner, { type: "bearer" }).expect(200);
    await api.get(oldVersion).auth(unrelated, { type: "bearer" }).expect(403);
    await api.get(oldVersion).auth(dietitian, { type: "bearer" }).expect(403);
    const sharing = new FirestorePrivacyPreferencesRepository(db);
    await sharing.updateSharing("client", { shareNutritionRecords: true });
    const historical = await api.get(oldVersion).auth(dietitian, { type: "bearer" }).expect(200);
    assert.deepEqual(historical.body.data.intake.allergies, ["Private allergy"]);

    const review = (body: object) => api.patch("/dietitian/assigned-clients/client/intake/review")
      .auth(dietitian, { type: "bearer" }).send(body);
    await review({ action: "reviewed" }).expect(400);
    await review({ action: "reviewed", expected_version: 1 }).expect(409);
    const changes = { action: "missing_information", expected_version: 2,
      expected_review_revision: 0, note: "Private clarification" };
    const reviewed = await review(changes).expect(200);
    assert.equal(reviewed.body.data.intake.review_revision, 1);
    const snapshot = await api.get("/clients/client/intake/versions/2").auth(owner, { type: "bearer" }).expect(200);
    assert.equal(snapshot.body.data.intake.status, "submitted");
    assert.equal(snapshot.body.data.intake.review_note, null);
    assert.equal((await review(changes).expect(200)).body.data.intake.review_revision, 1);
    await review({ action: "reviewed", expected_version: 2, expected_review_revision: 0 }).expect(409);
    assert.equal((await db.collection("intake_review_history").get()).size, 1);
    assert.deepEqual((await v2.get()).data(), frozen);
    const revised = await submit({
      ...input, expected_version: 2, expected_draft_revision: 0, request_id: "submit-intake-version-three",
      answers: { ...input.answers, allergies: "None", weight_kg: "71" },
    }).expect(200);
    assert.equal(revised.body.data.version, 3);
    assert.equal(revised.body.data.latest.status, "submitted");
    assert.equal(revised.body.data.latest.review_note, null);
    assert.equal(revised.body.data.latest.review_revision, 0);
    const versions = await index(dietitian).expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(versions.body.data.versions.map((row: { version: number }) => row.version), [3, 2, 1]);
    assert(!JSON.stringify(versions.body).includes("Synthetic allergy"));
    const olderVersions = await index(owner).query({ before: 3 }).expect(200);
    assert.deepEqual(olderVersions.body.data.versions.map((row: { version: number }) => row.version), [2, 1]);
    await index(owner).query({ before: "invalid" }).expect(400);
    await index(unrelated).expect(403);
    await review({ action: "reviewed", expected_version: 2, expected_review_revision: 1 }).expect(409);
    assert.deepEqual(revised.body.data.latest.allergies, []);
    const weightHistory = (token: string) =>
      api.get("/clients/client/weight-history").auth(token, { type: "bearer" });
    const history = await weightHistory(owner).expect(200);
    assert.deepEqual(history.body.data.records.map((row: { details: { weight_kg: number } }) => row.details.weight_kg), [71, 70]);
    await weightHistory(unrelated).expect(403);
    const teamHistory = await weightHistory(dietitian).expect(200);
    assert.deepEqual(teamHistory.body.data.records.map((row: { details: unknown }) => row.details),
      [{ weight_kg: 71, height_cm: 175 }, { weight_kg: 70, height_cm: 175 }]);
    await sharing.updateSharing("client", { shareNutritionRecords: false });
    const withheldHistory = await weightHistory(dietitian).expect(403);
    assert.equal(withheldHistory.body.code, "nutrition-sharing-required");
    await sharing.updateSharing("client", { shareNutritionRecords: true });
    assert.deepEqual((await preserved.get()).data(), original);
    assert.deepEqual((await v2.get()).data(), frozen);
    const olderRetry = await submit(input).expect(200);
    assert.equal(olderRetry.body.data.version, 3);
    const events = await db.collection("workflow_outbox").get();
    assert.equal(events.size, 3);
    assert(!JSON.stringify(events.docs.map(doc => doc.data())).includes("Synthetic allergy"));
    await new HostedWorkflowDelivery(db, () => Date.now() + 1000).drain();
    const notices = await db.collection("notifications").get();
    assert.equal(notices.size, 2);
    assert(notices.docs.every(doc => doc.get("recipient_id") === "dietitian"));
    assert(!JSON.stringify(notices.docs.map(doc => doc.data())).includes("Synthetic allergy"));
    await db.doc("client_assignments/client").update({ dietitian_id: "replacement", version: 2 });
    await api.get(oldVersion).auth(dietitian, { type: "bearer" }).expect(403);
    await index(dietitian).expect(403);
    await api.get(oldVersion).auth(replacement, { type: "bearer" }).expect(200);
    await sharing.updateSharing("client", { shareNutritionRecords: false });
    await api.get(oldVersion).auth(replacement, { type: "bearer" }).expect(403);
    await index(replacement).expect(403);
    await api.get(oldVersion).auth(owner, { type: "bearer" }).expect(200);
  });

  it("keeps basic profile details in the submitted intake version", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    await db.doc("client_intakes/client").delete();
    await db.doc("customer_purchases/client/purchases/intake-membership").delete();
    const patch = (details: object) => api.patch("/profile/me").auth(owner, { type: "bearer" })
      .send({ expected_client_id: "client", ...details });
    const training = {
      training_location: "Gym",
      gym_name: "Community Gym",
      training_experience: "Beginner",
      workout_days: "Mon, Thu",
      session_duration: "45 min",
      workout_plan: "Practice the main lifts.",
    };
    const answers = { ...draft.answers, ...training };
    const fullDraft = { ...draft, answers };
    const save = (input: object) => api.put("/intakes/me/draft").auth(owner, { type: "bearer" }).send(input);
    const savedPurchase = db.doc("customer_purchases/client/purchases/malformed");
    await savedPurchase.set({ purchased_at: Timestamp.now() });

    await save(fullDraft).expect(200);
    const oldDetails = await api.get("/profile/me").auth(owner, { type: "bearer" }).expect(200);
    assert.equal(oldDetails.body.data.account.date_of_birth, draft.answers.date_of_birth);
    assert.equal(oldDetails.body.data.account.contact_phone, draft.answers.contact_phone);
    const minorBirth = `${new Date().getUTCFullYear() - 17}-01-01`;
    await patch({ date_of_birth: minorBirth }).expect(400);
    await patch({ expected_client_id: "other-client", date_of_birth: minorBirth,
      guardian_consent_confirmed: true }).expect(403);
    await patch({ gender: { invalid: true } }).expect(400);
    const updated = await patch({
      date_of_birth: minorBirth, guardian_consent_confirmed: true, gender: "Woman",
    }).expect(200);
    assert.equal(updated.body.data.account.full_name, oldDetails.body.data.account.full_name);
    assert.equal(updated.body.data.account.contact_phone, draft.answers.contact_phone);

    const saved = await save({ ...fullDraft, expected_draft_revision: 1 }).expect(200);
    assert.equal(saved.body.data.profile_ready, true);
    assert.equal(saved.body.data.membership_active, false);
    assert.deepEqual(saved.body.data.answers, answers);
    const profile = await api.get("/profile/me").auth(owner, { type: "bearer" }).expect(200);
    assert.equal(profile.body.data.account.contact_phone, draft.answers.contact_phone);
    assert.equal(profile.body.data.account.contact_email, draft.answers.contact_email);
    assert.equal(profile.body.data.account.date_of_birth, minorBirth);
    assert.equal(profile.body.data.account.gender, "Woman");
    const submission = {
      ...fullDraft, expected_draft_revision: 2, request_id: "submit-health-with-separate-profile",
    };
    await submit(submission).expect(409);
    await savedPurchase.set({
      purchased_at: Timestamp.fromMillis(now - 86_400_000),
      expires_at: Timestamp.fromMillis(now + 86_400_000),
    });
    const submitted = await submit(submission).expect(200);
    assert.equal(submitted.body.data.version, 1);
    assert.deepEqual(submitted.body.data.answers, answers);
    const record = (await db.doc("client_intakes/client/versions/1").get()).data()!;
    assert.equal(record.health_information.BMI, 22.9);
    assert.equal(record.health_information.date_of_birth, draft.answers.date_of_birth);
    assert.equal(record.responses.contact_email, draft.answers.contact_email);
    assert.equal(record.responses.full_name, draft.answers.full_name);
    assert.equal(record.answers.gender, draft.answers.gender);
    assert.deepEqual(record.training_preferences, training);
    const reread = await api.get("/intakes/me/draft").auth(owner, { type: "bearer" }).expect(200);
    assert.deepEqual(reread.body.data.answers, answers);
  });

  it("submits a current intake without optional contact or lifestyle answers", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    await db.doc("client_intakes/client").delete();
    await db.doc("users/client").update({ date_of_birth: "1990-01-01" });
    const answers = {
      full_name: draft.answers.full_name,
      height_cm: "175", weight_kg: "70", medical_history: "None",
      medications: "None", diabetes: "No", allergies: "None", dietary_restrictions: "None",
    };
    const path = "/intakes/me/draft";
    const blank = await api.get(path).auth(owner, { type: "bearer" }).expect(200);
    assert.equal(blank.body.data.answers.contact_email, undefined);

    const alternate = "alternate@fitnep.test";
    const withAlternate = await api.put(path).auth(owner, { type: "bearer" }).send({
      ...draft, answers: { ...answers, contact_email: alternate },
    }).expect(200);
    assert.equal(withAlternate.body.data.answers.contact_email, alternate);
    assert.equal((await auth.getUser("client")).email, "client@fitnep.test");

    const input = { ...draft, answers };
    const saved = await api.put(path).auth(owner, { type: "bearer" }).send({
      ...input, expected_draft_revision: withAlternate.body.data.draft_revision,
    }).expect(200);
    const submitted = await submit({
      ...input, expected_draft_revision: saved.body.data.draft_revision,
      request_id: "submit-only-required-health-answers",
    }).expect(200);
    assert.deepEqual(submitted.body.data.answers, answers);
    assert.equal(submitted.body.data.draft_revision, 0);
  });

  it("revokes intake history and review when consent or live account authority changes", async () => {
    const { api, draft, owner, submit } = await submissionFixture();
    const dietitian = await intakeTestToken(auth, "dietitian");
    const sharing = new FirestorePrivacyPreferencesRepository(db);
    await sharing.updateSharing("client", { shareNutritionRecords: true });
    await submit({ ...draft, expected_version: 1, request_id: "submit-for-access-recheck" }).expect(200);
    const ownerGet = (path: string) => api.get(path).auth(owner, { type: "bearer" });
    const teamGet = (path: string) => api.get(path).auth(dietitian, { type: "bearer" });
    const current = "/dietitian/assigned-clients/client/intake";
    const history = "/clients/client/intake/versions/1";
    await teamGet(current).expect(200);
    await teamGet(history).expect(200);

    await sharing.updateSharing("client", { shareNutritionRecords: false });
    await teamGet(current).expect(403);
    await teamGet(history).expect(403);
    await api.patch(current + "/review").auth(dietitian, { type: "bearer" })
      .send({ action: "reviewed", expected_version: 2, expected_review_revision: 0 }).expect(403);
    await ownerGet("/intakes/me").expect(200);
    await ownerGet(history).expect(200);
    const consentRef = db.doc("privacy_acceptances/client");
    const acceptance = (await consentRef.get()).data()!;
    await consentRef.delete();
    await ownerGet("/intakes/me").expect(403);
    await ownerGet("/intakes/me/draft").expect(403);
    await ownerGet(history).expect(403);
    await consentRef.set(acceptance);
    await sharing.updateSharing("client", { shareNutritionRecords: true });
    await teamGet(current).expect(200);

    await accounts.change(actor, "dietitian", { role: "staff" });
    await teamGet(current).expect(403);
    await teamGet(history).expect(403);
    await accounts.change(actor, "dietitian", { role: "dietitian" });
    await teamGet(current).expect(403);
    assert.deepEqual((await teamGet("/clients/assigned").expect(200)).body.data.clients, []);

    await accounts.change(actor, "client", { account_status: "inactive" });
    await ownerGet("/intakes/me").expect(403);
    await accounts.change(actor, "client", { account_status: "active" });
    const freshOwner = await intakeTestToken(auth, "client");
    await api.get("/intakes/me").auth(freshOwner, { type: "bearer" }).expect(200);
    await teamGet(current).expect(403);
    assert.equal((await db.collection("intake_review_history").get()).size, 0);
  });

  it("delivers only the current intake request from the assigned dietitian", async () => {
    const { api } = await submissionFixture();
    const dietitian = await intakeTestToken(auth, "dietitian");
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", {
      shareNutritionRecords: true,
    });
    const review = (revision: number, action: string, note?: string) =>
      api.patch("/dietitian/assigned-clients/client/intake/review")
        .auth(dietitian, { type: "bearer" })
        .send({ action, expected_version: 1, expected_review_revision: revision, note })
        .expect(200);
    const worker = new HostedWorkflowDelivery(db, () => Date.now() + 1000);

    await review(0, "missing_information", "Private first request");
    const current = await review(1, "clarification_requested", "Private replacement request");
    assert.equal(current.body.data.intake.review_revision, 2);
    const queued = await db.collection("workflow_outbox").get();
    assert.equal(queued.size, 2);
    assert.equal(await worker.drain(), 2);
    const notifications = await db.collection("notifications").get();
    assert.equal(notifications.size, 1);
    assert.equal(notifications.docs[0]!.get("recipient_id"), "client");
    assert.equal(notifications.docs[0]!.get("reference_id"), "client");
    assert.equal(notifications.docs[0]!.get("title"), "Intake information requested");
    assert(!JSON.stringify(notifications.docs[0]!.data()).includes("Private"));
    const eventId = notifications.docs[0]!.get("event_key").split(":")[1];
    const delivered = (await db.doc(`workflow_outbox/${eventId}`).get()).data()!;
    assert.equal(delivered.operation_id, intakeReviewOperationId("client", 1, 2));
    const superseded = queued.docs.find(doc => doc.id !== eventId)!;
    assert.equal((await db.doc(`outbox_handler_receipts/${superseded.id}`).get()).get("result"), "superseded");

    await review(2, "missing_information", "Private closed request");
    await review(3, "reviewed");
    assert.equal(await worker.drain(), 1);
    assert.equal((await db.collection("notifications").get()).size, 1);

    await review(4, "clarification_requested", "Private old assignee request");
    await db.doc("client_assignments/client").update({ dietitian_id: "replacement", version: 2 });
    assert.equal(await worker.drain(), 1);
    assert.equal((await db.collection("notifications").get()).size, 1);
    assert.equal((await db.collection("outbox_handler_receipts").where("result", "==", "superseded").get()).size, 3);
  });

  it("filters and pages the current dietitian's directory, then reflects review and reassignment", async () => {
    const api = request(createNotificationApp({
      accounts,
      authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
      clientIntakeService: new ClientIntakeService(new FirestoreClientIntakeRepository(db)),
    }));
    const [dietitian, replacement, admin, staff, client] = await Promise.all([
      intakeTestToken(auth, "dietitian"), intakeTestToken(auth, "replacement"),
      intakeTestToken(auth, "admin"), intakeTestToken(auth, "staff"), intakeTestToken(auth, "client"),
    ]);
    const list = (token: string) => api.get("/clients/assigned").auth(token, { type: "bearer" });
    const assign = (clientId: string, dietitianId: string) => api.put(`/admin/clients/${clientId}/assignment`)
      .auth(admin, { type: "bearer" }).send({ dietitian_id: dietitianId, staff_ids: [] });
    await list(replacement).expect(200, { data: { clients: [], next_cursor: null } });
    await list(client).expect(403);
    await list(dietitian).query({ dietitian_id: "replacement" }).expect(400);
    await list(dietitian).query({ plan_status: "invalid" }).expect(400);

    const time = Timestamp.fromMillis(now - 10_000);
    const activity = Timestamp.fromMillis(now + 20_000);
    const batch = db.batch();
    batch.update(db.doc("users/client"), { full_name: "Hari Sharma", last_activity_at: activity });
    batch.update(db.doc("users/other-client"), { full_name: "Asha Sharma" });
    batch.update(db.doc("users/dietitian"), { full_name: "Dietitian A" });
    batch.update(db.doc("users/replacement"), { full_name: "Dietitian B" });
    const staffName = "Staff Reviewer";
    batch.update(db.doc("users/staff"), { full_name: staffName });
    batch.set(db.doc("client_intakes/other-client"), {
      review_action: "missing_information", submitted_at: time, review_updated_at: time, review_note: "Private legacy note",
    });
    for (const uid of ["client", "other-client"]) {
      batch.set(db.doc(`customer_purchases/${uid}/purchases/active`), {
        purchased_at: time, expires_at: Timestamp.fromMillis(now + 86_400_000),
      });
    }
    for (let i = 0; i < 25; i++) {
      const uid = `aa-${String(i).padStart(2, "0")}`;
      batch.set(db.doc(`users/${uid}`), {
        role: "client", account_status: "active", full_name: "Other Name", created_at: time, updated_at: time,
      });
      batch.set(db.doc(`client_assignments/${uid}`), { active: true, dietitian_id: "dietitian" });
    }
    batch.set(db.doc("diet_plans/legacy"), { client_id: "client", created_at: time, description: "Private plan" });
    batch.set(db.doc("diet_plans/latest"), { client_id: "client", status: "published", updated_at: Timestamp.fromMillis(now) });
    await batch.commit();
    const acceptance = new FirestorePrivacyAcceptanceStore(db);
    const sharing = new FirestorePrivacyPreferencesRepository(db);
    for (const uid of ["client", "other-client"]) {
      await acceptance.recordForClient(uid, { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
      await sharing.updateSharing(uid, { shareNutritionRecords: true });
    }
    await assign("other-client", "dietitian").expect(200);

    const page = await list(dietitian).query({ search: "  shArMa ", limit: 1 })
      .expect("Cache-Control", "no-store").expect(200);
    assert.deepEqual(page.body.data, {
      clients: [{
        id: "client", full_name: "Hari Sharma", email: "client@fitnep.test",
        package_status: "active", plan_status: "locked", intake_status: "submitted",
        plan_count: 2,
        last_activity_at: activity.toDate().toISOString(),
        onboarding: {
          completed_count: 4, current_step: "consultation",
          current_step_label: "Consultation", total: 6,
        },
      }],
      next_cursor: "client",
    });
    const second = await list(dietitian).query({ search: "sharma", limit: 1, after: "client" }).expect(200);
    assert.deepEqual(second.body.data.clients.map((row: { id: string }) => row.id), ["other-client"]);
    assert.equal(second.body.data.clients[0].plan_status, "no_plan");
    assert.equal(second.body.data.clients[0].intake_status, "information_requested");
    assert(!JSON.stringify(second.body).includes("Private legacy note"));
    assert.equal(second.body.data.next_cursor, null);
    const noPlan = await list(dietitian).query({ search: "sharma", plan_status: "no_plan", limit: 1 }).expect(200);
    assert.deepEqual(noPlan.body.data, second.body.data);
    await db.doc("diet_plans/latest").delete();
    const legacy = await list(dietitian).query({ search: "Hari" }).expect(200);
    assert.equal(legacy.body.data.clients[0].plan_status, "locked");
    await db.doc("diet_plans/latest").set({
      client_id: "client", status: "published", updated_at: Timestamp.fromMillis(time.toMillis() + 1),
    });

    await db.doc("users/client").update({ last_activity_at: time });
    await db.doc("client_assignments/client").update({ assigned_at: time.toDate().toISOString() });
    await api.patch("/dietitian/assigned-clients/client/intake/review")
      .auth(dietitian, { type: "bearer" }).send({ action: "reviewed", expected_version: 1 }).expect(200);
    const reviewed = await list(dietitian).query({ plan_status: "locked" }).expect(200);
    assert.equal(reviewed.body.data.clients[0].intake_status, "reviewed");
    const reviewTime: Timestamp = (await db.doc("client_intakes/client").get()).get("review_updated_at");
    assert.equal(reviewed.body.data.clients[0].last_activity_at, reviewTime.toDate().toISOString());
    assert(!JSON.stringify(reviewed.body).includes("Private"));

    await assign("client", "replacement").expect(200);
    assert.deepEqual((await list(dietitian).query({ search: "Hari" }).expect(200)).body.data.clients, []);
    assert.equal((await list(replacement).expect(200)).body.data.clients[0].id, "client");
    await sharing.updateSharing("client", { shareNutritionRecords: false });
    const withheld = (await list(replacement).expect(200)).body.data.clients[0];
    assert.equal(withheld.plan_status, "unavailable");
    assert.equal(withheld.intake_status, null);
    assert.deepEqual((await list(replacement).query({ plan_status: "published" }).expect(200)).body.data.clients, []);
    const trail = await db.collection("audit_events").where("action", "==", "health.read").get();
    assert(trail.docs.some(doc => doc.get("target_id") === "client/diet-plans" && doc.get("record_ids")?.includes("latest")));
    assert(!JSON.stringify(trail.docs.map(doc => doc.data())).includes("Private"));

    // Exercise the plan producer used by the app and tolerate one malformed
    // purchase without dropping the client from the directory.
    await db.doc("customer_purchases/other-client/purchases/active").update({ expires_at: "invalid" });
    await db.doc("food_catalog/rice").set({ name: "Rice", allergens: [], restriction_conflicts: [] });
    await db.doc("client_intakes/other-client").set({
      client_id: "other-client", status: "submitted", allergies: [], dietary_restrictions: [],
      submitted_at: Timestamp.fromMillis(now - 20_000),
    });
    const mealDays = Array.from({ length: 15 }, () => ({ meals: [{ food_ids: ["rice"] }] }));
    const newPlan = await api.post("/clients/other-client/diet-plans").auth(dietitian, { type: "bearer" })
      .send({ title: "Training plan", description: "Synthetic plan details", draft: true, meal_days: mealDays }).expect(201);
    const planId = newPlan.body.data.plan.id;
    const planPath = `/clients/other-client/diet-plans/${planId}`;
    const clientToken = await intakeTestToken(auth, "other-client");
    const act = (token: string, action: string, revision: number, reason?: string) =>
      api.patch(planPath).auth(token, { type: "bearer" }).send({ action, revision, ...(reason ? { reason } : {}) });
    const assignment = db.doc("client_assignments/other-client");
    await assignment.update({ team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 } });
    const initialSubmission = (await act(dietitian, "submit", newPlan.body.data.plan.revision).expect(200)).body.data.plan;
    await api.get(`/diet-plans/${planId}`).auth(clientToken, { type: "bearer" }).expect(403);
    await act(admin, "publish", initialSubmission.revision).expect(403);
    await act(staff, "publish", initialSubmission.revision).expect(400);
    // A refused publication does not unlock Support Chat.
    assert.equal((await db.doc("conversations/other-client").get()).exists, false);
    await seedPublicationPrerequisites("other-client");
    const initialPublished = (await act(staff, "publish", initialSubmission.revision).expect(200)).body.data.plan;
    // Catalogue-layout publication records the Support Chat unlock in the same commit.
    const chatUnlock = (await db.doc("conversations/other-client").get()).data()!;
    const publishedPlan = (await db.doc(`diet_plans/${planId}`).get()).data()!;
    assert.equal(chatUnlock.kind, "support_chat");
    assert.equal(chatUnlock.unlocked_plan_id, planId);
    assert.equal(chatUnlock.unlocked_at.toMillis(), publishedPlan.published_at.toMillis());
    await assignment.update({ team_member_ids: [], team_member_role_revisions: {} });
    const expectPlanNotice = async (version: number) => {
      await new HostedWorkflowDelivery(db, () => Date.now() + 1000).drain();
      const query = db.collection("notifications").where("event_key", "==", `plan:${planId}:published:v${version}`);
      for (let attempt = 0; attempt < 30; attempt++) {
        const notices = await query.get();
        if (!notices.empty) {
          assert.equal(notices.size, 1);
          assert.equal(notices.docs[0]!.get("recipient_id"), "other-client");
          return;
        }
        await delay(200);
      }
      assert.fail(`Published plan version ${version} did not notify the client.`);
    };
    await expectPlanNotice(initialPublished.version);
    const otherPlan = await api.get(`/diet-plans/${planId}`).auth(clientToken, { type: "bearer" }).expect(200);
    assert.equal(otherPlan.body.data.diet_plan.title, "Training plan");
    const newlyPublished = await list(dietitian).query({ search: "Asha", plan_status: "published" }).expect(200);
    assert.equal(newlyPublished.body.data.clients[0].id, "other-client");
    assert.equal(newlyPublished.body.data.clients[0].package_status, "active");
    assert.equal(newlyPublished.body.data.clients[0].plan_status, "published");
    await db.doc("customer_purchases/other-client/purchases/active").update({
      expires_at: Timestamp.fromMillis(now + 86_400_000),
    });
    await db.doc("package_memberships/malformed").set({
      client_id: "other-client", status: "active", created_at: time.toDate().toISOString(),
      package: { duration_days: 30 },
    });
    const firstDraft = await api.patch(`/clients/other-client/diet-plans/${planId}`).auth(dietitian, { type: "bearer" })
      .send({ title: "Updated training plan", description: "Synthetic plan details", draft: true,
        revision_reason: "Update the training plan", revision: initialPublished.revision,
        meal_days: mealDays }).expect(200);
    assert.equal(firstDraft.body.data.plan.version, 3);
    assert.equal(firstDraft.body.data.plan.previous_version, initialPublished.version);
    assert.equal(firstDraft.body.data.plan.status, "draft");
    const storedRevisionDraft = (await db.doc(`diet_plans/${planId}/versions/3`).get()).data()!;
    assert.equal(storedRevisionDraft.status, "draft");
    assert.equal(storedRevisionDraft.previous_version, initialPublished.version);
    assert.equal(storedRevisionDraft.revision_reason, "Update the training plan");
    assert.equal(storedRevisionDraft.saved_by_id, "dietitian");
    const supportedDraft = await list(dietitian).query({ search: "Asha", plan_status: "draft" }).expect(200);
    assert.equal(supportedDraft.body.data.clients[0].plan_status, "draft");
    assert.equal(supportedDraft.body.data.clients[0].package_status, "unavailable");
    const historyPath = `/diet-plans/${planId}/versions`;
    const history = (path = historyPath, token = dietitian) => api.get(path).auth(token, { type: "bearer" });
    assert.deepEqual((await history().expect(200)).body.data.versions.map((entry: { version: number }) => entry.version), [3, 2, 1]);
    await history(historyPath, clientToken).expect(403);
    await history(`${historyPath}/1`, replacement).expect(403);
    const unreviewable = await act(dietitian, "submit", firstDraft.body.data.plan.revision).expect(400);
    assert.match(unreviewable.body.error, /no staff member to review the plan/);
    await assignment.update({ team_member_ids: ["staff"], team_member_role_revisions: { staff: 0 } });
    const submitted = (await act(dietitian, "submit", firstDraft.body.data.plan.revision).expect(200)).body.data.plan;
    assert.equal(submitted.version, 4);
    await assignment.update({ team_member_ids: [], team_member_role_revisions: {} });
    await act(dietitian, "submit", firstDraft.body.data.plan.revision).expect(409);
    const secondRef = db.doc(`diet_plans/${planId}/versions/${submitted.version}`);
    const storedSecond = (await secondRef.get()).data()!;
    assert.equal(storedSecond.saved_by_id, "dietitian");
    assert.equal(storedSecond.saved_by_name, "Dietitian A");
    await secondRef.update({ saved_by_id: FieldValue.delete(), saved_by_name: FieldValue.delete(), created_at: time });
    const secondSnapshot = (await history(`${historyPath}/${submitted.version}`).expect(200)).body.data.diet_plan;
    assert.equal(secondSnapshot.title, "Updated training plan");
    assert.equal(secondSnapshot.saved_by_name, "Dietitian A");
    assert.equal(secondSnapshot.saved_at, storedSecond.created_at.toDate().toISOString());
    await act(staff, "publish", submitted.revision).expect(403);
    await db.doc("client_assignments/other-client").update({
      team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 },
    });
    const returned = (await act(staff, "return", submitted.revision, "Add the client's requested foods.").expect(200)).body.data.plan;
    const beforePublish = await api.get(`/diet-plans/${planId}`).auth(clientToken, { type: "bearer" }).expect(200);
    assert.equal(beforePublish.body.data.diet_plan.title, "Training plan");
    const returnedWithoutReason = await api.patch(planPath).auth(dietitian, { type: "bearer" })
      .send({ title: "Revised training plan", description: "New synthetic details", draft: true,
        revision: returned.revision }).expect(400);
    assert.match(returnedWithoutReason.body.error, /reason for revising/i);
    const revised = (await api.patch(planPath).auth(dietitian, { type: "bearer" })
      .send({ title: "Revised training plan", description: "New synthetic details", draft: true,
        revision_reason: "Address the reviewer feedback", revision: returned.revision }).expect(200)).body.data.plan;
    // Reopening a returned plan keeps the reviewer's note on the draft.
    assert.equal(revised.status, "draft");
    assert.equal(revised.return_reason, "Add the client's requested foods.");
    const resubmitted = (await act(dietitian, "submit", revised.revision).expect(200)).body.data.plan;
    assert.equal(resubmitted.version, 5);
    assert.equal((await db.doc(`diet_plans/${planId}/versions/3`).get()).get("revision_reason"),
      "Update the training plan");
    assert.equal((await db.doc(`diet_plans/${planId}/versions/4`).get()).get("revision_reason"),
      "Update the training plan");
    assert.equal((await db.doc(`diet_plans/${planId}/versions/5`).get()).get("revision_reason"),
      "Address the reviewer feedback");
    await act(staff, "publish", returned.revision).expect(400);
    await assign("other-client", "replacement").expect(200);
    for (const token of [replacement, staff, admin]) await act(token, "publish", resubmitted.revision).expect(403);
    await assignment.update({ team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 } });
    await db.doc("package_memberships/malformed").delete();
    const publishedUpdate = (await act(staff, "publish", resubmitted.revision).expect(200)).body.data.plan;
    assert.equal(publishedUpdate.version, 6);
    await expectPlanNotice(6);
    // Without a saved name, history falls back to the staff member's audit event.
    await db.doc(`diet_plans/${planId}/versions/6`).update({
      saved_by_id: FieldValue.delete(), saved_by_name: FieldValue.delete(),
    });
    const published = await api.get(`/diet-plans/${planId}`).auth(clientToken, { type: "bearer" }).expect(200);
    assert.equal(published.body.data.diet_plan.title, "Revised training plan");
    assert.equal(published.body.data.diet_plan.saved_by_name, undefined);
    await history().expect(403);
    assert.deepEqual((await history(`${historyPath}/${submitted.version}`, replacement).expect(200)).body.data.diet_plan, secondSnapshot);
    const versions = (await history(historyPath, replacement).expect(200)).body.data.versions;
    assert.deepEqual(versions.map((entry: { version: number; status: string; saved_by_name: string }) =>
      [entry.version, entry.status, entry.saved_by_name]), [
      [6, "published", staffName], [5, "submitted", "Dietitian A"],
      [4, "submitted", "Dietitian A"], [3, "draft", "Dietitian A"],
      [2, "published", staffName], [1, "submitted", "Dietitian A"],
    ]);
    assert.equal(versions[0].saved_at, versions[0].created_at);
    assert.equal(versions[2].saved_at, secondSnapshot.saved_at);
    const returnedRevision = versions.find((entry: { version: number }) => entry.version === 4);
    assert.equal(returnedRevision.status, "submitted");
    assert.equal(returnedRevision.previous_version, 3);
    assert.equal(returnedRevision.saved_by_id, "dietitian");
    assert.equal(returnedRevision.saved_by_name, "Dietitian A");
    assert.equal(typeof returnedRevision.saved_at, "string");
    assert.equal(returnedRevision.revision_reason, "Update the training plan");
    assert.equal(typeof returnedRevision.submission.submission_id, "string");
    assert.equal(typeof returnedRevision.submission.submitted_at, "string");
    assert.equal(returnedRevision.submission.dietitian_id, "dietitian");
    assert.equal(returnedRevision.submission.dietitian_name, "Dietitian A");
    assert.equal(returnedRevision.submission.previous_status, "draft");
    assert.equal(returnedRevision.submission.new_status, "submitted");
    assert.equal(returnedRevision.review.status, "returned");
    assert.equal(returnedRevision.review.decided_by_id, "staff");
    assert.equal(returnedRevision.review.decided_by_name, staffName);
    assert.equal(typeof returnedRevision.review.decided_at, "string");
    assert.equal(returnedRevision.review.comments, "Add the client's requested foods.");
    assert.equal(returnedRevision.review.reason, "Add the client's requested foods.");

    const approvedRevision = versions.find((entry: { version: number }) => entry.version === 5);
    assert.equal(approvedRevision.status, "submitted");
    assert.equal(approvedRevision.previous_version, 4);
    assert.equal(approvedRevision.saved_by_id, "dietitian");
    assert.equal(approvedRevision.saved_by_name, "Dietitian A");
    assert.equal(approvedRevision.revision_reason, "Address the reviewer feedback");
    assert.equal(typeof approvedRevision.submission.submission_id, "string");
    assert.equal(typeof approvedRevision.submission.submitted_at, "string");
    assert.equal(approvedRevision.submission.dietitian_id, "dietitian");
    assert.equal(approvedRevision.submission.dietitian_name, "Dietitian A");
    assert.equal(approvedRevision.submission.previous_status, "draft");
    assert.equal(approvedRevision.review.status, "approved");
    assert.equal(approvedRevision.review.decided_by_id, "staff");
    assert.equal(approvedRevision.review.decided_by_name, staffName);
    assert.equal(typeof approvedRevision.review.decided_at, "string");
    assert.equal(approvedRevision.review.comments, null);

    assert.equal(versions[0].status, "published");
    assert.equal(versions[0].revision_reason, "Address the reviewer feedback");
    assert.equal(versions[0].saved_by_id, "staff");
    assert.equal(versions[0].saved_by_name, staffName);
    const planTrail = await db.collection("audit_events").where("target_id", "==", planId).get();
    const planActions = planTrail.docs.filter(doc => String(doc.get("action")).startsWith("plan."));
    assert.deepEqual(new Set(planActions.map(doc => doc.get("action"))), new Set([
      "plan.created", "plan.submitted", "plan.returned", "plan.approved", "plan.published", "plan.revised",
    ]));
    const publishAudits = planActions.filter(doc => doc.get("action") === "plan.published");
    assert.equal(publishAudits.length, 2);
    assert(publishAudits.every(doc => doc.get("actor_role") === "staff" && doc.get("actor_id") === "staff"));
    assert(planActions.every(doc => doc.get(doc.get("status") === "draft" ? "revision" : "version") > 0 &&
      doc.get("actor_id") && doc.get("occurred_at")));
  });

  it("saves, protects, and versions a dietitian's structured 15-day draft", async () => {
    await seedPublicationPrerequisites();
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 24, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    const preferences = new FirestorePrivacyPreferencesRepository(db);
    await preferences.updateSharing("client", { shareNutritionRecords: false });
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 },
    });
    const api = request(createNotificationApp({
      accounts,
      authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
    }));
    const [dietitian, replacement, client, admin, staff] = await Promise.all([
      intakeTestToken(auth, "dietitian"), intakeTestToken(auth, "replacement"),
      intakeTestToken(auth, "client"), intakeTestToken(auth, "admin"), intakeTestToken(auth, "staff"),
    ]);
    const types = [["breakfast", "07:30"], ["lunch", "12:15"], ["snack", "15:00"], ["dinner", "19:00"]];
    const days = Array.from({ length: 15 }, (_, index) => ({
      day: index + 1,
      meals: types.map(([type, time]) => ({
        type, time,
        foods: [{ name: `${type} food for day ${index + 1}`, portion: "1 cup" }, { name: "Side dish", portion: "100 g" }],
        notes: "Serve warm. ".repeat(38).trim(),
      })),
    }));
    const draft = { title: "15-day draft", draft: true, days, request_id: "manual-plan-create" };
    assert(Buffer.byteLength(JSON.stringify(draft)) > 32 * 1024);
    const planList = "/clients/client/diet-plans";
    const create = (token: string, path = planList) => api.post(path).auth(token, { type: "bearer" });
    const denied = await create(replacement).send(draft).expect(403);
    assert.equal(denied.body.code, "permission-denied");
    const listFor = (token: string) => api.get(planList).auth(token, { type: "bearer" });
    const sharingOff = await listFor(dietitian).expect(403);
    assert.equal(sharingOff.body.code, "nutrition-sharing-required");
    const blockedDraft = await create(dietitian).send(draft).expect(403);
    assert.equal(blockedDraft.body.code, "nutrition-sharing-required");
    await preferences.updateSharing("client", { shareNutritionRecords: true });
    await create(dietitian, "/clients/other-client/diet-plans").send(draft).expect(403);
    await create(client).send(draft).expect(403);
    await create(dietitian).send({ ...draft, draft: false }).expect(400);
    await create(dietitian).send({ ...draft, days: days.slice(0, 14) }).expect(400);
    const invalidType = structuredClone(days);
    invalidType[0]!.meals[0]!.type = "unknown";
    await create(dietitian).send({ ...draft, days: invalidType }).expect(400);
    const emptyPortion = structuredClone(days);
    emptyPortion[14]!.meals[3]!.foods[0]!.portion = " ";
    await create(dietitian).send({ ...draft, days: emptyPortion }).expect(400);
    assert.equal((await db.collection("diet_plans").get()).size, 0);

    const saved = (await create(dietitian).send(draft).expect(201)).body.data.plan;
    assert.equal(saved.status, "draft");
    assert.equal(saved.version, 1);
    assert.deepEqual(saved.days, days);
    const repeated = (await create(dietitian).send(draft).expect(201)).body.data.plan;
    assert.equal(repeated.id, saved.id);
    await create(dietitian).send({ ...draft, title: "Different request" }).expect(400);
    assert.equal((await db.collection("diet_plans").get()).size, 1);
    assert.equal((await db.collection("workflow_outbox").where("target_id", "==", saved.id).get()).size, 0);
    const detail = `/diet-plans/${saved.id}`;
    const detailFor = (token: string) => api.get(detail).auth(token, { type: "bearer" });
    const change = (token: string) => api.patch(`${planList}/${saved.id}`).auth(token, { type: "bearer" });
    const list = (await listFor(dietitian).expect(200)).body.data.plans;
    assert.deepEqual(list[0].days, days);
    assert.deepEqual((await listFor(client).expect(200)).body.data.plans, []);
    await detailFor(client).expect(403);
    await detailFor(replacement).expect(403);
    const version = db.doc(`diet_plans/${saved.id}/versions/1`);
    assert.deepEqual((await version.get()).get("days"), days);

    await change(dietitian).send({ action: "submit", version: 1 }).expect(200);
    await detailFor(client).expect(403);
    for (const token of [dietitian, admin]) await change(token).send({ action: "publish", version: 1 }).expect(403);
    await change(staff).send({ action: "publish", version: 1 }).expect(200);
    assert.deepEqual((await detailFor(client).expect(200)).body.data.diet_plan.days, days);

    const updated = structuredClone(days);
    updated[14]!.meals[3]!.foods[0]!.portion = "2 cups";
    const revision = { title: "Revised draft", version: 1, draft: true,
      revision_reason: "Adjust the final day", days: updated };
    await change(dietitian).send(revision).expect(200);
    assert.deepEqual((await detailFor(dietitian).expect(200)).body.data.diet_plan.days, updated);
    assert.deepEqual((await detailFor(client).expect(200)).body.data.diet_plan.days, days);
    assert.deepEqual((await listFor(client).expect(200)).body.data.plans[0].days, days);
    await db.doc("client_assignments/client").update({ dietitian_id: "replacement", version: 2 });
    await create(dietitian).send({ ...draft, request_id: "after-reassignment" }).expect(403);
    await change(dietitian).send({ ...revision, version: 2 }).expect(403);
  });

  it("blocks unresolved food warnings against the latest intake and records private acknowledgements", async () => {
    await seedPublicationPrerequisites();
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 24, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    const preferences = new FirestorePrivacyPreferencesRepository(db);
    await preferences.updateSharing("client", { shareNutritionRecords: true });
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 },
    });
    const intake = db.doc("client_intakes/client");
    await intake.update({ allergies: ["Groundnuts"], restrictions: { dietary_restrictions: "Vegetarian" } });
    const api = request(createNotificationApp({
      accounts, authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, preferences),
    }));
    const [dietitian, admin, staff, client] = await Promise.all([
      intakeTestToken(auth, "dietitian"), intakeTestToken(auth, "admin"),
      intakeTestToken(auth, "staff"), intakeTestToken(auth, "client"),
    ]);
    const reason = "Verified the reported allergy with the care team.";
    const peanut = { conflict: "allergy:peanut", reason };
    const vegetarian = { conflict: "restriction:vegetarian", reason: "Confirmed the dietary preference." };
    const vegan = { conflict: "restriction:vegan", reason: "Confirmed an exception for this meal." };
    const days = (acknowledgements: { conflict: string; reason: string }[]) =>
      Array.from({ length: 15 }, (_, index) => ({
        day: index + 1,
        meals: index === 14 ? [{
          type: "lunch", time: "12:00", foods: [{
            name: "Test lunch", portion: "1 serving", allergen_tags: ["PEANUTS"],
            dietary_tag: "non_vegetarian", acknowledgements,
          }],
        }] : [{ type: "lunch", time: "12:00", foods: [{ name: "Plain rice", portion: "1 serving" }] }],
      }));
    const list = "/clients/client/diet-plans";
    const draft = { title: "Meal plan", draft: true, days: days([vegan]), request_id: "allergy-test" };
    const create = () => api.post(list).auth(dietitian, { type: "bearer" }).send(draft).expect(201);
    const saved = (await create()).body.data.plan;
    assert.equal(saved.days[14].meals[0].foods[0].acknowledgements, undefined);
    assert.equal((await create()).body.data.plan.id, saved.id);
    const planRef = db.doc("diet_plans/" + saved.id);
    const auditTrail = () => db.collection("audit_events").where("target_id", "==", saved.id).get();
    const change = (token = dietitian) => api.patch(list + "/" + saved.id).auth(token, { type: "bearer" });
    const submit = (version: number) => change().send({ action: "submit", version });
    assert.match((await submit(1).expect(400)).body.error, /Day 15.*Allergy conflict: peanut/);
    assert.equal((await planRef.get()).get("status"), "draft");
    assert(!(await auditTrail()).docs.some(doc => doc.get("action") === "plan.submitted"));
    await change().send({ ...draft, version: 1, days: days([{ ...peanut, reason: " " }]) }).expect(400);
    await change().send({ ...draft, version: 1, days: days([peanut]) }).expect(200);
    assert.match((await submit(2).expect(400)).body.error, /vegetarian diet/);
    await change().send({ ...draft, version: 2, days: days([peanut, vegetarian]) }).expect(200);

    await intake.update({ version: 2, restrictions: { dietary_restrictions: "Strict vegan" } });
    assert.match((await submit(3).expect(400)).body.error, /vegan diet/);
    await change().send({ ...draft, version: 3, days: days([peanut, vegan]) }).expect(200);
    await submit(4).expect(200);
    // Staff decide on the plan, so both of their views carry the accepted warnings.
    for (const token of [staff, admin]) {
      const review = (await api.get("/diet-plans/" + saved.id).auth(token, { type: "bearer" }).expect(200))
        .body.data.diet_plan;
      assert.deepEqual(review.days[14].meals[0].foods[0].acknowledgements, [peanut, vegan]);
      const listed = (await api.get(list).auth(token, { type: "bearer" }).expect(200)).body.data.plans[0];
      assert.deepEqual(listed.days[14].meals[0].foods[0].acknowledgements, [peanut, vegan]);
    }
    const auditEvents = (await auditTrail()).docs.filter(doc => doc.get("action") === "plan.conflict_acknowledged");
    assert.deepEqual(auditEvents.map(doc => doc.get("version")).sort(), [2, 3, 4]);
    const accepted = auditEvents.find(doc => doc.get("version") === 4)!;
    assert.equal(accepted.get("actor_id"), "dietitian");
    assert(accepted.get("occurred_at") instanceof Timestamp);
    assert(!JSON.stringify(accepted.data()).includes(reason));
    const version = await planRef.collection("versions").doc("4").get();
    assert.deepEqual(version.get("days")[14].meals[0].foods[0].acknowledgements, [peanut, vegan]);

    await change(staff).send({ action: "publish", version: 4 }).expect(200);
    const published = (await api.get("/diet-plans/" + saved.id).auth(client, { type: "bearer" }).expect(200))
      .body.data.diet_plan;
    const visibleFood = { name: "Test lunch", portion: "1 serving" };
    assert.deepEqual(published.days[14].meals[0].foods[0], visibleFood);
    const plans = (await api.get(list).auth(client, { type: "bearer" }).expect(200)).body.data.plans;
    assert.deepEqual(plans[0].days[14].meals[0].foods[0], visibleFood);
  });

  it("rechecks revised structured meal days against current allergies and diets before submit and publish", async () => {
    await seedPublicationPrerequisites();
    const api = request(createNotificationApp({
      accounts, authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
    }));
    const [dietitian, admin, staff, client] = await Promise.all([
      intakeTestToken(auth, "dietitian"), intakeTestToken(auth, "admin"),
      intakeTestToken(auth, "staff"), intakeTestToken(auth, "client"),
    ]);
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 24, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 },
    });
    const intake = db.doc("client_intakes/client");
    await intake.update({ allergies: [], restrictions: { dietary_restrictions: "None" } });
    const days = (lastFood?: Record<string, unknown>) =>
      Array.from({ length: 15 }, (_, index) => ({
        day: index + 1,
        meals: [{
          type: "lunch", time: "12:00",
          foods: [index === 14 && lastFood ? lastFood : { name: "Plain rice", portion: "1 serving" }],
        }],
      }));
    const list = "/clients/client/diet-plans";
    const draft = { title: "Meal plan", description: "Revision plan", draft: true };
    const created = await api.post(list).auth(dietitian, { type: "bearer" })
      .send({ ...draft, request_id: "structured-revision", days: days() }).expect(201);
    const planId = created.body.data.plan.id as string;
    const planPath = `${list}/${planId}`;
    const change = (token = dietitian) => api.patch(planPath).auth(token, { type: "bearer" });
    await change().send({ action: "submit", version: 1 }).expect(200);
    await change(staff).send({ action: "publish", version: 1 }).expect(200);
    const clientView = async () => (await api.get(`/diet-plans/${planId}`)
      .auth(client, { type: "bearer" }).expect(200)).body.data.diet_plan;
    const initialClient = await clientView();
    const initialVersion = (await db.doc(`diet_plans/${planId}/versions/1`).get()).data()!;

    await intake.update({
      allergies: ["Peanuts"], restrictions: { dietary_restrictions: "Vegan" },
    });
    const revisedFood = {
      name: "Peanut noodles", portion: "1 bowl", allergen_tags: ["peanuts", "milk"],
      dietary_tag: "non_vegetarian",
    };
    const revised = await change().send({
      ...draft, version: 1, revision_reason: "Add requested peanut dish", days: days(revisedFood),
    }).expect(200);
    assert.equal(revised.body.data.plan.version, 2);
    assert.deepEqual(await clientView(), initialClient);
    const blocked = await change().send({ action: "submit", version: 2 });
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Day 15 \(Lunch\).*Peanut noodles\. Allergy conflict: peanut\./);

    const allergyReason = "Allergy plan written with the clinic";
    const veganReason = "Short-term vegan exception approved";
    await change().send({
      ...draft, version: 2, days: days({
        ...revisedFood,
        acknowledgements: [{ conflict: "allergy:peanut", reason: allergyReason }],
      }),
    }).expect(200);
    const veganBlocked = await change().send({ action: "submit", version: 2 });
    assert.equal(veganBlocked.status, 400);
    assert.match(veganBlocked.body.error, /Conflicts with the client's vegan diet/);
    const acknowledged = (await change().send({
      ...draft, version: 2, days: days({
        ...revisedFood,
        acknowledgements: [
          { conflict: "allergy:peanut", reason: allergyReason },
          { conflict: "restriction:vegan", reason: veganReason },
        ],
      }),
    }).expect(200)).body.data.plan;
    assert.equal(acknowledged.version, 2);
    assert.deepEqual(acknowledged.days[14].meals[0].foods[0].acknowledgements, [
      { conflict: "allergy:peanut", reason: allergyReason },
      { conflict: "restriction:vegan", reason: veganReason },
    ]);
    await change().send({ action: "submit", version: 2 }).expect(200);
    assert.deepEqual(await clientView(), initialClient);

    await intake.update({ allergies: ["Peanuts", "Milk"] });
    const publishBlocked = await change(staff).send({ action: "publish", version: 2 });
    assert.equal(publishBlocked.status, 400);
    assert.match(publishBlocked.body.error, /Day 15 \(Lunch\).*Peanut noodles\. Allergy conflict: milk\./);
    await intake.update({ allergies: ["Peanuts"] });
    const published = (await change(staff).send({ action: "publish", version: 2 }).expect(200)).body.data.plan;
    assert.equal(published.status, "published");
    assert.equal(published.version, 2);
    assert.deepEqual((await db.doc(`diet_plans/${planId}/versions/1`).get()).data(), initialVersion);

    const updated = await clientView();
    assert.equal(updated.version, 2);
    assert.deepEqual(updated.days[14].meals[0].foods[0], { name: "Peanut noodles", portion: "1 bowl" });
    assert(!JSON.stringify(updated).includes(allergyReason));
    assert(!JSON.stringify(updated).includes(veganReason));
  });

  it("keeps custom foods private and checks the current intake before submit and publish", async () => {
    await seedPublicationPrerequisites();
    const api = request(createNotificationApp({ accounts, authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
    }));
    const [dietitian, replacement, admin, staff, client] = await Promise.all(
      ["dietitian", "replacement", "admin", "staff", "client"].map(uid => intakeTestToken(auth, uid)));
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
    });
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });
    await db.doc("client_assignments/client").update({ team_member_ids: ["staff", "admin"], team_member_role_revisions: { staff: 0, admin: 0 } });
    const intake = db.doc("client_intakes/client");
    await intake.update({ allergies: ["Dairy"] });

    const details = { name: "Custom yoghurt smoothie", standard_portion_size: 200, standard_portion_unit: "ml",
      calories_kcal: 150, protein_g: 7, carbohydrates_g: 12, fat_g: 0, allergen_tags: ["Milk", "milk"] };
    const customPath = "/food-catalogue/custom";
    await api.post(customPath).auth(client!, { type: "bearer" }).send(details).expect(403);
    await api.post(customPath).auth(dietitian!, { type: "bearer" }).send({ ...details, fat_g: -1 }).expect(400);
    const saved = await api.post(customPath).auth(dietitian!, { type: "bearer" }).send(details).expect(201);
    const food = saved.body.data.food;
    assert.equal(food.is_custom, true);
    assert.deepEqual(food.allergen_tags, ["milk"]);
    const duplicate = await api.post(customPath).auth(dietitian!, { type: "bearer" }).send(details).expect(201);
    assert.equal(duplicate.body.data.food.id, food.id);
    const search = (token: string) => api.get("/food-catalogue").auth(token, { type: "bearer" })
      .query({ search: "smoothie" }).expect(200);
    assert.deepEqual((await search(dietitian!)).body.data.foods, [food]);
    assert.deepEqual((await search(replacement!)).body.data.foods, []);

    const incompleteId = `custom-${"b".repeat(64)}`;
    await db.doc(`users/dietitian/custom_foods/${incompleteId}`).set({
      id: incompleteId, name: "Legacy soup", standard_portion_size: 100, standard_portion_unit: "ml",
      calories_kcal: 40, protein_g: 1, carbohydrates_g: 8, allergen_tags: [], is_custom: true,
    });
    const smoothie = { food_id: food.id, amount: 175.5, slot: { day: 1, meal: "lunch" } };
    const rice = { food_id: "bhat-cooked", amount: 62.5, slot: { day: 1, meal: "dinner" } };
    const soup = { food_id: incompleteId, amount: 40.25, slot: { day: 15, meal: "lunch" } };
    const unscheduledRice = { food_id: rice.food_id, amount: 20.5 };
    const plan = { title: "Two-day plan", description: "Lunch and dinner notes", draft: true,
      food_items: [smoothie, rice, soup, unscheduledRice] };
    const listPath = "/clients/client/diet-plans";
    const created = await api.post(listPath).auth(dietitian!, { type: "bearer" }).send(plan).expect(201);
    const planId = created.body.data.plan.id;
    const path = `${listPath}/${planId}`;
    const detailPath = `/diet-plans/${planId}`;
    const listPlans = async (token: string) => (await api.get(listPath)
      .auth(token, { type: "bearer" }).expect(200)).body.data.plans;
    const publishedPlan = async () => (await api.get(detailPath)
      .auth(client!, { type: "bearer" }).expect(200)).body.data.diet_plan;
    const act = (token: string, action: string, version: number) => api.patch(path)
      .auth(token, { type: "bearer" }).send({ action, version });
    assert.equal(created.body.data.plan.food_items[0].unit, "ml");
    const nutrition = { standard_portion_size: 200, calories_kcal: 150, protein_g: 7, carbohydrates_g: 12, fat_g: 0 };
    assert.deepEqual(created.body.data.plan.food_items[0].nutrition, nutrition);
    assert.deepEqual(created.body.data.plan.food_items[2].nutrition, {
      standard_portion_size: 100, calories_kcal: 40, protein_g: 1, carbohydrates_g: 8, fat_g: null,
    });
    assert.equal(created.body.data.plan.food_items[2].slot.day, 15);
    assert.equal(created.body.data.plan.food_items[3].slot, undefined);
    assert.deepEqual(await listPlans(client!), []);
    await api.get(detailPath).auth(client!, { type: "bearer" }).expect(403);
    const conflict = await act(dietitian!, "submit", 1).expect(400);
    assert.match(conflict.body.error, /Custom yoghurt smoothie/);
    assert.equal((await db.doc(`diet_plans/${planId}`).get()).get("status"), "draft");

    await intake.update({ allergies: [] });
    const customRecord = db.doc(`users/dietitian/custom_foods/${food.id}`);
    await customRecord.update({ calories_kcal: 220, standard_portion_size: 1, standard_portion_unit: "serving" });
    assert.deepEqual((await listPlans(dietitian!))[0].food_items, created.body.data.plan.food_items);
    const edited = await api.patch(path).auth(dietitian!, { type: "bearer" })
      .send({ ...plan, version: 1, food_items: [{ ...smoothie, amount: 125.5 }, rice, soup, unscheduledRice] }).expect(200);
    assert.deepEqual(edited.body.data.plan.food_items[0], {
      ...smoothie, amount: 125.5, name: details.name, unit: "ml", allergen_tags: ["milk"], nutrition,
    });
    await act(dietitian!, "submit", 2).expect(200);
    const [review] = await listPlans(admin!);
    assert.equal(review.status, "submitted");
    assert.equal(review.version, 2);
    assert.deepEqual(review.food_items, edited.body.data.plan.food_items);
    assert.deepEqual(await listPlans(client!), []);
    await intake.update({ allergies: ["दूध"] });
    await act(staff!, "publish", 2).expect(400);
    await intake.update({ allergies: [] });
    await act(staff!, "publish", 2).expect(200);
    const published = await publishedPlan();
    assert.equal(published.status, "published");
    assert.equal(published.version, 2);
    assert.deepEqual(published.food_items, review.food_items);
    assert.deepEqual(await listPlans(client!), [published]);
    await api.patch(path).auth(dietitian!, { type: "bearer" })
      .send({ title: "Edited title", description: plan.description, version: 2 }).expect(400);
    assert.deepEqual(await publishedPlan(), published);
    const prior = await db.doc(`diet_plans/${planId}/versions/1`).get();
    assert.deepEqual(prior.get("food_items"), created.body.data.plan.food_items);

    await db.doc(`users/dietitian/custom_foods/${incompleteId}`).update({ fat_g: 0 });
    assert.equal((await publishedPlan()).food_items[2].nutrition.fat_g, null);
    const revised = await api.patch(path).auth(dietitian!, { type: "bearer" }).send({ ...plan, version: 2,
      revision_reason: "Refresh custom food nutrition after the catalogue update",
      food_items: [rice, { ...soup, refresh_nutrition: true }, { ...soup, amount: 30, slot: { day: 2, meal: "dinner" } }] }).expect(200);
    for (const portion of revised.body.data.plan.food_items.slice(1)) {
      assert.equal(portion.nutrition.fat_g, 0);
      assert.equal(portion.refresh_nutrition, undefined);
    }
    assert.deepEqual(await publishedPlan(), published);
    assert.deepEqual(await listPlans(client!), [published]);
    await act(dietitian!, "submit", 3).expect(200);
    await act(staff!, "publish", 3).expect(200);
    const latest = await publishedPlan();
    assert.equal(latest.version, 3);
    assert.deepEqual(latest.food_items, revised.body.data.plan.food_items);
    assert.deepEqual(await listPlans(client!), [latest]);
    const historic = await db.doc(`diet_plans/${planId}/versions/2`).get();
    assert.deepEqual(historic.get("food_items"), published.food_items);
    const historicalPath = `${detailPath}/versions/2`;
    const historical = await api.get(historicalPath).auth(dietitian!, { type: "bearer" }).expect(200);
    assert.deepEqual(historical.body.data.diet_plan.food_items, published.food_items);
    await api.post(`${historicalPath}/restore`).auth(dietitian!, { type: "bearer" })
      .send({ revision: 3 }).expect(400);
    assert.deepEqual(await publishedPlan(), latest);
  });

  it("requires payment for intake submission and sends one notice after assignment", async () => {
    const { draft, submit } = await submissionFixture();
    const clientNotices = async () => {
      const snapshot = await db.collection("notifications")
        .where("reference_id", "==", draft.expected_client_id).get();
      return snapshot.docs.filter(doc => ["intake", "assignment"].includes(doc.get("type")));
    };
    const assignment = db.doc("client_assignments/client");
    const savedAssignment = (await assignment.get()).data()!;
    await assignment.delete();
    await db.doc("client_intakes/client").delete();
    const membership = db.doc("customer_purchases/client/purchases/intake-membership");
    const verified = (await membership.get()).data()!;
    await membership.delete();
    const { age: _age, date_of_birth: dateOfBirth, ...answers } = draft.answers;
    await db.doc("users/client").update({ date_of_birth: dateOfBirth });
    const input = { ...draft, answers, request_id: "submit-before-assignment" };
    await submit(input).expect(409);
    await membership.set(verified);
    const first = await submit(input).expect(200);
    assert.equal(first.body.data.version, 1);
    assert.equal(first.body.data.membership_active, true);
    const submitted = await db.collection("workflow_outbox").get();
    assert.equal(submitted.size, 1);
    assert.equal(submitted.docs[0]!.get("event_type"), "intake.submitted");
    const worker = new HostedWorkflowDelivery(db, () => Date.now() + 1000);
    await worker.drain();
    // An asynchronous plan trigger can finish after the preceding test resets.
    await new FirestoreNotificationRepository(db).createIfAbsent({
      id: "unrelated-plan",
      recipientId: "other-client",
      type: "diet_plan",
      referenceId: draft.expected_client_id,
      eventKey: "unrelated-plan-notice",
      title: "Diet plan assigned",
      message: "Your diet plan is available.",
      createdAt: new Date().toISOString(),
    });
    assert.equal((await clientNotices()).length, 0);

    await submit({
      ...draft, expected_version: 1, request_id: "revise-before-assignment",
      answers: { ...answers, fitness_goals: "Update my training goal" },
    }).expect(200);
    await assignment.set(savedAssignment);
    await enqueue();
    await worker.drain();
    await worker.drain();
    const notices = await clientNotices();
    assert.equal(notices.length, 2);
    assert(notices.every(doc => doc.get("recipient_id") === "dietitian"));
    const intake = notices.filter(doc => doc.get("type") === "intake");
    assert.equal(intake.length, 1);
    assert.equal(intake[0]!.get("reference_id"), "client");
    assert(intake[0]!.get("event_key").endsWith(":v2"));
  });
});

async function intakeTestToken(auth: Auth, uid: string): Promise<string> {
  const password = "FitNEP-emulator-test-123!";
  await auth.updateUser(uid, { password });
  const response = await fetch(
    `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }),
    },
  );
  assert(response.ok);
  const token = (await response.json() as { idToken: unknown }).idToken;
  assert(typeof token === "string");
  return token;
}
