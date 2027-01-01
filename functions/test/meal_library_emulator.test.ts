import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { createFitnepDependencies } from "../src/api_factory";

// Fictional accounts and meals only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given a private meal library, when a dietitian requests an inaccessible meal, then its existence stays private", () => {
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

  // A different answer would reveal that another dietitian's meal exists.
  it("Given an unknown or foreign meal ID, when a dietitian requests it, then both return 404 without changes", async () => {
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
});
