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
import { SupportChatService } from "../src/support_chat";
import {
  firstValidPublication, intakeHistoryFields, planHistoryFields, planVersionHistoryFields,
} from "../src/support_chat_unlock";
import { FirestoreAuditWriter } from "../src/audit";
import { createCustomFood } from "../src/custom_foods";
import { AuthenticatedUser } from "../src/domain";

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

  // Support Chat unlock (B3): recorded by plan publication, never by a later chat request.
  const chatUnlock = () => db.doc("conversations/client");
  const chatAudits = async () => (await db.collection("audit_events")
    .where("action", "==", "chat.conversation_created").get()).docs;
  async function submittedPlan(title: string) {
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title, description: "General dietary guidance.", draft: true, days: fifteenDays() }).expect(201);
    const id = created.body.data.plan.id as string;
    await act(id, "dietitian", "submit", 1).expect(200);
    return id;
  }

  it("records the Support Chat unlock when the first valid plan is published and never changes it", async () => {
    const conversation = chatUnlock();
    const first = await submittedPlan("First plan");
    const second = await submittedPlan("Second plan");
    // Submitted, returned or refused plans do not unlock.
    await request(api).patch(planPath(second)).set(bearer("staff"))
      .send({ action: "return", version: 1, reason: "Adjust portions" }).expect(200);
    await db.doc("consultations/attended").delete();
    await act(first, "staff", "publish", 1).expect(400);
    assert.equal((await conversation.get()).exists, false);
    assert.equal((await chatAudits()).length, 0);

    await db.doc("consultations/attended").set({
      client_id: "client", status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(Date.now() - 2_700_000),
      completed_at: Timestamp.fromMillis(Date.now() - 1_800_000),
    });
    await act(first, "staff", "publish", 1).expect(200);
    const plan = (await db.doc(`diet_plans/${first}`).get()).data()!;
    const unlock = (await conversation.get()).data()!;
    assert.deepEqual(Object.keys(unlock).sort(), ["client_id", "created_at", "kind", "last_client_message_at",
      "last_message_at", "last_staff_message_at", "unlocked_at", "unlocked_plan_id"]);
    assert.equal(unlock.kind, "support_chat");
    assert.equal(unlock.client_id, "client");
    assert.equal(unlock.unlocked_plan_id, first);
    assert.equal(unlock.unlocked_at.toMillis(), plan.published_at.toMillis());
    assert.equal(unlock.created_at.toMillis(), plan.published_at.toMillis());
    assert.equal(unlock.last_message_at, null);
    const audits = await chatAudits();
    assert.equal(audits.length, 1);
    assert.equal(audits[0]!.get("actor_id"), "staff");
    assert.equal(audits[0]!.get("target_type"), "support_chat");
    assert.equal(audits[0]!.get("target_id"), "client");

    // A later publication (a new plan, or a new version of the first) leaves the unlock unchanged.
    const third = await submittedPlan("Third plan");
    await act(third, "staff", "publish", 1).expect(200);
    assert.deepEqual((await conversation.get()).data(), unlock);
    assert.equal((await chatAudits()).length, 1);

    // The client never opened Chat. An intake re-request and an expired package would block a new
    // publication, but Chat stays unlocked with the first plan.
    await db.doc("client_intakes/client").update({ status: "information_requested",
      review_action: "information_requested" });
    // Switched off, so this legacy purchase is not history evidence either.
    await db.doc("customer_purchases/client/purchases/verified").update({ is_active: false,
      purchased_at: Timestamp.fromMillis(Date.now() - 3 * 86_400_000),
      expires_at: Timestamp.fromMillis(Date.now() - 86_400_000) });
    assert.equal(await db.runTransaction(tx => firstValidPublication(db, "client", tx)), null);
    const client = await createFitnepDependencies(auth, db).authVerifier.verifyIdToken(tokens.client!);
    const state = await new SupportChatService(db, new FirestoreAuditWriter(db)).open(client, "client");
    assert.equal(state.status, "unlocked");
    assert.equal(state.status === "unlocked" && state.conversation.unlocked_at, plan.published_at.toDate().toISOString());
    assert.deepEqual((await conversation.get()).data(), unlock);
    assert.equal((await chatAudits()).length, 1);
  });

  it("keeps the first unlock when two plans are published at the same time", async () => {
    const plans = [await submittedPlan("Plan A"), await submittedPlan("Plan B")];
    await Promise.all(plans.map(id => act(id, "staff", "publish", 1).expect(200)));
    const unlock = (await chatUnlock().get()).data()!;
    assert(plans.includes(unlock.unlocked_plan_id));
    const plan = (await db.doc(`diet_plans/${unlock.unlocked_plan_id}`).get()).data()!;
    assert.equal(unlock.unlocked_at.toMillis(), plan.published_at.toMillis());
    for (const id of plans) assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "published");
    assert.equal((await chatAudits()).length, 1);
  });

  // Historical first publication (B3): legacy records are written directly, as older data would be.
  const hoursAgo = (hours: number) => Date.now() - hours * 3_600_000;
  const iso = (millis: number) => new Date(millis).toISOString();
  // Firestore keeps microseconds; sub-millisecond digits prove the stored value is copied, not rebuilt.
  const precise = (millis: number, nanos = 123_000) => new Timestamp(Math.floor(millis / 1000), (millis % 1000) * 1_000_000 + nanos);
  const resolve = () => db.runTransaction(tx => firstValidPublication(db, "client", tx));
  const openChat = async () => new SupportChatService(db, new FirestoreAuditWriter(db))
    .open(await createFitnepDependencies(auth, db).authVerifier.verifyIdToken(tokens.client!), "client");
  async function onboardingHistory(intakeAt: number, consultationAt: number) {
    await db.doc("client_intakes/client").set({ client_id: "client", version: 1, status: "submitted",
      allergies: [], submitted_at: Timestamp.fromMillis(intakeAt) });
    await db.doc("consultations/attended").set({ client_id: "client", status: "completed", completed_by: "dietitian",
      scheduled_at: Timestamp.fromMillis(consultationAt - 600_000), completed_at: Timestamp.fromMillis(consultationAt) });
  }
  async function membership(id: string, startAt: number, paymentId = "payment-" + id, endAt = startAt + 30 * 86_400_000) {
    await db.doc(`package_memberships/${id}`).set({ id, client_id: "client",
      package: { id: "basic", name: "Basic", duration_days: 30, price_npr: 2500, features: ["Nutrition"] },
      status: "active", created_at: iso(startAt - 7_200_000), start_at: iso(startAt), end_at: iso(endAt),
      payment_id: paymentId });
  }
  /** A plan published before this change: immutable version records, no first_published_at. */
  async function legacyPlan(id: string, publications: Timestamp[], layout: "catalogue" | "days" = "catalogue") {
    const last = publications[publications.length - 1]!;
    await db.doc(`diet_plans/${id}`).set({ client_id: "client", status: "published", version: publications.length,
      title: id, description: "Legacy plan", published_at: last, created_at: Timestamp.fromMillis(publications[0]!.toMillis() - 3_600_000),
      published: { status: "published", title: id, version: publications.length, created_at: last } });
    for (const [index, at] of publications.entries()) {
      await db.doc(`diet_plans/${id}/versions/${index + 1}`).set({ client_id: "client", plan_id: id,
        status: "published", version: index + 1,
        ...(layout === "catalogue" ? { created_at: at }
          : { created_at: Timestamp.fromMillis(at.toMillis() - 600_000), updated_at: at }) });
    }
  }
  /**
   * Current rules fail: intake awaiting information (recorded after the given time) and the fixture's
   * legacy purchase expired and switched off (so it is no history evidence either).
   */
  async function currentRulesFail(requestedAt: number) {
    await db.doc("client_intakes/client").update({ status: "information_requested",
      review_action: "information_requested", review_revision: 1, review_updated_at: Timestamp.fromMillis(requestedAt) });
    await db.doc("intake_review_history/client_v1_r1").set({ client_id: "client", version: 1, revision: 1,
      status: "information_requested", action: "information_requested", reviewed_at: Timestamp.fromMillis(requestedAt) });
    await db.doc("customer_purchases/client/purchases/verified").update({ is_active: false,
      purchased_at: Timestamp.fromMillis(Date.now() - 3 * 86_400_000), expires_at: Timestamp.fromMillis(Date.now() - 86_400_000) });
  }
  /** A retained legacy purchase (by default bought 12 hours ago, expired 2 hours ago); `omit` drops fields. */
  async function purchase(id: string, fields: Record<string, unknown> = {}, omit: string[] = []) {
    const data: Record<string, unknown> = { customer_id: "client", package_id: "basic", package_name: "Basic",
      price_paid: 2500, duration_months: 1, feature_description: "Nutrition",
      purchased_at: Timestamp.fromMillis(hoursAgo(12)), expires_at: Timestamp.fromMillis(hoursAgo(2)), ...fields };
    for (const field of omit) delete data[field];
    await db.doc(`customer_purchases/client/purchases/${id}`).set(data);
  }
  const provesLegacyPlan = async (expected: boolean) =>
    assert.equal((await resolve())?.planId ?? null, expected ? "legacy-a" : null);

  const bmiSchedule = (viewer = "client", owner = "client") =>
    request(api).get(`/clients/${owner}/bmi-check-in-schedule`).set(bearer(viewer));

  it("starts the BMI schedule only after publication and scopes it to the client", async () => {
    const plan = await submittedPlan("First plan");
    await bmiSchedule().expect(200, { data: { schedule: null, current_check_in: null } });
    await bmiSchedule("other-client").expect(403);
    await bmiSchedule("staff").expect(403);
    await bmiSchedule("dietitian").expect(403);

    await act(plan, "staff", "publish", 1).expect(200);
    const started = (await bmiSchedule().expect(200)).body.data.schedule;
    assert.equal(started.plan_id, plan);
    assert.equal(started.every_days, 15);
    await bmiSchedule("other-client", "other-client").expect(200, { data: { schedule: null, current_check_in: null } });

    const next = await submittedPlan("Next plan");
    await act(next, "staff", "publish", 1).expect(200);
    assert.deepEqual((await bmiSchedule().expect(200)).body.data.schedule, started);
  });

  it("anchors BMI to verified version history and counts 15 Nepal calendar days across a republication", async () => {
    const nepalStart = new Date(hoursAgo(6 * 24));
    nepalStart.setUTCHours(0, 0, 0, 0);
    const publicationAt = nepalStart.getTime() - (5 * 60 + 45) * 60_000;
    await onboardingHistory(publicationAt - 48 * 3_600_000, publicationAt - 36 * 3_600_000);
    await membership("bmi-membership", publicationAt - 72 * 3_600_000);
    const dateOnly = Timestamp.fromMillis(publicationAt - 24 * 3_600_000);
    await db.doc("diet_plans/date-only").set({
      client_id: "client", status: "published", published_at: dateOnly, created_at: dateOnly,
    });
    await bmiSchedule().expect(200, { data: { schedule: null, current_check_in: null } });

    const first = precise(publicationAt);
    await legacyPlan("bmi-legacy", [first], "days");
    const firstDue = new Date(nepalStart);
    firstDue.setUTCDate(firstDue.getUTCDate() + 15);
    const expected = { data: { schedule: {
      plan_id: "bmi-legacy",
      plan_start_date: nepalStart.toISOString().slice(0, 10),
      first_due_date: firstDue.toISOString().slice(0, 10),
      every_days: 15,
    }, current_check_in: null } };
    await bmiSchedule().expect(200, expected);

    await legacyPlan("bmi-legacy", [first, precise(publicationAt + 2 * 86_400_000)], "days");
    await bmiSchedule().expect(200, expected);

    await currentRulesFail(hoursAgo(1));
    await db.doc("package_memberships/bmi-membership").update({ end_at: iso(hoursAgo(2)) });
    await bmiSchedule().expect(200, expected);
  });

  it("publishing a new plan records an earlier legacy plan with its exact stored Timestamp", async () => {
    await onboardingHistory(hoursAgo(11), hoursAgo(10));
    await membership("m1", hoursAgo(12));
    const legacyAt = precise(hoursAgo(9));
    await legacyPlan("legacy-a", [legacyAt]);
    // The request-time resolver and the publication record the same plan and Timestamp.
    const resolved = await resolve();
    assert.equal(resolved?.planId, "legacy-a");
    assert(resolved!.publishedAt.isEqual(legacyAt));
    const later = await submittedPlan("Plan B");
    await act(later, "staff", "publish", 1).expect(200);
    const unlock = (await chatUnlock().get()).data()!;
    assert.equal(unlock.unlocked_plan_id, "legacy-a");
    assert((unlock.unlocked_at as Timestamp).isEqual(legacyAt));
    const published = (await db.doc(`diet_plans/${later}`).get()).data()!;
    assert((unlock.created_at as Timestamp).isEqual(published.published_at));
    assert((published.first_published_at as Timestamp).isEqual(published.published_at));
    assert.equal((await chatAudits()).length, 1);
  });

  it("uses each plan's earliest publication, never a later republish, in both layouts", async () => {
    await onboardingHistory(hoursAgo(13), hoursAgo(12));
    await membership("m1", hoursAgo(14));
    const [t1, t2, t3] = [precise(hoursAgo(11), 1_000), precise(hoursAgo(9), 2_000), precise(hoursAgo(7), 3_000)];
    await legacyPlan("republished-days", [t1, t3], "days");   // plan document now says t3
    await legacyPlan("catalogue-between", [t2]);
    const resolved = await resolve();
    assert.equal(resolved?.planId, "republished-days");
    assert(resolved!.publishedAt.isEqual(t1));

    // A plan published through the API keeps first_published_at when it is edited and republished.
    const plan = await submittedPlan("Republished plan");
    await act(plan, "staff", "publish", 1).expect(200);
    const first = (await db.doc(`diet_plans/${plan}`).get()).data()!;
    assert((first.first_published_at as Timestamp).isEqual(first.published_at));
    await request(api).patch(planPath(plan)).set(bearer("dietitian")).send({ title: "Republished plan",
      description: "General dietary guidance.", draft: true, version: 1,
      revision_reason: "Plan update", days: fifteenDays() }).expect(200);
    await act(plan, "dietitian", "submit", 2).expect(200);
    await act(plan, "staff", "publish", 2).expect(200);
    const again = (await db.doc(`diet_plans/${plan}`).get()).data()!;
    assert(!(again.published_at as Timestamp).isEqual(first.published_at));
    assert((again.first_published_at as Timestamp).isEqual(first.first_published_at));
    // The unlock went to the earliest legacy publication.
    const unlock = (await chatUnlock().get()).data()!;
    assert.equal(unlock.unlocked_plan_id, "republished-days");
    assert((unlock.unlocked_at as Timestamp).isEqual(t1));
  });

  it("keeps a legacy client eligible after package expiry and an intake re-request", async () => {
    await onboardingHistory(hoursAgo(11), hoursAgo(10));
    await membership("m1", hoursAgo(12), "payment-m1", hoursAgo(2));
    const legacyAt = precise(hoursAgo(9));
    await legacyPlan("legacy-a", [legacyAt]);
    await currentRulesFail(hoursAgo(1));
    assert.equal((await chatUnlock().get()).exists, false);
    const state = await openChat();
    assert(state.status === "unlocked");
    const unlock = (await chatUnlock().get()).data()!;
    assert.equal(unlock.unlocked_plan_id, "legacy-a");
    assert((unlock.unlocked_at as Timestamp).isEqual(legacyAt));
    assert.equal((await chatAudits()).length, 1);
    assert.deepEqual(await openChat(), state);
    assert.equal((await chatAudits()).length, 1);
  });

  it("does not unlock from unpublished, early, unproven or incomplete history", async () => {
    await onboardingHistory(hoursAgo(20), hoursAgo(18));
    await currentRulesFail(hoursAgo(1));
    const locked = async () => {
      assert.equal(await resolve(), null);
      assert.deepEqual(await openChat(), { status: "locked" });
      assert.equal((await chatUnlock().get()).exists, false);
    };
    // Drafts, submitted and returned plans and versions are not publications.
    for (const status of ["draft", "submitted", "returned"]) {
      await db.doc(`diet_plans/${status}-plan`).set({ client_id: "client", status, version: 1 });
      await db.doc(`diet_plans/${status}-plan/versions/1`).set({ client_id: "client", plan_id: `${status}-plan`,
        status, version: 1, created_at: Timestamp.fromMillis(hoursAgo(10)), updated_at: Timestamp.fromMillis(hoursAgo(10)) });
    }
    // A plan with no publication record proves nothing when current rules fail.
    await db.doc("diet_plans/unrecorded").set({ client_id: "client", status: "published", version: 1,
      published_at: Timestamp.fromMillis(hoursAgo(10)) });
    await membership("m1", hoursAgo(30));
    await locked();
    // Published before the consultation was completed.
    await legacyPlan("before-consultation", [Timestamp.fromMillis(hoursAgo(19))]);
    await locked();
    // Published while the intake was awaiting information (requested before it, not yet resubmitted).
    await db.doc("intake_review_history/client_v1_r0").set({ client_id: "client", version: 1, revision: 0,
      status: "information_requested", action: "information_requested", reviewed_at: Timestamp.fromMillis(hoursAgo(17)) });
    await legacyPlan("awaiting-information", [Timestamp.fromMillis(hoursAgo(16))]);
    await locked();
    await db.doc("intake_review_history/client_v1_r0").delete();
    await db.doc("diet_plans/awaiting-information").delete();

    // Package not proven at the publication: it starts later and its verification time is not recorded.
    await db.doc("package_memberships/m1").delete();
    await membership("scheduled", hoursAgo(12), "checkout-1");
    const publishedAt = precise(hoursAgo(15));
    await legacyPlan("scheduled-package", [publishedAt]);
    await locked();
    // Incomplete or unrelated payment events do not count.
    const event = { action: "payment.verified", outcome: "succeeded", status: "verified", target_type: "payment",
      target_id: "checkout-1", client_id: "client", occurred_at: Timestamp.fromMillis(hoursAgo(16)) };
    await db.doc("audit_events/wrong-client").set({ ...event, client_id: "other-client" });
    await db.doc("audit_events/rejected").set({ ...event, action: "payment.rejected", status: "rejected" });
    await db.doc("audit_events/submitted").set({ ...event, action: "payment.submitted", status: "pending" });
    await db.doc("audit_events/failed").set({ ...event, outcome: "failed" });
    await db.doc("audit_events/no-time").set({ ...event, occurred_at: null });
    await db.doc("audit_events/other-payment").set({ ...event, target_id: "checkout-2" });
    await locked();
    // A complete payment.verified event for this client's membership payment proves the earlier verification.
    await db.doc("audit_events/verified").set(event);
    const resolved = await resolve();
    assert.equal(resolved?.planId, "scheduled-package");
    assert(resolved!.publishedAt.isEqual(publishedAt));
    // So does the payment's own verification time, without the audit event.
    await db.doc("audit_events/verified").delete();
    await locked();
    await db.doc("payments/checkout-1").set({ recipient_id: "client", membership_id: "scheduled", verified: true,
      status: "verified", reviewed_at: iso(hoursAgo(16)) });
    assert.equal((await resolve())?.planId, "scheduled-package");
  });

  it("accepts retained legacy purchases as package evidence on the same terms as the package status", async () => {
    await onboardingHistory(hoursAgo(11), hoursAgo(10));
    await currentRulesFail(hoursAgo(1));
    const publishedAt = precise(hoursAgo(9));
    await legacyPlan("legacy-a", [publishedAt]);
    await provesLegacyPlan(false);   // no membership, only a switched-off purchase
    await purchase("p", { purchased_at: Timestamp.fromMillis(hoursAgo(8)) });   // bought after T
    await provesLegacyPlan(false);
    await purchase("p", { is_active: false });
    await provesLegacyPlan(false);
    await purchase("p", {}, ["purchased_at"]);
    await provesLegacyPlan(false);
    await purchase("p", {}, ["expires_at"]);
    await provesLegacyPlan(false);
    await purchase("p", { purchased_at: iso(hoursAgo(12)) });   // not a Timestamp
    await provesLegacyPlan(false);
    await purchase("p", { expires_at: Timestamp.fromMillis(hoursAgo(12)) });   // ends when it starts
    await provesLegacyPlan(false);
    await purchase("p", { customer_id: "other-client" });
    await provesLegacyPlan(false);
    // Valid at T and expired since: the client's only package evidence still proves the package.
    await purchase("p");
    await provesLegacyPlan(true);
    assert((await openChat()).status === "unlocked");
    const unlock = (await chatUnlock().get()).data()!;
    assert.equal(unlock.unlocked_plan_id, "legacy-a");
    assert((unlock.unlocked_at as Timestamp).isEqual(publishedAt));
  });

  it("compares history exactly: evidence later in the same millisecond as the publication does not count", async () => {
    const millis = hoursAgo(9);
    const publishedAt = new Timestamp(Math.floor(millis / 1000), (millis % 1000) * 1_000_000 + 500_000);
    const sameMillisecondLater = new Timestamp(publishedAt.seconds, publishedAt.nanoseconds + 1_000);
    assert.equal(sameMillisecondLater.toMillis(), publishedAt.toMillis());
    await onboardingHistory(hoursAgo(11), hoursAgo(10));
    await currentRulesFail(hoursAgo(1));
    await legacyPlan("legacy-a", [publishedAt]);
    await membership("m1", hoursAgo(5), "checkout-1");   // starts after T: proves nothing by itself

    // payment.verified audit event (Timestamp).
    await db.doc("audit_events/verified").set({ action: "payment.verified", outcome: "succeeded", status: "verified",
      target_type: "payment", target_id: "checkout-1", client_id: "client", occurred_at: sameMillisecondLater });
    await provesLegacyPlan(false);
    await db.doc("audit_events/verified").update({ occurred_at: publishedAt });
    await provesLegacyPlan(true);
    await db.doc("audit_events/verified").delete();
    // Legacy purchase (Timestamp).
    await purchase("p", { purchased_at: sameMillisecondLater });
    await provesLegacyPlan(false);
    await purchase("p", { purchased_at: publishedAt });
    await provesLegacyPlan(true);
    await db.doc("customer_purchases/client/purchases/p").delete();
    // Membership start (ISO string, milliseconds only): T's own millisecond is not provably before T.
    await db.doc("package_memberships/m1").update({ start_at: iso(millis) });
    await provesLegacyPlan(false);
    await db.doc("package_memberships/m1").update({ start_at: iso(millis - 1) });
    await provesLegacyPlan(true);

    // Intake: information requested before T, reviewed later in T's millisecond.
    await db.doc("intake_review_history/client_v1_r2").set({ client_id: "client", version: 1, revision: 2,
      status: "information_requested", action: "information_requested", reviewed_at: Timestamp.fromMillis(hoursAgo(9.5)) });
    await provesLegacyPlan(false);
    await db.doc("intake_review_history/client_v1_r3").set({ client_id: "client", version: 1, revision: 3,
      status: "reviewed", action: "reviewed", reviewed_at: sameMillisecondLater });
    await provesLegacyPlan(false);
    await db.doc("intake_review_history/client_v1_r3").update({ reviewed_at: publishedAt });
    await provesLegacyPlan(true);

    // Consultation completion (ISO string, milliseconds only).
    await db.doc("consultations/attended").update({ completed_at: iso(millis) });
    await provesLegacyPlan(false);
    await db.doc("consultations/attended").update({ completed_at: iso(millis - 1) });
    await provesLegacyPlan(true);
  });

  it("reads only the projected history fields, and they include every field the resolver uses", async () => {
    const at = precise(hoursAgo(9));
    await db.doc("diet_plans/projected").set({ client_id: "client", status: "returned", revision: 3, title: "Private title",
      days: fifteenDays(), published_at: at, created_at: at, first_published_at: at, return_reason: "Private note",
      published: { status: "published", created_at: at, title: "Published title", days: fifteenDays() } });
    await db.doc("diet_plans/projected/versions/1").set({ client_id: "client", plan_id: "projected", status: "published",
      version: 1, created_at: at, updated_at: at, title: "Version title", days: fifteenDays() });
    await db.doc("client_intakes/client").update({ version: 2, review_action: "reviewed", allergies: ["Peanut"] });
    await db.doc("client_intakes/client/versions/1").set({ client_id: "client", status: "submitted", version: 1,
      submitted_at: at, review_action: "reviewed", allergies: ["Peanut"], medical_conditions: "Private" });
    const keys = (data: Record<string, unknown> | undefined) => Object.keys(data ?? {}).sort();
    const [plans, versions, [head], intakeVersions] = await db.runTransaction(tx => Promise.all([
      tx.get(db.collection("diet_plans").where("client_id", "==", "client").select(...planHistoryFields)),
      tx.get(db.doc("diet_plans/projected").collection("versions").where("status", "==", "published")
        .select(...planVersionHistoryFields)),
      tx.getAll(db.doc("client_intakes/client"), { fieldMask: [...intakeHistoryFields] }),
      tx.get(db.doc("client_intakes/client").collection("versions").select(...intakeHistoryFields)),
    ]));
    const plan = plans.docs.find(doc => doc.id === "projected")!.data();
    assert.deepEqual(keys(plan), ["created_at", "first_published_at", "published", "published_at", "revision", "status"]);
    assert.deepEqual(keys(plan.published), ["created_at", "status"]);
    assert((plan.first_published_at as Timestamp).isEqual(at));
    assert((plan.published.created_at as Timestamp).isEqual(at));
    assert.deepEqual(keys(versions.docs[0]!.data()), ["client_id", "created_at", "plan_id", "status", "updated_at"]);
    assert((versions.docs[0]!.get("updated_at") as Timestamp).isEqual(at));
    assert.deepEqual(keys(head!.data()), ["client_id", "review_action", "status", "submitted_at", "version"]);
    assert.deepEqual(keys(intakeVersions.docs[0]!.data()), ["client_id", "review_action", "status", "submitted_at", "version"]);
    assert((intakeVersions.docs[0]!.get("submitted_at") as Timestamp).isEqual(at));
  });

  it("never reconstructs publications from before the intake history began", async () => {
    const day = (date: string) => Date.parse(date + "T12:00:00+05:45");
    await onboardingHistory(day("2026-11-17"), day("2026-11-18"));
    await membership("m1", day("2026-11-16"));
    await legacyPlan("before-history", [Timestamp.fromMillis(day("2026-11-20"))]);
    await currentRulesFail(hoursAgo(1));
    assert.equal(await resolve(), null);
    assert.deepEqual(await openChat(), { status: "locked" });
  });

  it("keeps the earliest legacy publication when new plans are published at the same time", async () => {
    await onboardingHistory(hoursAgo(11), hoursAgo(10));
    await membership("m1", hoursAgo(12));
    const legacyAt = precise(hoursAgo(9));
    await legacyPlan("legacy-a", [legacyAt]);
    const plans = [await submittedPlan("Plan A"), await submittedPlan("Plan B")];
    await Promise.all(plans.map(id => act(id, "staff", "publish", 1).expect(200)));
    const unlock = (await chatUnlock().get()).data()!;
    assert.equal(unlock.unlocked_plan_id, "legacy-a");
    assert((unlock.unlocked_at as Timestamp).isEqual(legacyAt));
    assert.equal((await chatAudits()).length, 1);
    assert.equal((await db.collection("conversations").get()).size, 1);
  });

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
    // A saved record stays on its original version and is not copied to the new version.
    assert.deepEqual(refreshedDay.statuses, {});
    assert.equal(refreshedDay.records, undefined);
    const previousVersionLog = await db.doc(`client_meal_logs/client/days/${refreshedDay.scheduled_date}/plans/${id}:2`).get();
    assert.equal(previousVersionLog.get("statuses")["meal-0"], "logged");
    await request(api).put(mealsPath).set(bearer("client")).send({
      plan_id: id, plan_version: 3, scheduled_date: refreshedDay.scheduled_date, meal_key: "meal-1", status: "logged",
    }).expect(200, { data: { status: "logged", already_recorded: false } });
    assert.equal(await revision("client"), 4);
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

    // Foods sent without their reasons: the saved reasons are dropped, not restored.
    const omitted = (await revise(2, revisedDays).expect(200)).body.data.plan;
    assert.equal(findItem(omitted, "dudh-cow").acknowledgements, undefined);
    assert.equal(findItem(omitted, "rohu-raw").acknowledgements, undefined);
    const omittedBlocked = await act(id, "dietitian", "submit", 2);
    assert.equal(omittedBlocked.status, 400);
    assert.match(omittedBlocked.body.error, /Allergy conflict: milk\./);

    // Like the app, later saves send every reason the plan still holds.
    const milkReason = { food_id: "dudh-cow", conflict: "allergy:milk", reason: acknowledgementReason };
    const savedLater = (await revise(2, revisedDays, {
      description: "Still editing later.", food_acknowledgements: [milkReason,
        { food_id: "rohu-raw", conflict: "restriction:vegetarian", reason: "Temporary vegetarian exception" }],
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
        milkReason,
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

  it("stores, edits and publishes manually added foods beside catalogue foods", async () => {
    const porridge = { food_id: "manual-porridge01", source: "manual", name: "Homemade millet porridge",
      unit: "bowl", amount: 1, preparation: "Cooked with water, without added sugar.",
      allergen_tags: ["Millet"], entered_nutrition: { calories_kcal: 210 } };
    const tea = { food_id: "manual-gingertea1", name: "Ginger tea", unit: "cup", amount_text: "1 small cup" };
    const chiura = { food_id: "chiura-taichin", amount_text: "50–60 gms", preparation: "Soaked for 10 minutes" };
    const plan = (items: unknown[]) => [{ meals: [{ title: "Breakfast", time: "08:00", items }] },
      { meals: [{ title: "Dinner", items: [{ food_id: "dal-cooked", amount_text: "1 bowl" }] }] }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Typed foods", description: "Manual entry.", draft: true,
        request_id: "typed-foods-1", days: plan([porridge, tea, chiura]) }).expect(201);
    const id = created.body.data.plan.id as string;
    const breakfast = created.body.data.plan.days[0].meals[0];
    assert.deepEqual(breakfast.items, [
      porridge,
      { ...tea, source: "manual" },
      { food_id: "chiura-taichin", amount_text: "50–60 gms", ...catalogueDetails("chiura-taichin"),
        preparation: "Soaked for 10 minutes" },
    ]);
    // Typed foods are never added to the catalogue or the dietitian's custom foods.
    assert.equal((await db.collection("users/dietitian/custom_foods").get()).size, 0);
    const search = await request(api).get("/food-catalogue").set(bearer("dietitian"))
      .query({ search: "millet porridge" }).expect(200);
    assert(!JSON.stringify(search.body).includes("Homemade millet porridge"));

    // An editor that sends only IDs and quantities keeps the typed details;
    // full details change them, and leaving a food out removes it.
    const edited = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Typed foods", description: "Manual entry.", draft: true, version: 1, days: plan([
        { food_id: "manual-porridge01", amount: 2 },
        { food_id: "chiura-taichin", amount_text: "50–60 gms" },
        { food_id: "manual-boiledegg1", name: "Boiled egg", unit: "piece", amount: 2,
          allergen_tags: ["Egg"] },
      ]) }).expect(200);
    assert.equal(edited.body.data.plan.version, 2);
    assert.deepEqual(edited.body.data.plan.days[0].meals[0].items, [
      { ...porridge, amount: 2 },
      { food_id: "chiura-taichin", amount_text: "50–60 gms", ...catalogueDetails("chiura-taichin") },
      { food_id: "manual-boiledegg1", source: "manual", name: "Boiled egg", unit: "piece", amount: 2,
        allergen_tags: ["Egg"] },
    ]);
    const unknown = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Typed foods", description: "Manual entry.", draft: true, version: 2,
        days: plan([{ food_id: "manual-neverseen1", amount: 1 }]) });
    assert.equal(unknown.status, 400);
    assert.match(unknown.body.error, /Enter the name and unit/);

    // Versions keep each saved state.
    const first = (await db.doc(`diet_plans/${id}/versions/1`).get()).data()!;
    assert.deepEqual(first.days[0].meals[0].items[1], { ...tea, source: "manual" });

    // The workflow is unchanged: submit, then staff publish; the client sees the typed foods.
    await act(id, "dietitian", "submit", 2).expect(200);
    await act(id, "staff", "publish", 2).expect(200);
    const published = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert.deepEqual(published.body.data.diet_plan.days, edited.body.data.plan.days);
  });

  it("checks manually added foods for allergy conflicts by tag, name and preparation", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Peanuts", "Strawberry"] });
    const days = (items: unknown[]) => [{ meals: [{ title: "Breakfast", items }] }];
    const attempt = async (requestId: string, items: unknown[]) => {
      const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
        .send({ title: requestId, description: "Allergy check.", draft: true, request_id: requestId,
          days: days(items) }).expect(201);
      const id = created.body.data.plan.id as string;
      return { id, response: await act(id, "dietitian", "submit", 1) };
    };
    const typed = (food_id: string, name: string, extra: Record<string, unknown> = {}) =>
      ({ food_id, name, unit: "serving", amount: 1, ...extra });
    for (const [requestId, item, shown, conflict] of [
      ["by-name", typed("manual-peanuttoast", "Peanut butter toast"), "Peanut butter toast", "allergy:peanut"],
      ["by-tag", typed("manual-plaintoast1", "Toast", { allergen_tags: ["Groundnut"] }), "Toast", "allergy:peanut"],
      ["by-prep", typed("manual-plaintoast2", "Toast", { preparation: "Spread with peanut butter" }), "Toast",
        "allergy:peanut"],
      ["free-text", typed("manual-smoothie01", "Strawberry smoothie"), "Strawberry smoothie", "allergy:reported"],
      ["catalogue-prep", { food_id: "chiura-taichin", amount: 50, preparation: "Fried in groundnut oil" },
        catalogueDetails("chiura-taichin").name, "allergy:peanut"],
    ] as const) {
      const { id, response } = await attempt(requestId, [item]);
      assert.equal(response.status, 400, requestId);
      assert.match(response.body.error, /acknowledge the warning with a written reason/, requestId);
      assert(response.body.error.includes(shown), requestId);
      assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "draft");
      // A written reason for that conflict lets the dietitian keep the food.
      const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
        .send({ title: requestId, description: "Allergy check.", draft: true, version: 1, days: days([item]),
          food_acknowledgements: [{ food_id: item.food_id, conflict,
            reason: "Confirmed with the client's doctor." }] });
      assert.equal(saved.status, 200, requestId);
      assert.deepEqual(saved.body.data.plan.days[0].meals[0].items[0].acknowledgements,
        [{ conflict, reason: "Confirmed with the client's doctor." }], requestId);
      await act(id, "dietitian", "submit", saved.body.data.plan.version).expect(200);
    }
    // A safe typed food submits as before; publishing checks again.
    const safe = await attempt("safe", [typed("manual-plaintoast3", "Toast", { allergen_tags: ["Wheat"] })]);
    assert.equal(safe.response.status, 200);
    await db.doc("client_intakes/client").update({ allergies: ["Wheat"] });
    const blocked = await act(safe.id, "staff", "publish", 1);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Toast\. Allergy conflict: wheat\./);
  });

  it("checks an older saved catalogue food without stored tags against the current catalogue", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["दूध"] });
    const days = [{ meals: [{ title: "Snack", items: [{ food_id: "paneer-plain", amount: 50 }] }] }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Older paneer snack", description: "Allergy check.", draft: true, request_id: "older-paneer",
        days }).expect(201);
    const id = created.body.data.plan.id as string;
    // An older plan: its stored food has no allergen tags.
    const stripTags = (stored: unknown) => (stored as { meals: { items: Record<string, unknown>[] }[] }[])
      .map(day => ({ ...day, meals: day.meals.map(meal => ({ ...meal, items: meal.items.map(item => {
        const { allergen_tags: _tags, ...rest } = item;
        return rest;
      }) })) }));
    const plan = db.doc(`diet_plans/${id}`);
    await plan.update({ days: stripTags((await plan.get()).get("days")) });
    const stored = (await plan.get()).get("days")[0].meals[0].items[0];
    assert.equal(stored.food_id, "paneer-plain");
    assert.equal(stored.allergen_tags, undefined);

    // The server still finds the conflict from the catalogue's current tags,
    // with the ID the builder shows (DietPlanBuilderPage's catalogue fallback).
    const blocked = await act(id, "dietitian", "submit", 1);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Allergy conflict: milk\./);
    const reason = "Client tolerates paneer; confirmed with their doctor.";
    const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Older paneer snack", description: "Allergy check.", draft: true, version: 1, days,
        food_acknowledgements: [{ food_id: "paneer-plain", conflict: "allergy:milk", reason }] }).expect(200);
    await act(id, "dietitian", "submit", saved.body.data.plan.version as number).expect(200);
  });

  it("prefers the catalogue's current tags over outdated saved tags", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk"] });
    // Reference for the builder's tag priority (DietPlanBuilderPage).
    for (const [food_id, savedTags, status] of [
      ["chiura-taichin", ["milk"], 200],
      ["paneer-plain", ["soy"], 400],
    ] as const) {
      const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
        .send({ title: food_id, description: "Allergy check.", draft: true, request_id: `outdated-${food_id}`,
          days: [{ meals: [{ title: "Snack", items: [{ food_id, amount: 50 }] }] }] }).expect(201);
      const id = created.body.data.plan.id as string;
      const plan = db.doc(`diet_plans/${id}`);
      const days = (await plan.get()).get("days");
      days[0].meals[0].items[0].allergen_tags = [...savedTags];
      await plan.update({ days });
      const submitted = await act(id, "dietitian", "submit", 1);
      assert.equal(submitted.status, status, food_id);
      if (status === 400) assert.match(submitted.body.error, /Allergy conflict: milk\./);
    }
  });

  it("prefers the catalogue's current tags in flat plans too", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk"] });
    // Reference for the older flat editor's tag priority (DietPlanEditor).
    const food_items = [{ food_id: "chiura-taichin", amount: 50 }, { food_id: "paneer-plain", amount: 50 }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Older flat plan", description: "Allergy check.", draft: true, request_id: "outdated-flat",
        food_items }).expect(201);
    const id = created.body.data.plan.id as string;
    const plan = db.doc(`diet_plans/${id}`);
    const stored = (await plan.get()).get("food_items");
    stored[0].allergen_tags = ["milk"];
    stored[1].allergen_tags = ["soy"];
    await plan.update({ food_items: stored });
    const blocked = await act(id, "dietitian", "submit", 1);
    assert.equal(blocked.status, 400);
    assert.equal(blocked.body.error.match(/Allergy conflict: milk\./g)?.length, 1);
    assert(blocked.body.error.includes(catalogueDetails("paneer-plain").name));

    const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Older flat plan", description: "Allergy check.", draft: true, version: 1, food_items,
        food_acknowledgements: [{ food_id: "paneer-plain", conflict: "allergy:milk",
          reason: "Confirmed with their doctor." }] }).expect(200);
    await act(id, "dietitian", "submit", saved.body.data.plan.version as number).expect(200);
  });

  it("applies one written reason to every use of a food in a flat plan", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk"] });
    // Reference for the older flat editor (DietPlanEditor).
    const paneer = (day: number, meal: string) => ({ food_id: "paneer-plain", amount: 50, slot: { day, meal } });
    const milk = { conflict: "allergy:milk", reason: "Confirmed with their doctor." };
    const save = (id: string, version: number, food_items: unknown[], food_acknowledgements?: unknown[]) =>
      request(api).patch(planPath(id)).set(bearer("dietitian")).send({ title: "Repeated flat",
        description: "Allergy check.", draft: true, version, food_items,
        ...(food_acknowledgements === undefined ? {} : { food_acknowledgements }) }).expect(200);
    const all = [paneer(1, "breakfast"), paneer(1, "dinner"), paneer(3, "lunch")];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Repeated flat", description: "Allergy check.", draft: true, request_id: "repeated-flat",
        food_items: all }).expect(201);
    const id = created.body.data.plan.id as string;
    await act(id, "dietitian", "submit", 1).expect(400);
    let saved = await save(id, 1, all, [{ food_id: "paneer-plain", ...milk }]);
    const reasons = () => saved.body.data.plan.food_items
      .map((item: { acknowledgements?: unknown }) => item.acknowledgements);
    assert.deepEqual(reasons(), [[milk], [milk], [milk]]);
    saved = await save(id, saved.body.data.plan.version, all.slice(1), [{ food_id: "paneer-plain", ...milk }]);
    assert.deepEqual(reasons(), [[milk], [milk]]);
    await act(id, "dietitian", "submit", saved.body.data.plan.version as number).expect(200);
  });

  it("applies one written reason to every use of the same food and conflict", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk", "Peanuts"] });
    const paneer = { food_id: "paneer-plain", amount: 50 };
    const fried = { ...paneer, preparation: "Fried in peanut oil" };
    const twin = { food_id: "manual-paneertwin1", name: catalogueDetails("paneer-plain").name, unit: "g", amount: 50,
      allergen_tags: ["Milk"] };
    const milk = { conflict: "allergy:milk", reason: "Client tolerates paneer; confirmed with their doctor." };
    const peanut = { conflict: "allergy:peanut", reason: "The oil used is peanut-free." };
    const save = (id: string, version: number, days: unknown, food_acknowledgements?: unknown) =>
      request(api).patch(planPath(id)).set(bearer("dietitian")).send({ title: "Repeated paneer",
        description: "Allergy check.", draft: true, version, days,
        ...(food_acknowledgements === undefined ? {} : { food_acknowledgements }) });
    const reasons = (response: { body: { data: { plan: { days: { meals: { items:
      { acknowledgements?: unknown }[] }[] }[] } } } }) => response.body.data.plan.days
      .flatMap(day => day.meals.flatMap(meal => meal.items.map(item => item.acknowledgements)));

    // Two meals on day 1 and one on day 2, plus a same-named food with another ID.
    const days = [
      { meals: [{ title: "Lunch", items: [paneer] }, { title: "Dinner", items: [fried, twin] }] },
      { meals: [{ title: "Lunch", items: [paneer] }] },
    ];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Repeated paneer", description: "Allergy check.", draft: true, request_id: "repeated-paneer",
        days }).expect(201);
    const id = created.body.data.plan.id as string;
    let saved = await save(id, created.body.data.plan.version, days, [{ food_id: "paneer-plain", ...milk }])
      .expect(200);
    // Every use is covered, but not the other food or the other conflict.
    assert.deepEqual(reasons(saved), [[milk], [milk], undefined, [milk]]);
    const blocked = await act(id, "dietitian", "submit", saved.body.data.plan.version);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Allergy conflict: peanut\./);
    assert.match(blocked.body.error, /Allergy conflict: milk\./);

    // Removing the first use keeps the saved reason for the others.
    const fewer = [{ meals: [{ title: "Dinner", items: [fried] }] }, days[1]];
    saved = await save(id, saved.body.data.plan.version, fewer, [
      { food_id: "paneer-plain", ...milk }, { food_id: "paneer-plain", ...peanut }]).expect(200);
    const kept = reasons(saved) as { conflict: string }[][];
    assert.deepEqual(kept.map(list => list.map(entry => entry.conflict).sort()),
      [["allergy:milk", "allergy:peanut"], ["allergy:milk"]]);
    const version = saved.body.data.plan.version as number;
    await act(id, "dietitian", "submit", version).expect(200);
    await act(id, "staff", "publish", version).expect(200);
  });

  it("needs a new reason when a food is removed everywhere and added back, in both layouts", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk", "Peanuts"] });
    type Item = Record<string, unknown>;
    // Two more foods with the catalogue food's name but their own IDs. The custom one has two conflicts.
    const name = catalogueDetails("paneer-plain").name;
    const mix = await createCustomFood(db, { uid: "dietitian", role: "dietitian" } as AuthenticatedUser, {
      name, standard_portion_size: 200, standard_portion_unit: "ml", calories_kcal: 150,
      protein_g: 5, carbohydrates_g: 20, fat_g: 5, allergen_tags: ["Milk", "Peanuts"] });
    const custom = { food_id: mix.id, amount: 200 };
    const paneer = { food_id: "paneer-plain", amount: 50 };
    const manual: Item = { food_id: "manual-paneertwin2", name, unit: "g", amount: 50, allergen_tags: ["Milk"] };
    const milkGlass: Item = { food_id: "dudh-cow", amount: 150 };
    const rice = { food_id: "chiura-taichin", amount: 50 };
    type Saved = Item & { food_id: string; acknowledgements?: { conflict: string; reason: string }[] };
    const layouts = [
      { key: "days", twin: manual, content: (first: Item[], second: Item[]) => ({ days: [first, second]
        .filter(items => items.length).map(items => ({ meals: [{ title: "Lunch", items }] })) }) },
      // Flat plans cannot hold manual foods, so a second catalogue food stands in.
      { key: "flat", twin: milkGlass, content: (first: Item[], second: Item[]) => ({ food_items: [first, second].flatMap(
        (items, day) => items.map(item => ({ ...item, slot: { day: day + 1, meal: "lunch" } }))) }) },
    ];
    for (const { key, twin, content } of layouts) {
      const base = { title: `Removal ${key}`, description: "Allergy check.", draft: true };
      const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
        .send({ ...base, request_id: `removal-${key}`, ...content([custom, twin, paneer], [custom]) });
      assert.equal(created.status, 201, `${key}: ${created.text}`);
      const id = created.body.data.plan.id as string;
      let version = created.body.data.plan.version as number;
      // Each saved food's reasons as "ID: conflict, conflict".
      const save = async (foods: Record<string, unknown>, reasons?: unknown[]) => {
        const response = await request(api).patch(planPath(id)).set(bearer("dietitian")).send({ ...base, version,
          ...foods, ...(reasons === undefined ? {} : { food_acknowledgements: reasons }) });
        assert.equal(response.status, 200, `${key}: ${response.text}`);
        const plan = response.body.data.plan;
        version = plan.version;
        const items: Saved[] = plan.food_items ?? plan.days.flatMap((day: { meals: { items: Saved[] }[] }) =>
          day.meals.flatMap(meal => meal.items));
        return items.map(item => `${item.food_id}: ${(item.acknowledgements ?? [])
          .map(entry => entry.conflict).sort().join(", ")}`);
      };
      const reason = (food_id: string, conflict = "allergy:milk") =>
        ({ food_id, conflict, reason: "Confirmed with their doctor." });
      const others = [reason(twin.food_id as string), reason("paneer-plain")];
      const all = [reason(mix.id), reason(mix.id, "allergy:peanut"), ...others];
      const both = `${mix.id}: allergy:milk, allergy:peanut`;
      const everything = content([custom, twin, paneer], [custom]);
      const covered = [both, `${twin.food_id}: allergy:milk`, "paneer-plain: allergy:milk", both];
      assert.deepEqual(await save(everything, all), covered, key);

      // Nothing about the foods changed: a title-only save keeps every reason.
      assert.deepEqual(await save({}), covered, key);
      // One use removed: the remaining use keeps its reasons.
      assert.deepEqual(await save(content([twin, paneer], [custom]), all), [covered[1], covered[2], both], key);

      // Every use of the custom food was removed and added back before saving, so the app no
      // longer holds its reasons. The saved ones must not return; others stay.
      const dropped = [`${mix.id}: `, covered[1], covered[2], `${mix.id}: `];
      assert.deepEqual(await save(everything, others), dropped, key);
      const blocked = await act(id, "dietitian", "submit", version);
      assert.equal(blocked.status, 400, key);
      assert.match(blocked.body.error, /Allergy conflict: milk\./, key);
      assert.match(blocked.body.error, /Allergy conflict: peanut\./, key);

      // A new milk reason does not cover the peanut conflict.
      assert.deepEqual(await save(everything, [...others, reason(mix.id)]),
        [`${mix.id}: allergy:milk`, covered[1], covered[2], `${mix.id}: allergy:milk`], key);
      const peanutOnly = await act(id, "dietitian", "submit", version);
      assert.equal(peanutOnly.status, 400, key);
      assert.match(peanutOnly.body.error, /Allergy conflict: peanut\./, key);
      assert.doesNotMatch(peanutOnly.body.error, /Allergy conflict: milk\./, key);

      // Manual and catalogue foods added back follow the same rule. With no
      // reason left at all, the app omits the field.
      assert.deepEqual(await save(everything), [`${mix.id}: `, `${twin.food_id}: `, "paneer-plain: ",
        `${mix.id}: `], key);
      assert.equal((await act(id, "dietitian", "submit", version)).status, 400, key);

      // Removed in one save and added back in a later one.
      assert.deepEqual(await save(everything, all), covered, key);
      await save(content([rice], []));
      assert.deepEqual(await save(content([paneer], [])), ["paneer-plain: "], key);
      assert.equal((await act(id, "dietitian", "submit", version)).status, 400, key);

      // New reasons are stored, and submitting and publishing reuse them.
      assert.deepEqual(await save(everything, all), covered, key);
      await act(id, "dietitian", "submit", version).expect(200);
      await act(id, "staff", "publish", version).expect(200);

      // Revising the published plan follows the same rule.
      const revision = { ...everything, revision_reason: "Client follow-up." };
      assert.deepEqual(await save(revision, others), dropped, key);
    }
  });

  it("drops a reason once its conflict ends, so a returning conflict needs a new one", async () => {
    const intake = db.doc("client_intakes/client");
    const reason = { food_id: "paneer-plain", conflict: "allergy:milk", reason: "Confirmed with their doctor." };
    const item = { food_id: "paneer-plain", amount: 50 };
    for (const [key, foods] of Object.entries({
      days: { days: [{ meals: [{ title: "Lunch", items: [item] }] }] },
      flat: { food_items: [{ ...item, slot: { day: 1, meal: "lunch" } }] },
    })) {
      await intake.update({ allergies: ["Milk"] });
      const base = { title: `Ended ${key}`, description: "Allergy check.", draft: true };
      const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
        .send({ ...base, request_id: `ended-${key}`, ...foods, food_acknowledgements: [reason] }).expect(201);
      const id = created.body.data.plan.id as string;
      let version = created.body.data.plan.version as number;
      const save = async (content = {}) => {
        const { plan } = (await request(api).patch(planPath(id)).set(bearer("dietitian"))
          .send({ ...base, version, ...content }).expect(200)).body.data;
        version = plan.version;
        return (plan.food_items ?? plan.days[0].meals[0].items)[0].acknowledgements;
      };
      const kept = [{ conflict: reason.conflict, reason: reason.reason }];
      assert.deepEqual(await save(), kept, key);

      // The allergy is gone: even a reason the app still sends is not stored.
      await intake.update({ allergies: [] });
      assert.equal(await save({ ...foods, food_acknowledgements: [reason] }), undefined, key);
      await intake.update({ allergies: ["Milk"] });
      assert.equal(await save(), undefined, key);
      const blocked = await act(id, "dietitian", "submit", version);
      assert.equal(blocked.status, 400, key);
      assert.match(blocked.body.error, /Allergy conflict: milk\./, key);
      assert.deepEqual(await save({ ...foods, food_acknowledgements: [reason] }), kept, key);
      await act(id, "dietitian", "submit", version).expect(200);
    }
  });

  it("needs each timed 15-day food to carry its own reason after it is added back", async () => {
    await db.doc("client_intakes/client").update({ allergies: ["Milk"] });
    const milk = { conflict: "allergy:milk", reason: "Confirmed with their doctor." };
    const paneer = { name: "Paneer", portion: "50 g", allergen_tags: ["Milk"] };
    const days = (food: Record<string, unknown>) => Array.from({ length: 15 }, (_, index) => ({ day: index + 1,
      meals: [{ type: "breakfast", time: "07:00", foods: [food] }] }));
    const base = { title: "Timed removal", description: "Allergy check.", draft: true };
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ ...base, request_id: "timed-removal", days: days({ ...paneer, acknowledgements: [milk] }) })
      .expect(201);
    const id = created.body.data.plan.id as string;
    const save = (version: number, food: Record<string, unknown>) => request(api).patch(planPath(id))
      .set(bearer("dietitian")).send({ ...base, version, days: days(food) }).expect(200);
    let saved = await save(created.body.data.plan.version, paneer);
    assert.equal(saved.body.data.plan.days[0].meals[0].foods[0].acknowledgements, undefined);
    const blocked = await act(id, "dietitian", "submit", saved.body.data.plan.version);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Allergy conflict: milk\./);
    saved = await save(saved.body.data.plan.version, { ...paneer, acknowledgements: [milk] });
    await act(id, "dietitian", "submit", saved.body.data.plan.version).expect(200);
  });

  it("accepts a written reason for a Nepali-reported allergy against an English-tagged catalogue food", async () => {
    // The client wrote their allergy in Nepali; the catalogue tags paneer "milk".
    await db.doc("client_intakes/client").update({ allergies: ["दूध"] });
    const days = [{ meals: [{ title: "Snack", items: [{ food_id: "paneer-plain", amount: 50 }] }] }];
    const created = await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
      .send({ title: "Paneer snack", description: "Allergy check.", draft: true, request_id: "nepali-milk",
        days }).expect(201);
    const id = created.body.data.plan.id as string;
    const blocked = await act(id, "dietitian", "submit", 1);
    assert.equal(blocked.status, 400);
    assert.match(blocked.body.error, /Allergy conflict: milk\. .*acknowledge the warning with a written reason/);
    assert.equal((await db.doc(`diet_plans/${id}`).get()).get("status"), "draft");

    // The app names the same conflict ID as the server (DayPlanFoodChecks.conflicts).
    const reason = "Client tolerates paneer; confirmed with their doctor.";
    const saved = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Paneer snack", description: "Allergy check.", draft: true, version: 1, days,
        food_acknowledgements: [{ food_id: "paneer-plain", conflict: "allergy:milk", reason }] }).expect(200);
    assert.deepEqual(saved.body.data.plan.days[0].meals[0].items[0].acknowledgements,
      [{ conflict: "allergy:milk", reason }]);
    const version = saved.body.data.plan.version as number;
    await act(id, "dietitian", "submit", version).expect(200);
    await act(id, "staff", "publish", version).expect(200);

    // The client never sees the written reason.
    const published = await request(api).get(`/diet-plans/${id}`).set(bearer("client")).expect(200);
    assert(!JSON.stringify(published.body).includes(reason));
    assert.equal(published.body.data.diet_plan.days[0].meals[0].items[0].acknowledgements, undefined);
  });

  it("lists assigned clients with a plan count only, hidden without nutrition sharing", async () => {
    await db.doc("client_assignments/client").update({ staff_ids: ["staff"] });
    for (const requestId of ["count-1", "count-2"]) {
      await request(api).post("/clients/client/diet-plans").set(bearer("dietitian"))
        .send({ title: `Private title ${requestId}`, description: "Private notes.", draft: true,
          request_id: requestId, days: [{ meals: [{ title: "Breakfast", items: [
            { food_id: "manual-porridge01", name: "Private typed food", unit: "bowl", amount: 1 }] }] }] })
        .expect(201);
    }
    // Another client's plans are never counted or listed.
    await db.doc("diet_plans/other-plan").set({ client_id: "other-client", status: "draft", title: "Other" });
    const rows = async (uid: string) =>
      (await request(api).get("/clients/assigned").set(bearer(uid)).expect(200)).body.data.clients;
    for (const uid of ["dietitian", "staff"]) {
      const listed = await rows(uid);
      assert.deepEqual(listed.map((row: { id: string }) => row.id), ["client"], uid);
      assert.equal(listed[0].plan_count, 2, uid);
      const text = JSON.stringify(listed);
      for (const secret of ["Private title", "Private notes", "Private typed food", "porridge"]) {
        assert(!text.includes(secret), `${uid} ${secret}`);
      }
    }
    await request(api).get("/clients/assigned").set(bearer("client")).expect(403);

    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: false });
    for (const uid of ["dietitian", "staff"]) {
      const [row] = await rows(uid);
      assert.equal(row.plan_count, null, uid);
    }
  });
});
