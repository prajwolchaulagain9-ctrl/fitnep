import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { DocumentData, DocumentReference, FieldValue, Firestore, getFirestore, Timestamp, Transaction } from "firebase-admin/firestore";
import request from "supertest";
import { createFitnepDependencies } from "../src/api_factory";
import type { AuthenticatedUser, UserRole } from "../src/domain";
import {
  appendApprovalHistory, approvalRecordId, approvalScope, resolveFoodAlternativeApprovals, type ApprovalRelationship,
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
  const peerClient = "approval-client-c";
  const endpoint = "/food-alternative-approvals";
  const historyEndpoint = endpoint + "/history";
  const get = (path: string, uid = owner.uid as string, query: Record<string, string> = {}) =>
    request(api).get(path).set("Authorization", "Bearer " + tokens[uid]).query(query);
  const change = (relationship: ApprovalRelationship, revision: number, status: "active" | "revoked" = "active",
    reason?: string | null, uid = owner.uid as string) => request(api).put(endpoint)
    .set("Authorization", "Bearer " + tokens[uid]).send({ ...relationship, revision, status, reason });
  const decision = async (source: string, alternative: string, forClient = client) =>
    (await db.runTransaction(tx => resolveFoodAlternativeApprovals(db, tx, forClient, source, [alternative]),
      { readOnly: true })).get(alternative);
  const time = Timestamp.fromDate(new Date("2025-09-20T04:00:00.000Z"));

  async function managed(relationship: ApprovalRelationship) {
    const page = await get(endpoint, owner.uid, {
      status: "all", kind: relationship.kind,
      ...(relationship.kind === "client_exclusion" ? { client_id: relationship.client_id } : {}),
    }).expect(200);
    const row = page.body.data.approvals.find((record: DocumentData) => record.id === approvalRecordId(relationship));
    assert.ok(row);
    assert.equal(row.reason, undefined);
    return row;
  }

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
      [owner.uid]: "dietitian", [other]: "dietitian", [client]: "client", [anotherClient]: "client", [peerClient]: "client",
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
      db.doc(`client_assignments/${peerClient}`).set({ client_id: peerClient, dietitian_id: owner.uid, active: true }),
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

  const listContent = (name: string, foods: string[]) => ({
    name, description: "Draft planning portions.",
    food_group: "cereals_grains", items: foods.map(food_id => ({ food_id, amount: 100 })),
  });

  async function createList(key = "us55-fixture", foods = [rice, brownRice], uid = owner.uid as string) {
    const result = await request(api).post("/exchange-lists").set("Authorization", "Bearer " + tokens[uid])
      .send({ request_id: key, ...listContent("Test cereals", foods) }).expect(201);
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

  it("creates, revokes and reactivates directional approvals with idempotent writes and exact audit revisions", async () => {
    const source = "quinoa-cooked", alternative = "pearl-barley-cooked";
    const approval = { kind: "food_approval", original_food_id: source, alternative_food_id: alternative } as const;
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "no_approval" });
    const create = (await change(approval, 0, "active", "  Review complete  ").expect(200)).body.data.approval;
    assert.equal(create.revision, 1);
    assert.equal(create.created_by, owner.uid);
    assert.equal(create.created_at, create.updated_at);
    assert.equal(create.reason, undefined);
    const retry = await change(approval, 0, "active", "Another note").expect(200);
    assert.deepEqual(retry.body.data.approval, create);
    assert.deepEqual(await decision(source, alternative), {
      approved: true, individualApprovalId: create.id, exchangeListIds: [],
    });
    assert.deepEqual(await decision(alternative, source), { approved: false, reason: "no_approval" });
    assert.deepEqual(await decision(source, source), { approved: false, reason: "food_unavailable" });

    const revoked = (await change(approval, 1, "revoked", "Removal note").expect(200)).body.data.approval;
    assert.equal(revoked.revision, 2);
    assert.equal(revoked.status, "revoked");
    assert.deepEqual((await change(approval, 1, "revoked").expect(200)).body.data.approval, revoked);
    assert.equal((await change(approval, 1, "active").expect(409)).body.code, "approval-changed");
    assert.equal((await get(endpoint, owner.uid, { food_id: source }).expect(200)).body.data.approvals.length, 0);
    assert.equal((await get(endpoint, owner.uid, { status: "all", food_id: source }).expect(200))
      .body.data.approvals[0].revision, 2);
    const restored = (await change(approval, 2, "active", "   ").expect(200)).body.data.approval;
    assert.equal(restored.id, create.id);
    assert.equal(restored.created_at, create.created_at);
    assert.equal(restored.created_by, create.created_by);
    assert.equal(restored.revision, 3);
    await change(approval, 1, "revoked").expect(409);

    const response = await get(historyEndpoint, owner.uid, { food_id: alternative }).expect(200);
    const entries = response.body.data.entries;
    assert.deepEqual(entries.map((entry: DocumentData) => [entry.action, entry.before?.revision ?? null, entry.after.revision, entry.reason]), [
      ["food_approval_added", 2, 3, null],
      ["food_approval_removed", 1, 2, "Removal note"],
      ["food_approval_added", null, 1, "Review complete"],
    ]);
    assert.deepEqual(entries[1].before.food_labels, entries[0].after.food_labels);
    await get(historyEndpoint, client, { food_id: alternative }).expect(403);
  });

  it("rejects forged mutation input and foreign or unavailable references", async () => {
    const input = { ...pair, revision: 0, status: "active" };
    await request(api).put(endpoint).send(input).expect(401);
    for (const uid of [client, "approval-staff", "approval-admin", "approval-unverified"]) {
      await change(pair, 0, "active", undefined, uid).expect(403);
    }
    for (const invalid of [
      { dietitian_id: other }, { actor_id: owner.uid }, { occurred_at: time.toDate().toISOString() },
      { after: active }, { kind: "category" }, { original_food_id: brownRice },
      { original_food_id: "White Rice" }, { alternative_food_id: "not-a-food" }, { exchange_list_id: "list" },
      { status: "archived" }, { revision: -1 }, { revision: "0" }, { revision: 1.2 }, { revision: undefined },
      { reason: "x".repeat(501) }, { reason: "Bad\u0000note" },
    ]) {
      await request(api).put(endpoint).set("Authorization", "Bearer " + tokens[owner.uid])
        .send({ ...input, ...invalid }).expect(400);
    }
    await request(api).put(endpoint).query({ dietitian_id: other }).set("Authorization", "Bearer " + tokens[owner.uid])
      .send(input).expect(400);
    await change({ kind: "client_exclusion", client_id: anotherClient, alternative_food_id: brownRice }, 0).expect(403);
    await change({ ...pair, original_food_id: "maize-flour-yellow" }, 0, "revoked").expect(404);
    const otherList = await createList("foreign-list", [rice, brownRice], other);
    await change({ kind: "exchange_list_approval", exchange_list_id: otherList }, 0).expect(400);
    const archived = await createList();
    await change({ kind: "exchange_list_approval", exchange_list_id: archived }, 1, "revoked").expect(200);
    await change({ kind: "exchange_list_approval", exchange_list_id: archived }, 2).expect(400);
    await change({ kind: "exchange_list_approval", exchange_list_id: "missing-list" }, 0).expect(400);
  });

  it("uses current list membership and distinguishes revoking an approval from blocking the pair", async () => {
    const source = "lentils-boiled", alternative = "chickpeas-boiled", third = "black-beans-boiled";
    const individual = { kind: "food_approval", original_food_id: source, alternative_food_id: alternative } as const;
    const block = { ...individual, kind: "food_pair_exclusion" } as const;
    const list1 = await createList("beans-a", [source, alternative, third]);
    const list2 = await createList("beans-b", [source, alternative]);
    const first = { kind: "exchange_list_approval", exchange_list_id: list1 } as const;
    const second = { kind: "exchange_list_approval", exchange_list_id: list2 } as const;
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "no_approval" });
    await change(first, 0).expect(200);
    await change(second, 0).expect(200);
    assert.deepEqual(await decision(alternative, source), {
      approved: true, individualApprovalId: null, exchangeListIds: [list1, list2].sort(),
    });
    await change(individual, 0).expect(200);
    assert.deepEqual(await decision(source, alternative), {
      approved: true, individualApprovalId: approvalRecordId(individual), exchangeListIds: [list1, list2].sort(),
    });
    await change(block, 0).expect(200);
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "food_pair_exclusion" });
    assert.equal((await decision(alternative, source))?.approved, true);
    await change(block, 1, "revoked").expect(200);
    await change(individual, 1, "revoked").expect(200);
    assert.equal((await decision(source, alternative))?.approved, true);
    await change(second, 1, "revoked").expect(200);
    assert.deepEqual(await decision(source, alternative), {
      approved: true, individualApprovalId: null, exchangeListIds: [list1],
    });
    await change(second, 2).expect(200);

    await request(api).patch("/exchange-lists/" + list1).set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ ...listContent("Updated beans", [source, third]), revision: 1 }).expect(200);
    assert.deepEqual(await decision(source, alternative), { approved: true, individualApprovalId: null, exchangeListIds: [list2] });
    await change(second, 3, "revoked").expect(200);
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "no_approval" });
    await change(individual, 2).expect(200);
    assert.deepEqual(await decision(source, alternative), {
      approved: true, individualApprovalId: approvalRecordId(individual), exchangeListIds: [],
    });
    await request(api).post("/exchange-lists/" + list1 + "/archive").set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ revision: 2 }).expect(200);
    assert.deepEqual(await decision(source, third), { approved: false, reason: "no_approval" });
    await change(first, 1, "revoked").expect(200);
    await change(first, 2).expect(400);
    await request(api).post("/exchange-lists/" + list1 + "/restore").set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ revision: 3 }).expect(200);
    await change(first, 2).expect(200);
    assert.equal((await decision(source, third))?.approved, true);
    const history = (await get(historyEndpoint, owner.uid, { exchange_list_id: list1 }).expect(200)).body.data.entries;
    assert.equal(history[0].before.exchange_list_name, "Test cereals");
    assert.equal(history[0].before.exchange_list_revision, 1);
    assert.ok(history[0].before.food_labels[alternative]);
    assert.equal(history[0].after.exchange_list_name, "Updated beans");
    assert.equal(history[0].after.exchange_list_revision, 4);
    assert.equal(history[0].after.food_labels[alternative], undefined);

    // Removing a block for a never-approved pair must leave it unavailable.
    const unapproved = { ...block, alternative_food_id: "green-peas-boiled" };
    await change(unapproved, 0).expect(200);
    await change(unapproved, 1, "revoked").expect(200);
    assert.deepEqual(await decision(source, unapproved.alternative_food_id), { approved: false, reason: "no_approval" });
  });

  it("applies plan, source, group and combined exclusions without a source-selection bypass", async () => {
    const source = "apple-raw", alternateSource = "banana-ripe", alternative = "guava-country-raw";
    const individual = { kind: "food_approval", original_food_id: source, alternative_food_id: alternative } as const;
    const alternate = { ...individual, original_food_id: alternateSource };
    const list = await createList("fruit-context", [source, alternative]);
    const nonApprovedGroup = { kind: "exchange_list_approval", exchange_list_id: list } as const;
    await change(individual, 0).expect(200);
    await change(alternate, 0).expect(200);

    const plan = { kind: "client_exclusion", client_id: client, alternative_food_id: alternative } as const;
    await change(plan, 0).expect(200);
    for (const original of [source, alternateSource]) {
      assert.deepEqual(await decision(original, alternative), { approved: false, reason: "client_exclusion" });
      assert.equal((await decision(original, alternative, peerClient))?.approved, true);
    }
    await change(plan, 1, "revoked").expect(200);
    const sourceOnly = { ...plan, original_food_id: source };
    const groupOnly = { ...plan, exchange_list_id: list };
    const combined = { ...sourceOnly, exchange_list_id: list };
    for (const block of [groupOnly, sourceOnly, combined]) {
      await change(block, 0).expect(200);
      assert.deepEqual(await decision(source, alternative), { approved: false, reason: "client_exclusion" });
      assert.equal((await decision(alternateSource, alternative))?.approved, true);
      await change(nonApprovedGroup, 0).expect(200);
      assert.deepEqual(await decision(source, alternative), { approved: false, reason: "client_exclusion" });
      await change(block, 1, "revoked").expect(200);
      assert.equal((await decision(source, alternative))?.approved, true);
    }
    await change({ ...combined, original_food_id: alternateSource }, 0).expect(400);
    await change(combined, 2).expect(200);
    await request(api).post("/exchange-lists/" + list + "/archive").set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ revision: 1 }).expect(200);
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "client_exclusion" });
    const archivedApproval = await managed(nonApprovedGroup);
    assert.equal(archivedApproval.status, "active");
    assert.equal(archivedApproval.exchange_list_status, "archived");
    assert.equal(archivedApproval.references_available, false);
    const archivedExclusion = await managed(combined);
    assert.equal(archivedExclusion.exchange_list_status, "archived");
    assert.equal(archivedExclusion.references_available, true);

    const newArchivedExclusion = { ...groupOnly, client_id: peerClient };
    assert.equal((await decision(source, alternative, peerClient))?.approved, true);
    await change(newArchivedExclusion, 0).expect(200);
    assert.deepEqual(await decision(source, alternative, peerClient), { approved: false, reason: "client_exclusion" });
    await change(newArchivedExclusion, 1, "revoked").expect(200);
    assert.equal((await decision(source, alternative, peerClient))?.approved, true);
    const assignment = db.doc("client_assignments/" + client);
    await assignment.update({ dietitian_id: other });
    try {
      await change(combined, 3, "revoked").expect(403);
      assert.deepEqual(await decision(source, alternative), { approved: false, reason: "no_approval" });
    } finally {
      await assignment.update({ dietitian_id: owner.uid });
    }
    assert.deepEqual(await decision(source, alternative), { approved: false, reason: "client_exclusion" });
    await change(combined, 3, "revoked").expect(200);
    assert.equal((await managed(combined)).status, "revoked");
    assert.equal((await decision(source, alternative))?.approved, true);
    await assignment.update({ active: false });
    try {
      assert.deepEqual(await decision(source, alternative), { approved: false, reason: "assignment_unavailable" });
    } finally {
      await assignment.update({ active: true });
    }
    for (const uid of [owner.uid, client]) {
      const account = db.doc("users/" + uid);
      await account.update({ account_status: "inactive" });
      try {
        assert.deepEqual(await decision(source, alternative), { approved: false, reason: "assignment_unavailable" });
      } finally {
        await account.update({ account_status: "active" });
      }
    }
    for (const invalid of ["", "invalid/path", "unassigned-client"]) {
      assert.deepEqual(await decision(source, alternative, invalid), { approved: false, reason: "assignment_unavailable" });
    }
  });

  it("uses owned custom foods and keeps revocation possible once the food disappears", async () => {
    const custom = await createFood(owner.uid);
    const food = { kind: "food_approval", original_food_id: "bulgur-cooked", alternative_food_id: custom } as const;
    const listId = await createList("custom-availability", [food.original_food_id, custom]);
    const group = { kind: "exchange_list_approval", exchange_list_id: listId } as const;
    await change(group, 0).expect(200);
    assert.deepEqual(await decision(food.original_food_id, custom), {
      approved: true, individualApprovalId: null, exchangeListIds: [listId],
    });
    await change(food, 0, "active", undefined, other).expect(400);
    await change(food, 0).expect(200);
    assert.equal((await managed(food)).references_available, true);
    assert.equal((await managed(group)).references_available, true);
    const ref = db.doc("users/" + owner.uid + "/custom_foods/" + custom);
    const data = (await ref.get()).data()!;
    try {
      await ref.update({ status: "archived" });
      // Catalogue search can still return the archived row.
      const catalogue = await get("/food-catalogue").expect(200);
      assert.ok(catalogue.body.data.foods.some((item: DocumentData) => item.id === custom));
      assert.equal((await managed(food)).references_available, false);
      const incompleteGroup = await managed(group);
      assert.equal(incompleteGroup.exchange_list_status, "active");
      assert.equal(incompleteGroup.references_available, false);
      assert.deepEqual(await decision(food.original_food_id, custom), { approved: false, reason: "food_unavailable" });

      await ref.delete();
      assert.deepEqual(await decision(food.original_food_id, custom), { approved: false, reason: "food_unavailable" });
      await change(food, 1, "revoked").expect(200);
      await change(food, 2).expect(400);
      const history = (await get(historyEndpoint, owner.uid, { food_id: custom }).expect(200)).body.data.entries;
      assert.equal(history.find((entry: DocumentData) => entry.approval_id === approvalRecordId(food)).after.food_labels[custom],
        data.name);
    } finally {
      await ref.set(data);
    }
    const list = db.doc("users/" + owner.uid + "/exchange_lists/" + listId);
    const savedList = (await list.get()).data()!;
    try {
      await list.delete();
      const missing = await managed(group);
      assert.equal(missing.references_available, false);
      assert.equal(missing.exchange_list_status, "unavailable");
      assert.deepEqual(await decision(food.original_food_id, custom), { approved: false, reason: "no_approval" });
      await change(group, 1, "revoked").expect(200);
    } finally {
      await list.set(savedList);
    }
  });

  it("checks exclusions beyond the configuration page and batches multiple candidate foods", async () => {
    const scope = { client_id: anotherClient, kind: "client_exclusion" };
    const first = (await get(endpoint, other, scope).expect(200)).body.data;
    const second = (await get(endpoint, other, { ...scope, after: first.next_cursor }).expect(200)).body.data;
    const alternative = second.approvals[0].alternative_food_id as string;
    const source = "olive-oil";
    const approval = { kind: "food_approval", original_food_id: source, alternative_food_id: alternative } as const;
    await change(approval, 0, "active", undefined, other).expect(200);
    const firstBatch = foodCatalogueSeed.filter(food => food.id !== alternative && food.id !== source)
      .slice(0, 30).map(food => food.id);
    const ids = [firstBatch[0]!, ...firstBatch, alternative, alternative];
    const probe = db.doc("approval_resolver_probes/transaction");
    const decisions = await db.runTransaction(async tx => {
      const resolved = await resolveFoodAlternativeApprovals(db, tx, anotherClient, source, ids);
      tx.create(probe, { decision: resolved.get(alternative) });
      return resolved;
    });
    assert.equal(decisions.size, 31);
    assert.deepEqual(decisions.get(alternative), { approved: false, reason: "client_exclusion" });
    assert.deepEqual((await probe.get()).get("decision"), decisions.get(alternative));
  });

  it("normalizes optional reasons and preserves a 500-character Nepali reason across retries", async () => {
    const approval = {
      kind: "food_approval", original_food_id: "pineapple-raw", alternative_food_id: "papaya-ripe",
    } as const;
    const prefix = "स्थानीय विकल्प ";
    const note = prefix + "क".repeat(500 - prefix.length);
    const reasons = [undefined, null, "", " \n\t ", note];
    let createdAt: string | undefined;
    for (const [revision, reason] of reasons.entries()) {
      const result = await change(approval, revision, revision % 2 === 0 ? "active" : "revoked", reason).expect(200);
      const saved = result.body.data.approval;
      createdAt ??= saved.created_at;
      assert.equal(saved.id, approvalRecordId(approval));
      assert.equal(saved.created_at, createdAt);
      assert.equal(saved.created_by, owner.uid);
      assert.equal(saved.revision, revision + 1);
      assert.equal(saved.reason, undefined);
    }
    await change(approval, 5, "revoked", note + "क").expect(400);
    await change(approval, 5, "revoked", "Private\u0007note").expect(400);
    await change(approval, 4, "active", "Replacement reason").expect(200);
    await change(approval, 5, "active", "Another replacement reason").expect(200);
    const page = await get(historyEndpoint, owner.uid, { food_id: approval.original_food_id }).expect(200);
    const entries = page.body.data.entries.filter((entry: DocumentData) => entry.approval_id === approvalRecordId(approval));
    assert.deepEqual(entries.map((entry: DocumentData) => [entry.after.revision, entry.reason]), [
      [5, note], [4, null], [3, null], [2, null], [1, null],
    ]);
    await get(historyEndpoint, client, { food_id: approval.original_food_id }).expect(403);
  });

  it("returns the committed revision even if a later transition finishes before the response", async t => {
    const approval = {
      kind: "food_approval", original_food_id: "avocado-raw", alternative_food_id: "mango-ripe",
    } as const;
    let signalCommitted!: () => void;
    let resumeResponse!: () => void;
    const committed = new Promise<void>(resolve => { signalCommitted = resolve; });
    const resume = new Promise<void>(resolve => { resumeResponse = resolve; });
    const originalTransaction = db.runTransaction.bind(db);
    const pause = t.mock.method(db, "runTransaction", async (handler: (tx: Transaction) => Promise<unknown>) => {
      const outcome = await originalTransaction(handler);
      if (typeof outcome === "object" && outcome !== null && "nextRevision" in outcome && outcome.nextRevision === 1) {
        signalCommitted();
        await resume;
      }
      return outcome;
    });
    const initial = change(approval, 0).expect(200).then(result => result.body.data.approval);
    let second;
    try {
      await Promise.race([committed, initial.then(() => assert.fail("The initial response was not paused."))]);
      second = (await change(approval, 1, "revoked").expect(200)).body.data.approval;
    } finally {
      resumeResponse();
      pause.mock.restore();
    }
    const first = await initial;
    const history = (await get(historyEndpoint, owner.uid, { food_id: approval.original_food_id }).expect(200)).body.data.entries;
    assert.deepEqual([first.revision, first.status, first.updated_at], [1, "active", history[1].occurred_at]);
    assert.deepEqual([second.revision, second.status, second.updated_at], [2, "revoked", history[0].occurred_at]);
    assert.equal(first.created_at, second.created_at);
  });

  it("serializes concurrent transitions and rolls back a configuration write when audit creation fails", async t => {
    const approval = { kind: "food_approval", original_food_id: "almonds-plain", alternative_food_id: "cashews-raw" } as const;
    const [first, retry] = await Promise.all([change(approval, 0).expect(200), change(approval, 0).expect(200)]);
    assert.deepEqual(first.body.data.approval, retry.body.data.approval);
    const history = approvalScope(db, owner.uid).history.where("approval_id", "==", approvalRecordId(approval));
    const events = await history.get();
    assert.equal(events.size, 1);
    const occupied = events.docs[0]!.ref;
    const originalTransaction = db.runTransaction.bind(db);
    const inject = t.mock.method(db, "runTransaction", (handler: (tx: Transaction) => Promise<unknown>) =>
      originalTransaction(tx => {
        const create = tx.create.bind(tx);
        t.mock.method(tx, "create", (ref: DocumentReference, data: DocumentData) =>
          create(ref.parent.id === "history" ? occupied : ref, data));
        return handler(tx);
      }));
    try {
      await change(approval, 1, "revoked").expect(500);
    } finally {
      inject.mock.restore();
    }
    assert.equal((await approvalDocument(approval).get()).get("status"), "active");
    assert.equal((await approvalDocument(approval).get()).get("revision"), 1);
    assert.equal((await history.get()).size, 1);
    await change(approval, 1, "revoked").expect(200);
    assert.equal((await history.get()).size, 2);
  });

});
