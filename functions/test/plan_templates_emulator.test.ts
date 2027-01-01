import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { createFitnepDependencies } from "../src/api_factory";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

// Shared plan templates: ownership is enforced by the server. Fictional
// accounts and content only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given a shared plan template, when another dietitian uses it, then the original remains protected", () => {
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

  // Templates are shared for reading and copying. Only the dietitian who wrote one is responsible for its
  // content.
  it("Given a shared template, when other dietitians use or duplicate it, then they can view but cannot edit or delete the original", async () => {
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
});
