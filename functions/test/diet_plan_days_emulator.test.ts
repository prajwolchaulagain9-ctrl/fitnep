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
import { firstValidPublication } from "../src/support_chat_unlock";
import { FirestoreAuditWriter } from "../src/audit";
import { createCustomFood } from "../src/custom_foods";
import { AuthenticatedUser } from "../src/domain";

function catalogueDetails(foodId: string) {
  return planFoodDetails(foodCatalogueSeed.find(food => food.id === foodId)!);
}

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given a day-wise diet plan, when it moves through review, then publication and food safety rules apply", () => {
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

  // Support Chat unlock: recorded by plan publication, never by a later chat request.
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

  // Publishing the first plan opens the chat for good. Later plans must not move that date or create a second
  // conversation.
  it("Given a locked Support Chat, when valid plans are published, then only the first publication sets the unlock time", async () => {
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

  // While a revision is written or reviewed, the client keeps seeing the published plan and never unapproved
  // advice.
  it("Given a revised plan, when reviewers return and publish it, then drafts stay private", async () => {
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

  // A reason belongs to a food in this plan. Once every use was removed, adding the food again is a new
  // decision and needs a new reason.
  it("Given a food removed from every meal, when it is added back, then both layouts require a new reason", async () => {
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
});
