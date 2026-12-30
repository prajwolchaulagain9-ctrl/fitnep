import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { createFitnepDependencies } from "../src/api_factory";
import type { AuthenticatedUser, UserRole } from "../src/domain";
import {
  appendApprovalHistory, approvalRecordId, approvalScope, type ApprovalRelationship,
} from "../src/food_alternative_approvals";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import { createNotificationApp } from "../src/http_app";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const rice = "bhat-cooked";
const brownRice = "brown-rice-long-grain-cooked";
const pair = { kind: "food_approval", original_food_id: rice, alternative_food_id: brownRice } as const;
const pairLabels = { [rice]: "Cooked white rice", [brownRice]: "Cooked brown rice" };
const active = { status: "active", revision: 1, food_labels: pairLabels } as const;

it("gives the same relationship a stable ID and distinguishes reverse pairs, exclusions and client scopes", () => {
  assert.equal(approvalRecordId(pair), approvalRecordId({
    alternative_food_id: brownRice, original_food_id: rice, kind: "food_approval",
  }));
  assert.equal(new Set([
    approvalRecordId(pair),
    approvalRecordId({ ...pair, original_food_id: brownRice, alternative_food_id: rice }),
    approvalRecordId({ ...pair, kind: "food_pair_exclusion" }),
    approvalRecordId({ ...pair, kind: "client_exclusion", client_id: "client-a" }),
    approvalRecordId({ ...pair, kind: "client_exclusion", client_id: "client-b" }),
    approvalRecordId({ kind: "exchange_list_approval", exchange_list_id: "list-1" }),
  ]).size, 6);
});

const projectId = "demo-fitnep";
const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Food alternative approvals with Firebase emulators", () => {
  let app: App, db: Firestore, api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const owner = { uid: "approval-dietitian-a", role: "dietitian" } as const;
  const other = "approval-dietitian-b";
  const client = "approval-client-a";
  const anotherClient = "approval-client-b";
  const endpoint = "/food-alternative-approvals";
  const historyEndpoint = endpoint + "/history";
  const get = (path: string, uid = owner.uid as string, query: Record<string, string> = {}) =>
    request(api).get(path).set("Authorization", "Bearer " + tokens[uid]).query(query);
  const time = Timestamp.fromDate(new Date("2025-09-20T04:00:00.000Z"));

  before(async () => {
    assert.match(authHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    assert.match(firestoreHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    app = initializeApp({ projectId }, "food-approval-tests");
    db = getFirestore(app);
    const auth = getAuth(app);
    const dependencies = createFitnepDependencies(auth, db);
    api = createNotificationApp(dependencies);
    const resetAuth = await fetch(`http://${authHost}/emulator/v1/projects/${projectId}/accounts`, { method: "DELETE" });
    assert.ok(resetAuth.ok);
    await resetFirestoreEmulator(firestoreHost!, projectId);
    const users: Record<string, UserRole> = {
      [owner.uid]: "dietitian", [other]: "dietitian", [client]: "client", [anotherClient]: "client",
      "approval-staff": "staff", "approval-admin": "admin", "approval-unverified": "dietitian",
    };
    await Promise.all(Object.entries(users).map(async ([uid, role]) => {
      const email = uid + "@fitnep.test";
      const password = "FitNEP-emulator-test-123!";
      await auth.createUser({ uid, email, password, emailVerified: uid !== "approval-unverified" });
      await auth.setCustomUserClaims(uid, { role });
      await dependencies.accounts.provision(await auth.getUser(uid));
      const result = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email, password, returnSecureToken: true }),
      });
      assert.ok(result.ok);
      tokens[uid] = (await result.json() as { idToken: string }).idToken;
    }));
    await Promise.all([
      db.doc(`client_assignments/${client}`).set({ client_id: client, dietitian_id: owner.uid, active: true }),
      db.doc(`client_assignments/${anotherClient}`).set({ client_id: anotherClient, dietitian_id: other, active: true }),
    ]);
  });
  after(async () => { if (app) await deleteApp(app); });

  const approvalDocument = (relationship: ApprovalRelationship, uid = owner.uid as string) =>
    approvalScope(db, uid, relationship.kind === "client_exclusion" ? relationship.client_id : undefined)
      .records.doc(approvalRecordId(relationship));

  function saveApproval(relationship: ApprovalRelationship, uid = owner.uid as string, status = "active") {
    return approvalDocument(relationship, uid).create({
      ...relationship, dietitian_id: uid, status, revision: 1, created_by: uid, updated_by: uid,
      created_at: time, updated_at: time,
    });
  }

  async function createList() {
    const result = await request(api).post("/exchange-lists").set("Authorization", "Bearer " + tokens[owner.uid])
      .send({
        request_id: "us55-fixture", name: "Test cereals", description: "Draft planning portions.",
        food_group: "cereals_grains", items: [{ food_id: rice, amount: 100 }, { food_id: brownRice, amount: 100 }],
      }).expect(201);
    return result.body.data.list.id as string;
  }

  async function createFood(uid: string) {
    const result = await request(api).post("/food-catalogue/custom").set("Authorization", "Bearer " + tokens[uid])
      .send({
        name: "Test rice patties", standard_portion_size: 100, standard_portion_unit: "g",
        calories_kcal: 70, protein_g: 1, carbohydrates_g: 15, fat_g: 0.5, allergen_tags: [],
      }).expect(201);
    return result.body.data.food.id as string;
  }

  it("requires verified dietitian access and rejects owner overrides and malformed queries", async () => {
    for (const path of [endpoint, historyEndpoint]) {
      await request(api).get(path).expect(401);
      for (const uid of [client, "approval-admin", "approval-staff", "approval-unverified"]) {
        await get(path, uid).expect(403);
      }
      await get(path, owner.uid, { dietitian_id: other }).expect(400);
      await get(path, owner.uid, { client_id: "bad/id" }).expect(400);
      await get(path, owner.uid, { food_id: "White Rice" }).expect(400);
      await get(path, owner.uid, { after: "../bad" }).expect(400);
      await get(path, owner.uid, { client_id: anotherClient }).expect(403);
    }
    await get(endpoint, owner.uid, { kind: "category" }).expect(400);
    await get(historyEndpoint, owner.uid, { action: "created" }).expect(400);
    await get(historyEndpoint, owner.uid, { from: "2025-02-30" }).expect(400);
    await get(historyEndpoint, owner.uid, { from: "2025-09-21", through: "2025-09-20" }).expect(400);
    await request(api).post(endpoint).set("Authorization", "Bearer " + tokens[owner.uid]).send(pair).expect(404);
    await request(api).post(historyEndpoint).set("Authorization", "Bearer " + tokens[owner.uid]).send(active).expect(404);

    const user = db.doc(`users/${other}`);
    await user.update({ account_status: "inactive" });
    try {
      await get(endpoint, other).expect(403);
    } finally {
      await user.update({ account_status: "active" });
    }
  });

  it("keeps existing exchange lists opt-in and reads directional pairs and active approvals only", async () => {
    const listId = await createList();
    assert.deepEqual((await get(endpoint).expect(200)).body.data, { approvals: [], next_cursor: null });
    await saveApproval(pair);
    await saveApproval({ ...pair, kind: "food_pair_exclusion" });
    const list = { kind: "exchange_list_approval", exchange_list_id: listId } as const;
    await saveApproval(list);
    await assert.rejects(saveApproval(pair), { code: 6 });

    const forward = await get(endpoint, owner.uid, { food_id: rice }).expect(200);
    assert.deepEqual(forward.body.data.approvals.map((row: { kind: string }) => row.kind).sort(), [
      "exchange_list_approval", "food_approval", "food_pair_exclusion",
    ]);
    const reverse = await get(endpoint, owner.uid, { food_id: brownRice }).expect(200);
    assert.deepEqual(reverse.body.data.approvals.map((row: { kind: string }) => row.kind), ["exchange_list_approval"]);
    const groups = await get(endpoint, owner.uid, { kind: "exchange_list_approval" }).expect(200);
    assert.equal(groups.body.data.approvals[0].exchange_list_id, listId);
    assert.deepEqual((await get(endpoint, other).expect(200)).body.data, { approvals: [], next_cursor: null });

    // A group reference in the wrong dietitian's scope cannot resolve the list.
    await saveApproval(list, other);
    assert.deepEqual((await get(endpoint, other).expect(200)).body.data.approvals, []);
    const exclusion = { kind: "client_exclusion", client_id: client, original_food_id: rice,
      alternative_food_id: brownRice, exchange_list_id: listId } as const;
    await saveApproval(exclusion);
    await db.runTransaction(async tx => appendApprovalHistory(db, tx, owner, list, null, {
      ...active, exchange_list_name: "Test cereals", exchange_list_revision: 1,
    }));
    await request(api).post(`/exchange-lists/${listId}/archive`).set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ revision: 1 }).expect(200);
    assert.deepEqual((await get(endpoint, owner.uid, { kind: "exchange_list_approval" }).expect(200)).body.data.approvals, []);
    const clientPage = await get(endpoint, owner.uid, { client_id: client, food_id: rice }).expect(200);
    assert.equal(clientPage.body.data.approvals[0].exchange_list_id, listId);
    const history = await get(historyEndpoint, owner.uid, { exchange_list_id: listId, food_id: brownRice }).expect(200);
    assert.equal(history.body.data.entries[0].after.exchange_list_name, "Test cereals");
    assert.equal(history.body.data.entries[0].after.exchange_list_revision, 1);
    const archived = await get("/exchange-lists", owner.uid, { status: "archived" }).expect(200);
    assert.equal(archived.body.data.lists[0].items[0].food_id, rice);
  });

  it("keeps custom foods private and gates client scopes on the current assignment", async () => {
    const food = await createFood(owner.uid);
    await saveApproval({ ...pair, alternative_food_id: food });
    const own = await get(endpoint, owner.uid, { food_id: rice, kind: "food_approval" }).expect(200);
    assert.ok(own.body.data.approvals.some((row: { alternative_food_id: string }) => row.alternative_food_id === food));
    await saveApproval({ ...pair, alternative_food_id: food }, other);
    assert.deepEqual((await get(endpoint, other, { food_id: rice }).expect(200)).body.data.approvals, []);
    await get(endpoint, other, { food_id: food }).expect(400);

    const exclusion = { kind: "client_exclusion", client_id: client, alternative_food_id: brownRice } as const;
    await saveApproval(exclusion);
    await db.runTransaction(async tx => appendApprovalHistory(db, tx, owner, exclusion, null, {
      ...active, food_labels: { [brownRice]: "Cooked brown rice" },
    }, "Private test reason"));
    const clientPage = await get(endpoint, owner.uid, { client_id: client, food_id: rice }).expect(200);
    const clientWide = clientPage.body.data.approvals.find((row: { id: string }) => row.id === approvalRecordId(exclusion));
    assert.equal(clientWide.client_id, client);
    assert.equal((await get(historyEndpoint, owner.uid, { client_id: client }).expect(200))
      .body.data.entries[0].reason, "Private test reason");
    await get(historyEndpoint, client, { client_id: client }).expect(403);

    const assignment = db.doc(`client_assignments/${client}`);
    await assignment.update({ dietitian_id: other });
    try {
      for (const path of [endpoint, historyEndpoint]) {
        await get(path, owner.uid, { client_id: client }).expect(403);
        const result = await get(path, other, { client_id: client }).expect(200);
        assert.deepEqual(result.body.data[path === endpoint ? "approvals" : "entries"], []);
      }
    } finally {
      await assignment.update({ dietitian_id: owner.uid });
    }
  });

  it("appends immutable historical snapshots with actor, server time and optional reason", async () => {
    const id = await db.runTransaction(async tx => appendApprovalHistory(db, tx, owner, pair, null, active));
    const old = await db.runTransaction(async tx => appendApprovalHistory(db, tx, owner, pair, active, {
      status: "revoked", revision: 2, food_labels: { ...pairLabels, [rice]: "Renamed rice" },
    }, "  Review complete  "));
    const data = (await get(historyEndpoint, owner.uid, { food_id: brownRice }).expect(200)).body.data;
    assert.equal(data.entries[0].id, old);
    assert.equal(data.entries[0].action, "food_approval_removed");
    assert.equal(data.entries[0].before.food_labels[rice], "Cooked white rice");
    assert.equal(data.entries[0].after.food_labels[rice], "Renamed rice");
    assert.equal(data.entries[0].reason, "Review complete");
    assert.equal(data.entries[1].id, id);
    assert.equal(data.entries[1].reason, null);
    assert.equal(data.entries[0].actor_id, owner.uid);
    assert.ok((await approvalScope(db, owner.uid).history.doc(id).get()).get("occurred_at") instanceof Timestamp);

    const append = (relationship: ApprovalRelationship, reason?: string, actor: AuthenticatedUser = owner) =>
      db.runTransaction(async tx => appendApprovalHistory(db, tx, actor, relationship, null, active, reason));
    await assert.rejects(append({ ...pair, alternative_food_id: rice }), /Invalid stored/);
    await assert.rejects(append(pair, "x".repeat(501)), /valid change reason/);
    await assert.rejects(append(pair, "wrong\u0000reason"), /valid change reason/);
    await assert.rejects(append(pair, undefined, { uid: client, role: "client" }), /permission/i);
    await get(historyEndpoint, other, { after: id }).expect(400);
    assert.deepEqual((await get(historyEndpoint, other).expect(200)).body.data.entries, []);

    const refs = [approvalDocument(pair), approvalScope(db, owner.uid).history.doc(id)];
    for (const ref of refs) {
      const url = `http://${firestoreHost}/v1/projects/${projectId}/databases/(default)/documents/${ref.path}`;
      for (const uid of [client, owner.uid]) {
        const headers = { Authorization: "Bearer " + tokens[uid], "Content-Type": "application/json" };
        for (const method of ["GET", "PATCH", "DELETE"]) {
          const result = await fetch(url, {
            method, headers, ...(method === "PATCH" ? { body: JSON.stringify({ fields: { status: { stringValue: "active" } } }) } : {}),
          });
          assert.equal(result.status, 403);
        }
      }
    }
  });

  it("pages through sparse history with stable order at the same server timestamp", async () => {
    const scope = approvalScope(db, owner.uid);
    const batch = db.batch();
    for (let i = 1; i <= 52; i++) {
      const id = i.toString().padStart(20, "0");
      batch.create(scope.history.doc(id), {
        ...pair, approval_id: approvalRecordId(pair), action: "food_approval_added",
        dietitian_id: owner.uid, actor_id: owner.uid, before: null, after: active,
        occurred_at: time, reason: null,
      });
    }
    await batch.commit();
    const filter = { from: "2025-09-20", through: "2025-09-20" };
    const first = (await get(historyEndpoint, owner.uid, filter).expect(200)).body.data;
    assert.equal(first.entries.length, 50);
    assert.equal(first.entries[0].id, "52".padStart(20, "0"));
    const second = (await get(historyEndpoint, owner.uid, { ...filter, after: first.next_cursor }).expect(200)).body.data;
    assert.deepEqual(second.entries.map((row: { id: string }) => row.id), ["2".padStart(20, "0"), "1".padStart(20, "0")]);
    assert.equal(second.next_cursor, null);
    const sparse = (await get(historyEndpoint, owner.uid, { ...filter, action: "food_approval_removed" }).expect(200)).body.data;
    assert.deepEqual(sparse.entries, []);
    assert.equal(sparse.next_cursor, first.next_cursor);
  });

  it("paginates active client exclusions by stable ID without crossing scopes", async () => {
    await Promise.all(foodCatalogueSeed.slice(0, 51).map(food => saveApproval({
      kind: "client_exclusion", client_id: anotherClient, alternative_food_id: food.id,
    }, other)));
    const query = { client_id: anotherClient, kind: "client_exclusion" };
    const first = (await get(endpoint, other, query).expect(200)).body.data;
    assert.equal(first.approvals.length, 50);
    const second = (await get(endpoint, other, { ...query, after: first.next_cursor }).expect(200)).body.data;
    assert.equal(second.approvals.length, 1);
    assert.equal(second.next_cursor, null);
    assert.equal(new Set([...first.approvals, ...second.approvals].map(row => row.id)).size, 51);
    await get(endpoint, other, { ...query, client_id: client, after: first.next_cursor }).expect(403);
  });

  it("rejects invalid stored timestamps without serving the corrupted record", async () => {
    const ref = approvalDocument(pair);
    await ref.update({ created_at: "invalid", updated_at: FieldValue.serverTimestamp() });
    try {
      await get(endpoint).expect(500);
    } finally {
      await ref.update({ created_at: time });
    }
  });
});
