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

// US21 Phase 4. Fictional accounts, foods and lists only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given dietitian exchange lists, when accounts manage or query them, then ownership and revision rules apply", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";
  const users = { "dietitian-a": "dietitian", "dietitian-b": "dietitian", admin: "admin", staff: "staff", client: "client" } as const;

  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "exchange-lists");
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
  const seed = (id: string) => planFoodDetails(foodCatalogueSeed.find(food => food.id === id)!);
  const exchange = (name = "Test cereal alternatives", overrides: Record<string, unknown> = {}) => ({
    name, description: "Dietitian-chosen cereal portions.", food_group: "cereals_grains",
    items: [{ food_id: "bhat-cooked", amount: 150 }, { food_id: "chiura-taichin", amount_text: "1 cup / 40 g" }],
    ...overrides,
  });
  const create = (uid: string, requestId: string, body: Record<string, unknown> = exchange()) =>
    request(api).post("/exchange-lists").set(bearer(uid)).send({ ...body, request_id: requestId });
  const list = (uid: string, query: Record<string, string> = {}) =>
    request(api).get("/exchange-lists").set(bearer(uid)).query(query);
  const listEvents = async () => (await db.collection("audit_events")
    .where("target_type", "==", "exchange_list").get()).docs.map(doc => doc.data());
  const summary = async (uid: string) => (await db.doc(`users/${uid}/exchange_list_state/summary`).get()).data();

  it("Given an exchange list, when its owner creates, lists, edits, archives and restores it, then audit events omit content", async () => {
    const created = await create("dietitian-a", "create-1").expect(201);
    const saved = created.body.data.list;
    assert.equal(saved.revision, 1);
    assert.equal(saved.status, "active");
    assert.equal(saved.food_group, "cereals_grains");
    assert.deepEqual(saved.items, [
      { food_id: "bhat-cooked", amount: 150, ...seed("bhat-cooked") },
      { food_id: "chiura-taichin", amount_text: "1 cup / 40 g", ...seed("chiura-taichin") },
    ]);
    // Only the stored choices: no owner, fingerprint, totals or equivalence.
    assert.deepEqual(Object.keys(saved).sort(), ["archived_at", "created_at", "description", "food_group", "id",
      "items", "name", "revision", "status", "updated_at"]);

    const listed = await list("dietitian-a").expect(200);
    assert.deepEqual(listed.body.data.lists, [saved]);
    assert.deepEqual(listed.body.data.counts, { active: 1, archived: 0 });
    assert.deepEqual(listed.body.data.limits, { active_max: 100, archived_max: 100 });

    const updated = await request(api).patch(`/exchange-lists/${saved.id}`).set(bearer("dietitian-a"))
      .send({ ...exchange("Test nut alternatives", { food_group: undefined, description: "Pick one portion.",
        items: [{ food_id: "peanuts-roasted", amount: 20 }, { food_id: "walnut-kernels", amount: 15 }] }),
      revision: 1 }).expect(200);
    const edited = updated.body.data.list;
    assert.equal(edited.revision, 2);
    assert.equal(edited.food_group, null);
    // Allergen tags come from the catalogue.
    assert.deepEqual(edited.items[0].allergen_tags, ["peanut"]);
    assert.deepEqual(edited.items[0], { food_id: "peanuts-roasted", amount: 20, ...seed("peanuts-roasted") });

    const archived = await request(api).post(`/exchange-lists/${saved.id}/archive`).set(bearer("dietitian-a"))
      .send({ revision: 2 }).expect(200);
    assert.equal(archived.body.data.list.status, "archived");
    assert(archived.body.data.list.archived_at);
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.lists, []);
    assert.equal((await list("dietitian-a", { status: "archived" }).expect(200)).body.data.lists.length, 1);
    const blocked = await request(api).patch(`/exchange-lists/${saved.id}`).set(bearer("dietitian-a"))
      .send({ ...exchange(), revision: 3 }).expect(400);
    assert.match(blocked.body.error, /Restore this exchange list/);

    const restored = await request(api).post(`/exchange-lists/${saved.id}/restore`).set(bearer("dietitian-a"))
      .send({ revision: 3 }).expect(200);
    assert.equal(restored.body.data.list.status, "active");
    assert.equal(restored.body.data.list.archived_at, null);
    assert.equal(restored.body.data.list.revision, 4);

    const events = await listEvents();
    assert.deepEqual(events.map(event => [event.action, event.revision, event.status]).sort(), [
      ["exchange_list.archived", 3, "archived"], ["exchange_list.created", 1, "active"],
      ["exchange_list.restored", 4, "active"], ["exchange_list.updated", 2, "active"],
    ]);
    for (const event of events) {
      assert.equal(event.actor_id, "dietitian-a");
      assert.equal(event.actor_role, "dietitian");
      assert.equal(event.target_id, saved.id);
      assert.equal(event.client_id, undefined);
      const text = JSON.stringify(event);
      for (const content of ["Test nut", "Test cereal", "peanut", "bhat", "Pick one"]) {
        assert(!text.includes(content), content);
      }
    }
    const stored = (await db.collection("users/dietitian-a/exchange_lists").get()).docs;
    assert.equal((await summary("dietitian-a"))?.active_count, stored.filter(doc => doc.get("status") === "active").length);
    assert.equal((await summary("dietitian-a"))?.archived_count, 0);
    const document = stored[0]!.data();
    assert.deepEqual(Object.keys(document).sort(), ["archived_at", "created_at", "description", "food_group", "items",
      "name", "owner_id", "request_fingerprint", "revision", "status", "updated_at"]);
  });

  it("Given an unknown or foreign list ID, when a dietitian requests it, then both return 404 without changes", async () => {
    const other = (await create("dietitian-b", "b-list").expect(201)).body.data.list;
    const before = (await db.doc(`users/dietitian-b/exchange_lists/${other.id}`).get()).data();
    const beforeEvents = (await listEvents()).length;
    const responses: string[] = [];
    for (const id of [other.id, "a".repeat(64), "missing-list"]) {
      for (const [path, send] of [
        [`/exchange-lists/${id}`, { ...exchange("Taken over"), revision: 1 }],
        [`/exchange-lists/${id}/archive`, { revision: 1 }],
        [`/exchange-lists/${id}/restore`, { revision: 1 }],
      ] as const) {
        const call = path.endsWith(id) ? request(api).patch(path) : request(api).post(path);
        const response = await call.set(bearer("dietitian-a")).send(send);
        assert.equal(response.status, 404, path);
        responses.push(response.text);
      }
    }
    assert.equal(new Set(responses).size, 1);
    assert.deepEqual(JSON.parse(responses[0]!), { error: "Exchange list not found." });
    assert.deepEqual((await db.doc(`users/dietitian-b/exchange_lists/${other.id}`).get()).data(), before);
    assert.equal((await listEvents()).length, beforeEvents);
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.lists, []);
    assert.equal((await list("dietitian-b").expect(200)).body.data.lists.length, 1);
    await request(api).patch("/exchange-lists/bad%20id").set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
    await request(api).delete(`/exchange-lists/${other.id}`).set(bearer("dietitian-b")).expect(404);
  });

  it("Given a non-dietitian or inactive or reassigned account, when it requests exchange lists, then access is denied", async () => {
    for (const uid of ["admin", "staff", "client"]) {
      await list(uid).expect(403);
      await create(uid, "denied").expect(403);
      await request(api).patch("/exchange-lists/any").set(bearer(uid)).send({ revision: 1 }).expect(403);
      await request(api).post("/exchange-lists/any/restore").set(bearer(uid)).send({ revision: 1 }).expect(403);
    }
    await create("dietitian-a", "ok").expect(201);
    await request(api).patch("/admin/users/dietitian-a").set(bearer("admin")).send({ role: "staff" }).expect(200);
    await list("dietitian-a").expect(403);
    await create("dietitian-a", "after-change").expect(403);
    await request(api).post("/exchange-lists/any/archive").set(bearer("dietitian-a")).send({ revision: 1 }).expect(403);
    await db.doc("users/dietitian-b").update({ account_status: "inactive" });
    await list("dietitian-b").expect(403);
    await create("dietitian-b", "inactive").expect(403);
    assert.equal((await db.collection("users/dietitian-b/exchange_lists").get()).size, 0);
  });

  it("Given custom foods, when a list is saved, then only owner records supply food details", async () => {
    const food = (await request(api).post("/food-catalogue/custom").set(bearer("dietitian-b")).send({
      name: "Test millet flakes", standard_portion_size: 30, standard_portion_unit: "g",
      calories_kcal: 110, protein_g: 3, carbohydrates_g: 22, fat_g: 1, allergen_tags: ["gluten"],
    }).expect(201)).body.data.food;
    const withCustom = { items: [{ food_id: food.id, amount: 30 }, { food_id: "bhat-cooked", amount: 150 }] };
    const foreign = await create("dietitian-a", "foreign-food", exchange("Test", withCustom)).expect(400);
    assert.match(foreign.body.error, /Choose a food from your catalogue/);
    const own = (await create("dietitian-b", "own-food", exchange("Test", withCustom)).expect(201)).body.data.list;
    assert.equal(own.items[0].name, "Test millet flakes");
    assert.deepEqual(own.items[0].allergen_tags, ["gluten"]);
    await db.doc(`users/dietitian-b/custom_foods/${food.id}`).update({ status: "archived" });
    await create("dietitian-b", "archived-food", exchange("Test", withCustom)).expect(400);
    const otherList = (await create("dietitian-b", "another-list").expect(201)).body.data.list;
    await request(api).patch(`/exchange-lists/${otherList.id}`).set(bearer("dietitian-b"))
      .send({ ...exchange("Test", withCustom), revision: 1 }).expect(400);
    const retained = await request(api).patch(`/exchange-lists/${own.id}`).set(bearer("dietitian-b"))
      .send({ ...exchange("Renamed list", withCustom), revision: 1 }).expect(200);
    assert.deepEqual(retained.body.data.list.items, own.items);
    await create("dietitian-a", "unknown", exchange("Test", { items: [{ food_id: "not-a-food", amount: 1 },
      { food_id: "bhat-cooked", amount: 1 }] })).expect(400);
    await create("dietitian-a", "forged", exchange("Test", { items: [
      { food_id: "dal-cooked", amount: 25, name: "Forged", nutrition: { calories_kcal: 0 } },
      { food_id: "bhat-cooked", amount: 1 }] })).expect(400);
    for (const key of ["client_id", "plan_id", "equivalence"]) {
      await create("dietitian-a", `field-${key}`, { ...exchange(), [key]: "x" }).expect(400);
    }
    await create("dietitian-a", "duplicate", exchange("Test", { items: [{ food_id: "bhat-cooked", amount: 100 },
      { food_id: "bhat-cooked", amount: 150 }] })).expect(400);
    await create("dietitian-a", "too-much", exchange("Test", { items: [{ food_id: "bhat-cooked", amount: 10_001 },
      { food_id: "dal-cooked", amount: 25 }] })).expect(400);
    assert.equal((await db.collection("users/dietitian-a/exchange_lists").get()).size, 0);
  });

  it("Given contact details in list fields, when the list is saved, then names, descriptions and text quantities are checked", async () => {
    for (const body of [exchange("Call 980-000-0000"),
      exchange("Test", { description: "Mail test.client@example.com" }),
      exchange("Test", { items: [{ food_id: "dal-cooked", amount_text: "phone 9800000000" },
        { food_id: "bhat-cooked", amount: 100 }] })]) {
      const response = await create("dietitian-a", `contact-${Math.random().toString(36).slice(2)}`, body).expect(400);
      assert.doesNotMatch(response.body.error, /980|example/);
    }
    await create("dietitian-a", "quantities", exchange("Test 1400-1500 kcal cereals", {
      description: "Choose one; 2-3 pieces; at 7:30",
      items: [{ food_id: "dal-cooked", amount_text: "120-150 g cooked" }, { food_id: "bhat-cooked", amount: 100 }],
    })).expect(201);
    assert.equal((await db.collection("users/dietitian-a/exchange_lists").get()).size, 1);
  });

  it("Given a saved list, when creation repeats or a stale edit arrives, then creation is idempotent and the edit fails", async () => {
    const first = await create("dietitian-a", "retry").expect(201);
    const second = await create("dietitian-a", "retry").expect(201);
    assert.deepEqual(second.body.data.list, first.body.data.list);
    await create("dietitian-a", "retry", exchange("Different list")).expect(400);
    assert.equal((await db.collection("users/dietitian-a/exchange_lists").get()).size, 1);
    assert.equal((await summary("dietitian-a"))?.active_count, 1);
    assert.equal((await listEvents()).length, 1);

    const id = first.body.data.list.id;
    await request(api).patch(`/exchange-lists/${id}`).set(bearer("dietitian-a")).send({ ...exchange("Edit"), revision: 1 }).expect(200);
    const stale = await request(api).patch(`/exchange-lists/${id}`).set(bearer("dietitian-a"))
      .send({ ...exchange("Stale"), revision: 1 }).expect(400);
    assert.match(stale.body.error, /changed/);
    await request(api).post(`/exchange-lists/${id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
    await request(api).post(`/exchange-lists/${id}/archive`).set(bearer("dietitian-a")).send({ revision: 2 }).expect(200);
    const replay = await request(api).post(`/exchange-lists/${id}/archive`).set(bearer("dietitian-a"))
      .send({ revision: 2 }).expect(200);
    assert.equal(replay.body.data.list.revision, 3);
    assert.equal((await listEvents()).filter(event => event.action === "exchange_list.archived").length, 1);
    assert.equal((await summary("dietitian-a"))?.archived_count, 1);
  });

  it("Given list limits, when parallel writes arrive, then active and archive counts stay bounded", async () => {
    await db.doc("users/dietitian-a/exchange_list_state/summary").set({ active_count: 99, archived_count: 0 });
    const results = await Promise.all(["p1", "p2", "p3"].map(id => create("dietitian-a", id, exchange(`Test ${id}`))));
    assert.deepEqual(results.map(result => result.status).sort(), [201, 400, 400]);
    assert.equal((await summary("dietitian-a"))?.active_count, 100);
    const full = await create("dietitian-a", "p4").expect(400);
    assert.match(full.body.error, /100 active exchange lists/);

    const saved = results.find(result => result.status === 201)!.body.data.list;
    await db.doc("users/dietitian-a/exchange_list_state/summary").update({ archived_count: 100 });
    await request(api).post(`/exchange-lists/${saved.id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(400);
    await db.doc("users/dietitian-a/exchange_list_state/summary").update({ archived_count: 0 });
    await request(api).post(`/exchange-lists/${saved.id}/archive`).set(bearer("dietitian-a")).send({ revision: 1 }).expect(200);
    await db.doc("users/dietitian-a/exchange_list_state/summary").update({ active_count: 100 });
    await request(api).post(`/exchange-lists/${saved.id}/restore`).set(bearer("dietitian-a")).send({ revision: 2 }).expect(400);
  });

  it("Given exchange lists, when group and status filters apply, then only matching lists appear", async () => {
    await create("dietitian-a", "c1", exchange("Test cereals")).expect(201);
    await create("dietitian-a", "f1", exchange("Test fruits", { food_group: "fruits",
      items: [{ food_id: "apple-raw", amount: 100 }, { food_id: "banana-ripe", amount: 80 }] })).expect(201);
    await create("dietitian-a", "n1", exchange("Test mixed", { food_group: undefined })).expect(201);
    const fruits = await list("dietitian-a", { food_group: "fruits" }).expect(200);
    assert.deepEqual(fruits.body.data.lists.map((entry: { name: string }) => entry.name), ["Test fruits"]);
    const all = await list("dietitian-a").expect(200);
    assert.deepEqual(all.body.data.lists.map((entry: { name: string }) => entry.name),
      ["Test cereals", "Test fruits", "Test mixed"]);
    await list("dietitian-a", { food_group: "sweets" }).expect(400);
    await list("dietitian-a", { status: "deleted" }).expect(400);
    await list("dietitian-a", { client_id: "client" }).expect(400);
  });

  it("Given exchange lists, when a dietitian uses the meal library, then meals remain available", async () => {
    await create("dietitian-a", "list-1").expect(201);
    const meal = await request(api).post("/meal-library").set(bearer("dietitian-a")).send({
      title: "Test oats breakfast", meal_type: "breakfast", request_id: "meal-1",
      items: [{ food_id: "oatmeal-cooked-water", amount: 150 }],
    }).expect(201);
    const meals = await request(api).get("/meal-library").set(bearer("dietitian-a")).expect(200);
    assert.deepEqual(meals.body.data.meals, [meal.body.data.meal]);
    assert.deepEqual(meals.body.data.counts, { active: 1, archived: 0 });
    assert.deepEqual((await list("dietitian-a").expect(200)).body.data.counts, { active: 1, archived: 0 });
  });

  it("Given any app account, when it accesses list documents directly, then Firestore denies access", async () => {
    const id = (await create("dietitian-a", "direct").expect(201)).body.data.list.id;
    const base = `http://${firestoreHost}/v1/projects/demo-fitnep/databases/(default)/documents/users/dietitian-a`;
    for (const uid of ["dietitian-a", "dietitian-b", "admin", "client"]) {
      const headers = { Authorization: "Bearer " + tokens[uid], "Content-Type": "application/json" };
      for (const path of [`exchange_lists/${id}`, "exchange_list_state/summary", "exchange_lists/forged"]) {
        for (const method of ["GET", "PATCH", "DELETE"]) {
          const response = await fetch(`${base}/${path}`, { method, headers,
            ...(method === "PATCH" ? { body: JSON.stringify({ fields: { name: { stringValue: "Forged" } } }) } : {}) });
          assert.equal(response.status, 403, `${uid} ${method} ${path}`);
        }
      }
      const listed = await fetch(`${base}/exchange_lists`, { headers });
      assert.equal(listed.status, 403);
    }
    assert.equal((await db.doc(`users/dietitian-a/exchange_lists/${id}`).get()).get("name"), "Test cereal alternatives");
    assert.equal((await db.doc("users/dietitian-a/exchange_lists/forged").get()).exists, false);
  });
});
