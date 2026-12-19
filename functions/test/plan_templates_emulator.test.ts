import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { createFitnepDependencies } from "../src/api_factory";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

// Shared plan templates: ownership is enforced by the server. Fictional
// accounts and content only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Shared plan templates with real Firebase emulators", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";
  const users = { "dietitian-a": "dietitian", "dietitian-b": "dietitian", admin: "admin", staff: "staff",
    client: "client" } as const;

  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "plan-templates");
    auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" });
    assert(reset.ok);
    await resetFirestoreEmulator(firestoreHost!);
    for (const [uid, role] of Object.entries(users)) {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, password, emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      const signedIn = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }),
      });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
  });
  after(() => deleteApp(app));

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const days = (count: number, title = "Breakfast") => Array.from({ length: count }, () => ({ meals: [
    { title: "Early Morning", items: [{ food_id: "dudh-cow", amount_text: "1 cup" }] },
    { title, time: "08:00", note: "Cook without oil.", items: [{ food_id: "oatmeal-cooked-water", amount: 150 }] },
  ] }));
  const body = (title = "Test 7-day template", overrides: Record<string, unknown> = {}) =>
    ({ title, description: "Fictional template.", days: days(7), ...overrides });
  const create = (uid: string, requestId: string, content: Record<string, unknown> = body()) =>
    request(api).post("/plan-templates").set(bearer(uid)).send({ ...content, request_id: requestId });
  const list = (uid: string, query: Record<string, string> = {}) =>
    request(api).get("/plan-templates").set(bearer(uid)).query(query);
  const events = async () => (await db.collection("audit_events")
    .where("target_type", "==", "plan_template").get()).docs.map(doc => doc.data());

  it("lets the creator create, view, edit and delete, with content-free audit events", async () => {
    const created = (await create("dietitian-a", "t-1").expect(201)).body.data.template;
    assert.equal(created.is_owner, true);
    assert.equal(created.day_count, 7);
    assert.equal(created.meal_count, 14);
    assert.equal(created.owner_name.length > 0, true);
    assert.equal(created.days[0].meals[1].items[0].name.length > 0, true);
    // A retry with the same request ID returns the same template.
    assert.equal((await create("dietitian-a", "t-1").expect(201)).body.data.template.id, created.id);
    await create("dietitian-a", "t-1", body("Different")).expect(400);

    const fetched = (await request(api).get(`/plan-templates/${created.id}`).set(bearer("dietitian-a"))
      .expect(200)).body.data.template;
    assert.deepEqual(fetched, created);
    const edited = (await request(api).patch(`/plan-templates/${created.id}`).set(bearer("dietitian-a"))
      .send({ ...body("Test 30-day template", { days: days(30, "Custom brunch") }), revision: 1 })
      .expect(200)).body.data.template;
    assert.equal(edited.revision, 2);
    assert.equal(edited.day_count, 30);
    assert.equal(edited.days[29].meals[1].title, "Custom brunch");
    await request(api).patch(`/plan-templates/${created.id}`).set(bearer("dietitian-a"))
      .send({ ...body(), revision: 1 }).expect(400);

    await request(api).post(`/plan-templates/${created.id}/delete`).set(bearer("dietitian-a"))
      .send({ revision: 2 }).expect(200);
    await request(api).get(`/plan-templates/${created.id}`).set(bearer("dietitian-a")).expect(404);
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.templates, []);
    assert.equal((await db.doc("users/dietitian-a/plan_template_state/summary").get()).get("template_count"), 0);

    const audit = await events();
    assert.deepEqual(audit.map(event => event.action).sort(),
      ["plan_template.created", "plan_template.deleted", "plan_template.updated"]);
    for (const event of audit) {
      assert.equal(event.actor_id, "dietitian-a");
      assert.equal(event.target_id, created.id);
      const text = JSON.stringify(event);
      for (const content of ["Test 7-day", "Test 30-day", "brunch", "oatmeal", "Cook without"]) {
        assert(!text.includes(content), content);
      }
    }
  });

  it("lets other dietitians view, use and duplicate but never edit or delete the original", async () => {
    const original = (await create("dietitian-a", "shared").expect(201)).body.data.template;
    const stored = (await db.doc(`plan_templates/${original.id}`).get()).data();

    const listed = (await list("dietitian-b").expect(200)).body.data.templates;
    assert.equal(listed.length, 1);
    assert.equal(listed[0].is_owner, false);
    assert.equal(listed[0].days, undefined);
    const seen = (await request(api).get(`/plan-templates/${original.id}`).set(bearer("dietitian-b"))
      .expect(200)).body.data.template;
    assert.equal(seen.is_owner, false);
    assert.deepEqual(seen.days, original.days);

    const edit = await request(api).patch(`/plan-templates/${original.id}`).set(bearer("dietitian-b"))
      .send({ ...body("Taken over"), revision: 1 }).expect(403);
    assert.match(edit.body.error, /Only the dietitian who created this template can edit it/);
    const remove = await request(api).post(`/plan-templates/${original.id}/delete`).set(bearer("dietitian-b"))
      .send({ revision: 1 }).expect(403);
    assert.match(remove.body.error, /can delete it/);
    // No route moves ownership.
    await request(api).post(`/plan-templates/${original.id}/transfer`).set(bearer("admin")).send({}).expect(404);
    await request(api).delete(`/plan-templates/${original.id}`).set(bearer("dietitian-a")).expect(404);
    for (const field of ["owner_id", "owner_name"]) {
      await request(api).patch(`/plan-templates/${original.id}`).set(bearer("dietitian-a"))
        .send({ ...body(), revision: 1, [field]: "dietitian-b" }).expect(400);
    }
    assert.deepEqual((await db.doc(`plan_templates/${original.id}`).get()).data(), stored);

    const copy = (await request(api).post(`/plan-templates/${original.id}/duplicate`).set(bearer("dietitian-b"))
      .send({ request_id: "copy-1" }).expect(201)).body.data.template;
    assert.notEqual(copy.id, original.id);
    assert.equal(copy.is_owner, true);
    assert.equal(copy.title, "Copy of Test 7-day template");
    assert.equal(copy.source_template_id, original.id);
    assert.deepEqual(copy.days, original.days);
    const copyEdited = (await request(api).patch(`/plan-templates/${copy.id}`).set(bearer("dietitian-b"))
      .send({ ...body("B's own version", { days: days(15) }), revision: 1 }).expect(200)).body.data.template;
    assert.equal(copyEdited.day_count, 15);
    // The original is unchanged by the copy's edit.
    assert.deepEqual((await db.doc(`plan_templates/${original.id}`).get()).data(), stored);
    assert.equal((await list("dietitian-b", { owner: "me" }).expect(200)).body.data.templates.length, 1);
    assert.equal((await list("dietitian-a").expect(200)).body.data.templates.length, 2);
  });

  it("keeps an inactive creator's templates usable and lets no other role in", async () => {
    const original = (await create("dietitian-a", "inactive").expect(201)).body.data.template;
    await db.doc("users/dietitian-a").update({ account_status: "inactive" });
    await list("dietitian-a").expect(403);
    const seen = (await list("dietitian-b").expect(200)).body.data.templates;
    assert.deepEqual(seen.map((item: { id: string }) => item.id), [original.id]);
    await request(api).get(`/plan-templates/${original.id}`).set(bearer("dietitian-b")).expect(200);
    await request(api).post(`/plan-templates/${original.id}/duplicate`).set(bearer("dietitian-b"))
      .send({ request_id: "from-inactive" }).expect(201);
    for (const uid of ["admin", "staff", "client"]) {
      await list(uid).expect(403);
      await create(uid, "denied").expect(403);
      await request(api).get(`/plan-templates/${original.id}`).set(bearer(uid)).expect(403);
      await request(api).patch(`/plan-templates/${original.id}`).set(bearer(uid)).send({ revision: 1 }).expect(403);
      await request(api).post(`/plan-templates/${original.id}/delete`).set(bearer(uid))
        .send({ revision: 1 }).expect(403);
    }
  });

  it("refuses custom foods and contact details, and never trusts sent food details", async () => {
    const food = (await request(api).post("/food-catalogue/custom").set(bearer("dietitian-a")).send({
      name: "Test millet flakes", standard_portion_size: 30, standard_portion_unit: "g",
      calories_kcal: 110, protein_g: 3, carbohydrates_g: 22, fat_g: 1, allergen_tags: [],
    }).expect(201)).body.data.food;
    const custom = await create("dietitian-a", "custom", body("Test", { days: [{ meals: [
      { title: "Lunch", items: [{ food_id: food.id, amount: 30 }] }] }] })).expect(400);
    assert.match(custom.body.error, /catalogue foods only/);
    // Manually added foods stay in client plans (owner decision 2026-12-18).
    const typed = await create("dietitian-a", "manual", body("Test", { days: [{ meals: [{ title: "Lunch",
      items: [{ food_id: "manual-porridge01", name: "Millet porridge", unit: "bowl", amount: 1 }] }] }] }))
      .expect(400);
    assert.match(typed.body.error, /Remove manually added foods before saving/);
    await create("dietitian-a", "contact", body("Call 9800000000")).expect(400);
    await create("dietitian-a", "forged", body("Test", { days: [{ meals: [{ title: "Lunch",
      items: [{ food_id: "dal-cooked", amount: 25, name: "Forged", nutrition: { calories_kcal: 0 } }] }] }] }))
      .expect(400);
    await create("dietitian-a", "client-field", { ...body(), client_id: "client" }).expect(400);
    assert.equal((await db.collection("plan_templates").get()).size, 0);
  });

  it("gives client plans made from a template their own copy that later template changes never touch", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian-b", version: 1,
      assigned_at: new Date().toISOString(), assigned_by_id: "admin",
      team_member_ids: ["staff"], team_member_role_revisions: { staff: 0 },
    });
    await db.doc("client_intakes/client").set({ client_id: "client", version: 1, status: "submitted", allergies: [],
      submitted_at: Timestamp.fromMillis(Date.now() - 3_600_000) });
    await new FirestorePrivacyAcceptanceStore(db).recordForClient("client", {
      age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("client", { shareNutritionRecords: true });

    const original = (await create("dietitian-a", "for-client").expect(201)).body.data.template;
    const used = (await request(api).get(`/plan-templates/${original.id}`).set(bearer("dietitian-b"))
      .expect(200)).body.data.template;
    // The app sends the template's food selections as a new client draft.
    const selections = used.days.map((day: { meals: { title: string; time?: string; note?: string;
      items: { food_id: string; amount?: number; amount_text?: string }[] }[] }) => ({
      meals: day.meals.map(meal => ({ title: meal.title, ...(meal.time ? { time: meal.time } : {}),
        ...(meal.note ? { note: meal.note } : {}),
        items: meal.items.map(item => ({ food_id: item.food_id,
          ...(item.amount === undefined ? { amount_text: item.amount_text } : { amount: item.amount }) })) })),
    }));
    const plan = (await request(api).post("/clients/client/diet-plans").set(bearer("dietitian-b"))
      .send({ title: used.title, description: "", draft: true, days: selections, request_id: "plan-1" })
      .expect(201)).body.data.plan;
    const planBefore = (await db.doc(`diet_plans/${plan.id}`).get()).data()!;
    assert.equal(planBefore.days.length, 7);
    assert.equal(planBefore.template_id, undefined);

    await request(api).patch(`/plan-templates/${original.id}`).set(bearer("dietitian-a"))
      .send({ ...body("Changed", { days: days(3, "Changed meal") }), revision: 1 }).expect(200);
    assert.deepEqual((await db.doc(`diet_plans/${plan.id}`).get()).data()!.days, planBefore.days);
    await request(api).post(`/plan-templates/${original.id}/delete`).set(bearer("dietitian-a"))
      .send({ revision: 2 }).expect(200);
    const after = (await db.doc(`diet_plans/${plan.id}`).get()).data()!;
    assert.deepEqual(after.days, planBefore.days);
    assert.equal(after.title, "Test 7-day template");
  });
});
