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
import { resetFirestoreEmulator } from "./reset_firestore_emulator";
import { SupportChatService } from "../src/support_chat";
import {
  firstValidPublication, intakeHistoryFields, planHistoryFields, planVersionHistoryFields,
} from "../src/support_chat_unlock";
import { FirestoreAuditWriter } from "../src/audit";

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
      description: "General dietary guidance.", draft: true, version: 1, days: fifteenDays() }).expect(200);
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

    await request(api).get("/clients/other-client/diet-plans").set(bearer("other-client")).expect(200);
    await request(api).get(plansPath).set(bearer("other-client")).expect(403);
    await request(api).get(detailPath).set(bearer("other-client")).expect(403);

    edited[0]!.meals[0]!.note = "Unpublished breakfast note";
    edited[0]!.meals[0]!.time = "08:30";
    edited[0]!.meals.pop();
    edited[0]!.meals.reverse();
    const revised = await request(api).patch(planPath(id)).set(bearer("dietitian"))
      .send({ title: "Unpublished revision", draft: true, version: 2, days: edited }).expect(200);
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
