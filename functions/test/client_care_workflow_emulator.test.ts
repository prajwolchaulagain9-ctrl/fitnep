import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAuditWriter } from "../src/audit";
import { FirestoreAccountService } from "../src/account_service";
import { FirebaseAuthVerifier } from "../src/auth";
import { ClientIntakeService } from "../src/client_intake_service";
import { createNotificationApp } from "../src/http_app";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { FirestoreClientIntakeRepository } from "../src/firestore_client_intake_repository";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given a client in care, when intake and reminder workflows run, then drafts and submissions respect ownership", () => {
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

  async function enqueue() {
    let id = "";
    await db.runTransaction(async tx => {
      id = audit.appendWithEvent(tx, { actor, action: "client.assigned", targetType: "assignment", targetId: "client", clientId: "client",
        dietitianId: "dietitian", version: 1, outcome: "succeeded", operationId: "assign-v1", correlationId: "request-1" }, "client.assigned");
    });
    return id;
  }

  // An unfinished intake is private: the dietitian reads submitted versions only, and only while the client
  // shares them. Drafts still save without an active membership.
  it("Given a verified intake owner, when they resume a draft, then the assigned dietitian still cannot read it", async () => {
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

  // The reminder ends only when a weight was really submitted, not when a draft is saved, and never for
  // another client.
  it("Given a private weight schedule, when the owner submits a weight, then only that period completes", async () => {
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

  // Care decisions refer to one intake version, so submitted versions never change, a repeated request adds
  // nothing, and a review of an outdated version is refused.
  it("Given an intake operation, when submission repeats, then one version persists with history and stale reviews fail", async () => {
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

  // Onboarding order: payment comes before the intake. A dietitian assigned later still gets one intake
  // notice, not one for every earlier version.
  it("Given an intake form, when a client submits it, then payment is required and assignment triggers one notice", async () => {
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
