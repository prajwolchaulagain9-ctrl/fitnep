import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import request from "supertest";
import { planFoodDetails } from "../src/food_catalogue";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { createFitnepDependencies } from "../src/api_factory";

// Fictional accounts and meals only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Dietitian meal library with real Firebase emulators", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";
  const users = { "dietitian-a": "dietitian", "dietitian-b": "dietitian", admin: "admin", staff: "staff", client: "client" } as const;

  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "meal-library");
    auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  beforeEach(async () => {
    const reset = await Promise.all([
      fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" }),
      fetch(`http://${firestoreHost}/emulator/v1/projects/demo-fitnep/databases/(default)/documents`, { method: "DELETE" }),
    ]);
    assert(reset.every(result => result.ok));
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
  const meal = (title = "Test oats breakfast", overrides: Record<string, unknown> = {}) => ({
    title, meal_type: "breakfast", note: "Soak oats overnight",
    items: [{ food_id: "oatmeal-cooked-water", amount: 150 }, { food_id: "dudh-cow", amount_text: "1 cup / 250 ml" }],
    ...overrides,
  });
  const create = (uid: string, requestId: string, body: Record<string, unknown> = meal()) =>
    request(api).post("/meal-library").set(bearer(uid)).send({ ...body, request_id: requestId });
  const list = (uid: string, query: Record<string, string> = {}) =>
    request(api).get("/meal-library").set(bearer(uid)).query(query);
  const libraryEvents = async () => (await db.collection("audit_events")
    .where("target_type", "==", "meal_library_item").get()).docs.map(doc => doc.data());
  const summary = async (uid: string) => (await db.doc(`users/${uid}/meal_library_state/summary`).get()).data();

  it("creates, lists, updates, archives and restores a meal with one content-free audit event per change", async () => {
    const created = await create("dietitian-a", "create-1").expect(201);
    const saved = created.body.data.meal;
    assert.equal(saved.revision, 1);
    assert.equal(saved.status, "active");
    assert.equal(saved.note, "Soak oats overnight");
    assert.deepEqual(saved.items, [
      { food_id: "oatmeal-cooked-water", amount: 150,
        ...planFoodDetails(foodCatalogueSeed.find(food => food.id === "oatmeal-cooked-water")!) },
      { food_id: "dudh-cow", amount_text: "1 cup / 250 ml",
        ...planFoodDetails(foodCatalogueSeed.find(food => food.id === "dudh-cow")!) },
    ]);
    assert.equal(saved.owner_id, undefined);
    assert.equal(saved.request_fingerprint, undefined);

    const listed = await list("dietitian-a").expect(200);
    assert.deepEqual(listed.body.data.meals, [saved]);
    assert.deepEqual(listed.body.data.counts, { active: 1, archived: 0 });
    assert.deepEqual(listed.body.data.limits, { active_max: 200, archived_max: 200 });

    const updated = await request(api).patch(`/meal-library/${saved.id}`).set(bearer("dietitian-a"))
      .send({ ...meal("Test dal lunch", { meal_type: "lunch", note: undefined,
        items: [{ food_id: "dal-cooked", amount: 25 }] }), revision: 1 }).expect(200);
    assert.equal(updated.body.data.meal.revision, 2);
    assert.equal(updated.body.data.meal.title, "Test dal lunch");
    assert.equal(updated.body.data.meal.note, null);

    const archived = await request(api).post(`/meal-library/${saved.id}/archive`).set(bearer("dietitian-a"))
      .send({ revision: 2 }).expect(200);
    assert.equal(archived.body.data.meal.status, "archived");
    assert(archived.body.data.meal.archived_at);
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.meals, []);
    assert.equal((await list("dietitian-a", { status: "archived" }).expect(200)).body.data.meals.length, 1);
    await request(api).patch(`/meal-library/${saved.id}`).set(bearer("dietitian-a"))
      .send({ ...meal(), revision: 3 }).expect(400);

    const restored = await request(api).post(`/meal-library/${saved.id}/restore`).set(bearer("dietitian-a"))
      .send({ revision: 3 }).expect(200);
    assert.equal(restored.body.data.meal.status, "active");
    assert.equal(restored.body.data.meal.archived_at, null);
    assert.equal(restored.body.data.meal.revision, 4);

    const events = await libraryEvents();
    assert.deepEqual(events.map(event => [event.action, event.revision, event.status]).sort(), [
      ["meal_library.archived", 3, "archived"], ["meal_library.created", 1, "active"],
      ["meal_library.restored", 4, "active"], ["meal_library.updated", 2, "active"],
    ]);
    for (const event of events) {
      assert.equal(event.actor_id, "dietitian-a");
      assert.equal(event.actor_role, "dietitian");
      assert.equal(event.target_id, saved.id);
      assert.equal(event.client_id, undefined);
      assert(!JSON.stringify(event).includes("Test dal lunch"));
      assert(!JSON.stringify(event).includes("oatmeal"));
    }
    const all = (await db.collection("audit_events").get()).docs.map(doc => doc.data());
    assert(!all.some(event => event.action === "health.read"));
    // The counter matches the stored meals.
    const stored = (await db.collection("users/dietitian-a/meal_library").get()).docs;
    assert.deepEqual(await summary("dietitian-a"), { ...(await summary("dietitian-a")),
      active_count: stored.filter(doc => doc.get("status") === "active").length,
      archived_count: stored.filter(doc => doc.get("status") === "archived").length });
  });

  it("returns the same 404 for a random meal ID and another dietitian's meal, changing nothing", async () => {
    const other = (await create("dietitian-b", "b-meal").expect(201)).body.data.meal;
    const before = (await db.doc(`users/dietitian-b/meal_library/${other.id}`).get()).data();
    const beforeEvents = (await libraryEvents()).length;
    const responses: string[] = [];
    for (const id of [other.id, "a".repeat(64), "missing-meal"]) {
      for (const [path, send] of [
        [`/meal-library/${id}`, { ...meal("Taken over"), revision: 1 }],
        [`/meal-library/${id}/archive`, { revision: 1 }],
        [`/meal-library/${id}/restore`, { revision: 1 }],
      ] as const) {
        const call = path.endsWith(id) ? request(api).patch(path) : request(api).post(path);
        const response = await call.set(bearer("dietitian-a")).send(send);
        assert.equal(response.status, 404, path);
        responses.push(response.text);
      }
    }
    assert.equal(new Set(responses).size, 1);
    assert.deepEqual(JSON.parse(responses[0]!), { error: "Saved meal not found." });
    assert.deepEqual((await db.doc(`users/dietitian-b/meal_library/${other.id}`).get()).data(), before);
    assert.equal((await libraryEvents()).length, beforeEvents);
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.meals, []);
    assert.equal((await list("dietitian-b").expect(200)).body.data.meals.length, 1);
    await request(api).patch("/meal-library/bad%20id").set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
  });

  it("refuses other roles, deactivated and re-roled dietitians", async () => {
    for (const uid of ["admin", "staff", "client"]) {
      await list(uid).expect(403);
      await create(uid, "denied").expect(403);
    }
    await create("dietitian-a", "ok").expect(201);
    // An admin changes the role; the same unexpired token loses access.
    await request(api).patch("/admin/users/dietitian-a").set(bearer("admin")).send({ role: "staff" }).expect(200);
    await list("dietitian-a").expect(403);
    await create("dietitian-a", "after-change").expect(403);
    await request(api).post("/meal-library/any/archive").set(bearer("dietitian-a")).send({ revision: 1 }).expect(403);
    await db.doc("users/dietitian-b").update({ account_status: "inactive" });
    await list("dietitian-b").expect(403);
    await create("dietitian-b", "inactive").expect(403);
    assert.equal((await db.collection("users/dietitian-b/meal_library").get()).size, 0);
  });

  it("uses only the owner's custom foods and never trusts sent food details", async () => {
    const food = (await request(api).post("/food-catalogue/custom").set(bearer("dietitian-b")).send({
      name: "Test millet bar", standard_portion_size: 40, standard_portion_unit: "g",
      calories_kcal: 160, protein_g: 4, carbohydrates_g: 28, fat_g: 4, allergen_tags: [],
    }).expect(201)).body.data.food;
    await create("dietitian-a", "foreign-food", meal("Test snack", { meal_type: "snack",
      items: [{ food_id: food.id, amount: 40 }] })).expect(400);
    const own = await create("dietitian-b", "own-food", meal("Test snack", { meal_type: "snack",
      items: [{ food_id: food.id, amount: 40 }] })).expect(201);
    assert.equal(own.body.data.meal.items[0].name, "Test millet bar");
    await create("dietitian-a", "forged", meal("Test", {
      items: [{ food_id: "dal-cooked", amount: 25, name: "Forged", nutrition: { calories_kcal: 0 } }] })).expect(400);
    await create("dietitian-a", "client-field", { ...meal(), client_id: "client" }).expect(400);
  });

  it("rejects contact details in names, notes and text quantities", async () => {
    for (const body of [meal("Call 980-000-0000"), meal("Test", { note: "Mail test.client@example.com" }),
      meal("Test", { items: [{ food_id: "dal-cooked", amount_text: "phone 9800000000" }] })]) {
      const response = await create("dietitian-a", `contact-${Math.random().toString(36).slice(2)}`, body).expect(400);
      assert.doesNotMatch(response.body.error, /980|example/);
    }
    await create("dietitian-a", "quantities", meal("Test 1400-1500 kcal day", {
      note: "Drink 2.5-3 litres; walk 15-20 minutes; eat at 7:30",
      items: [{ food_id: "dal-cooked", amount_text: "120-150 g cooked" }] })).expect(201);
    assert.equal((await db.collection("users/dietitian-a/meal_library").get()).size, 1);
  });

  it("makes creation retries idempotent and refuses stale revisions", async () => {
    const first = await create("dietitian-a", "retry").expect(201);
    const second = await create("dietitian-a", "retry").expect(201);
    assert.deepEqual(second.body.data.meal, first.body.data.meal);
    await create("dietitian-a", "retry", meal("Different meal")).expect(400);
    assert.equal((await db.collection("users/dietitian-a/meal_library").get()).size, 1);
    assert.equal((await summary("dietitian-a"))?.active_count, 1);
    assert.equal((await libraryEvents()).length, 1);

    const id = first.body.data.meal.id;
    await request(api).patch(`/meal-library/${id}`).set(bearer("dietitian-a")).send({ ...meal("Edit"), revision: 1 }).expect(200);
    await request(api).patch(`/meal-library/${id}`).set(bearer("dietitian-a")).send({ ...meal("Stale"), revision: 1 }).expect(400);
    await request(api).post(`/meal-library/${id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
    await request(api).post(`/meal-library/${id}/archive`).set(bearer("dietitian-a")).send({ revision: 2 }).expect(200);
    // A replay after a lost response returns the archived meal without a second event.
    const replay = await request(api).post(`/meal-library/${id}/archive`).set(bearer("dietitian-a")).send({ revision: 2 }).expect(200);
    assert.equal(replay.body.data.meal.revision, 3);
    assert.equal((await libraryEvents()).filter(event => event.action === "meal_library.archived").length, 1);
    assert.equal((await summary("dietitian-a"))?.archived_count, 1);
  });

  it("enforces the active and archive limits, also for parallel requests", async () => {
    await db.doc("users/dietitian-a/meal_library_state/summary").set({ active_count: 199, archived_count: 0 });
    const results = await Promise.all(["p1", "p2", "p3"].map(id => create("dietitian-a", id, meal(`Test ${id}`))));
    assert.deepEqual(results.map(result => result.status).sort(), [201, 400, 400]);
    assert.equal((await summary("dietitian-a"))?.active_count, 200);
    const full = await create("dietitian-a", "p4").expect(400);
    assert.match(full.body.error, /full \(200 meals\)/);

    const saved = results.find(result => result.status === 201)!.body.data.meal;
    await db.doc("users/dietitian-a/meal_library_state/summary").update({ archived_count: 200 });
    await request(api).post(`/meal-library/${saved.id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
    await db.doc("users/dietitian-a/meal_library_state/summary").update({ archived_count: 0 });
    await request(api).post(`/meal-library/${saved.id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(200);
    await db.doc("users/dietitian-a/meal_library_state/summary").update({ active_count: 200 });
    await request(api).post(`/meal-library/${saved.id}/restore`).set(bearer("dietitian-a")).send({ revision: 2 }).expect(400);
  });

  it("filters by meal type and status", async () => {
    await create("dietitian-a", "b1", meal("Test breakfast")).expect(201);
    await create("dietitian-a", "l1", meal("Test lunch", { meal_type: "lunch" })).expect(201);
    await create("dietitian-a", "e1", meal("Test early drink", { meal_type: "early_morning" })).expect(201);
    const lunch = await list("dietitian-a", { meal_type: "lunch" }).expect(200);
    assert.deepEqual(lunch.body.data.meals.map((entry: { title: string }) => entry.title), ["Test lunch"]);
    const all = await list("dietitian-a").expect(200);
    assert.deepEqual(all.body.data.meals.map((entry: { title: string }) => entry.title),
      ["Test breakfast", "Test early drink", "Test lunch"]);
    await list("dietitian-a", { meal_type: "brunch" }).expect(400);
    await list("dietitian-a", { status: "deleted" }).expect(400);
  });

  it("denies direct Firestore access to library documents for every account", async () => {
    const id = (await create("dietitian-a", "direct").expect(201)).body.data.meal.id;
    const base = `http://${firestoreHost}/v1/projects/demo-fitnep/databases/(default)/documents/users/dietitian-a`;
    for (const uid of ["dietitian-a", "dietitian-b", "admin"]) {
      const headers = { Authorization: "Bearer " + tokens[uid], "Content-Type": "application/json" };
      for (const path of [`meal_library/${id}`, "meal_library_state/summary", "meal_library/forged"]) {
        for (const method of ["GET", "PATCH", "DELETE"]) {
          const response = await fetch(`${base}/${path}`, { method, headers,
            ...(method === "PATCH" ? { body: JSON.stringify({ fields: { title: { stringValue: "Forged" } } }) } : {}) });
          assert.equal(response.status, 403, `${uid} ${method} ${path}`);
        }
      }
      const listed = await fetch(`${base}/meal_library`, { headers });
      assert.equal(listed.status, 403);
    }
    assert.equal((await db.doc(`users/dietitian-a/meal_library/${id}`).get()).get("title"), "Test oats breakfast");
    assert.equal((await db.doc("users/dietitian-a/meal_library/forged").get()).exists, false);
  });
});
