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
import { resolvePlanFoodItems } from "../src/food_catalogue";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate } from "../src/nepal_time";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const rice = "bhat-cooked";
const brownRice = "brown-rice-long-grain-cooked";
const pair = { kind: "food_approval", original_food_id: rice, alternative_food_id: brownRice } as const;
const pairLabels = { [rice]: "Cooked white rice", [brownRice]: "Cooked brown rice" };
const active = { status: "active", revision: 1, food_labels: pairLabels } as const;

it("Given an approval relationship, when its ID is derived, then direction, exclusions and client scope distinguish stable IDs", () => {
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
(authHost && firestoreHost ? describe : describe.skip)("Given food alternatives, when dietitians change approvals, then eligibility and history reflect the authorized scope", () => {
  let app: App, db: Firestore, api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const owner = { uid: "approval-dietitian-a", role: "dietitian" } as const;
  const other = "approval-dietitian-b";
  const client = "approval-client-a";
  const anotherClient = "approval-client-b";
  const peerClient = "approval-client-c";
  const newClient = "approval-client-new";
  const timelineClient = "approval-timeline-client";
  const timelinePeer = "approval-timeline-peer";
  const flowClient = "approval-swap-client";
  const flowPeer = "approval-swap-peer";
  const flowDietitian = "approval-swap-dietitian";
  const endpoint = "/food-alternative-approvals";
  const historyEndpoint = endpoint + "/history";
  const clientHistoryEndpoint = endpoint + "/client-history";
  const get = (path: string, uid = owner.uid as string, query: Record<string, string> = {}) =>
    request(api).get(path).set("Authorization", "Bearer " + tokens[uid]).query(query);
  const change = (relationship: ApprovalRelationship, revision: number, status: "active" | "revoked" = "active",
    reason?: string | null, uid = owner.uid as string) => request(api).put(endpoint)
    .set("Authorization", "Bearer " + tokens[uid]).send({ ...relationship, revision, status, reason });
  const setAudience = (relationship: ApprovalRelationship, revision: number, mode: string, ids: string[],
    reselected?: string[]) =>
    request(api).put(endpoint).set("Authorization", "Bearer " + tokens[owner.uid])
      .send({ ...relationship, revision, status: "active", audience_mode: mode, audience_client_ids: ids,
        reselect_client_ids: reselected });
  const assign = (id: string, dietitian: string | null) => request(api).put("/admin/clients/" + id + "/assignment")
    .set("Authorization", "Bearer " + tokens["approval-admin"]).send({ dietitian_id: dietitian, staff_ids: [] }).expect(200);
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
      [owner.uid]: "dietitian", [other]: "dietitian", [client]: "client", [anotherClient]: "client",
      [peerClient]: "client", [newClient]: "client", [timelineClient]: "client", [timelinePeer]: "client",
      [flowClient]: "client", [flowPeer]: "client", [flowDietitian]: "dietitian",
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
    await Promise.all([[client, owner.uid], [anotherClient, other], [peerClient, owner.uid]].map(([id, dietitian]) =>
      db.doc(`client_assignments/${id}`).set({ client_id: id, dietitian_id: dietitian, active: true,
        version: 1, assigned_at: time.toDate().toISOString() })));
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

  async function createFood(uid: string, name = "Test rice patties", allergen_tags: string[] = []) {
    const result = await request(api).post("/food-catalogue/custom").set("Authorization", "Bearer " + tokens[uid])
      .send({
        name, standard_portion_size: 100, standard_portion_unit: "g",
        calories_kcal: 70, protein_g: 1, carbohydrates_g: 15, fat_g: 0.5, allergen_tags,
      }).expect(201);
    return result.body.data.food.id as string;
  }

  it("Given approval queries, when callers supply identity and filters, then only verified dietitians with valid owner scope succeed", async () => {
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

  it("Given existing exchange lists, when approvals are read, then lists remain opt-in and only active directional pairs appear", async () => {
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

  it("Given private custom foods, when client scopes are requested, then ownership and current assignment restrict access", async () => {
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

  it("Given an approval change, when history is appended, then immutable snapshots include actor, server time and optional reason", async () => {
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

  it("Given sparse events with equal timestamps, when history is paged, then order stays stable", async () => {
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

  it("Given active client exclusions, when pages are requested, then IDs stay ordered within scope", async () => {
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

  it("Given invalid stored timestamps, when an approval is read, then the corrupt record is withheld", async () => {
    const ref = approvalDocument(pair);
    await ref.update({ created_at: "invalid", updated_at: FieldValue.serverTimestamp() });
    try {
      await get(endpoint).expect(500);
    } finally {
      await ref.update({ created_at: time });
    }
  });

  it("Given directional approvals, when creation, revocation and reactivation repeat, then writes are idempotent with exact audit revisions", async () => {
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

  it("Given forged input or unavailable or foreign references, when an approval changes, then the mutation fails", async () => {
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

  it("Given current list membership, when an approval is revoked, then revocation remains distinct from blocking a pair", async () => {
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

  it("Given plan, source and group exclusions, when sources are selected, then individual and combined restrictions hold", async () => {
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

  it("Given an owned custom food, when it disappears, then the owner can still revoke approval", async () => {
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

  it("Given multiple candidate foods, when eligibility is batched, then exclusions beyond the first page apply", async () => {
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

  it("Given optional approval reasons, when writes repeat, then normalization preserves a 500-character Nepali reason", async () => {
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

  it("Given a committed transition, when another finishes before the response, then the original revision is returned", async t => {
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

  it("Given concurrent transitions, when audit creation fails, then writes serialize and the failed change rolls back", async t => {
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


  it("Given all three audiences, when food and list approvals are evaluated, then current and newly assigned clients follow audience rules", async () => {
    const original = "blueberries-raw";
    const listSource = "zucchini-boiled-with-skin";
    const modes = [
      { mode: "all_clients", ids: [], food: "strawberries-raw", member: "pumpkin-boiled", expected: [true, true, true] },
      { mode: "all_except_selected", ids: [peerClient], food: "green-kiwi-raw", member: "cabbage-raw", expected: [true, false, true] },
      { mode: "selected_only", ids: [peerClient], food: "watermelon-raw", member: "carrot-raw", expected: [false, true, false] },
    ];
    for (const { mode, ids, food, member } of modes) {
      const direct = { kind: "food_approval", original_food_id: original, alternative_food_id: food } as const;
      const list = await createList("audience-mode-" + mode, [listSource, member]);
      const group = { kind: "exchange_list_approval", exchange_list_id: list } as const;
      for (const relation of [direct, group]) {
        const result = (await setAudience(relation, 0, mode, ids).expect(200)).body.data.approval;
        assert.equal(result.id, approvalRecordId(relation));
        assert.equal(result.revision, 1);
        assert.equal(result.audience_mode, mode);
        assert.deepEqual(result.audience_client_ids, ids);
        assert.equal(result.audience_selection_count, ids.length);
        assert.equal(result.audience_obsolete_count, 0);
        assert.equal(result.audience_assignment_keys, undefined);
      }
      assert.deepEqual(await decision(original, food, newClient), { approved: false, reason: "assignment_unavailable" });
    }
    await assign(newClient, owner.uid);
    try {
      for (const { food, member, expected } of modes) {
        for (const [index, id] of [client, peerClient, newClient].entries()) {
          assert.equal((await decision(original, food, id))?.approved, expected[index]);
          assert.equal((await decision(listSource, member, id))?.approved, expected[index]);
          assert.equal((await decision(member, listSource, id))?.approved, expected[index]);
          assert.deepEqual(await decision(food, original, id), { approved: false, reason: "no_approval" });
        }
      }
      const results = await get(endpoint + "/eligibility", owner.uid, {
        client_id: peerClient, original_food_id: original,
      }).query("alternative_food_id=strawberries-raw&alternative_food_id=green-kiwi-raw").expect(200);
      assert.deepEqual(results.body.data.decisions, [
        { alternative_food_id: "strawberries-raw", approved: true, individual_approval_id: approvalRecordId({
          kind: "food_approval", original_food_id: original, alternative_food_id: "strawberries-raw",
        }), exchange_list_ids: [] },
        { alternative_food_id: "green-kiwi-raw", approved: false, reason: "audience_restricted" },
      ]);
    } finally {
      await assign(newClient, null);
    }
  });

  it("Given overlapping audiences, when eligibility is resolved, then audiences intersect and independent exclusions prevail", async () => {
    const original = "chicken-breast-roasted", alternative = "turkey-breast-roasted";
    const direct = { kind: "food_approval", original_food_id: original, alternative_food_id: alternative } as const;
    const firstList = await createList("audience-overlap-a", [original, alternative]);
    const secondList = await createList("audience-overlap-b", [original, alternative]);
    const first = { kind: "exchange_list_approval", exchange_list_id: firstList } as const;
    const second = { kind: "exchange_list_approval", exchange_list_id: secondList } as const;
    const denied = { approved: false, reason: "audience_restricted" };
    await assign(newClient, owner.uid);
    try {
      await setAudience(direct, 0, "selected_only", [client]).expect(200);
      await change(first, 0).expect(200);
      assert.deepEqual(await decision(original, alternative, peerClient), denied);
      assert.deepEqual(await decision(original, alternative, client), {
        approved: true, individualApprovalId: approvalRecordId(direct), exchangeListIds: [firstList],
      });

      await setAudience(direct, 1, "all_clients", []).expect(200);
      await setAudience(first, 1, "all_except_selected", [client]).expect(200);
      assert.deepEqual(await decision(original, alternative, client), denied);
      assert.equal((await decision(original, alternative, peerClient))?.approved, true);

      await setAudience(first, 2, "selected_only", [client, peerClient]).expect(200);
      await setAudience(second, 0, "selected_only", [peerClient, newClient]).expect(200);
      assert.deepEqual(await decision(original, alternative, client), denied);
      assert.deepEqual(await decision(original, alternative, newClient), denied);
      assert.deepEqual(await decision(original, alternative, peerClient), {
        approved: true, individualApprovalId: approvalRecordId(direct), exchangeListIds: [firstList, secondList].sort(),
      });
      await setAudience(second, 1, "selected_only", [newClient]).expect(200);
      for (const id of [client, peerClient, newClient]) assert.deepEqual(await decision(original, alternative, id), denied);
      await change(second, 2, "revoked").expect(200);
      assert.equal((await decision(original, alternative, client))?.approved, true);
      await change(second, 3).expect(200);
      assert.deepEqual(await decision(original, alternative, client), denied);
      await request(api).post("/exchange-lists/" + secondList + "/archive")
        .set("Authorization", "Bearer " + tokens[owner.uid]).send({ revision: 1 }).expect(200);
      assert.equal((await decision(original, alternative, client))?.approved, true);

      const individualBlock = { ...direct, kind: "food_pair_exclusion" } as const;
      const clientBlock = { kind: "client_exclusion", client_id: client, alternative_food_id: alternative } as const;
      await change(individualBlock, 0).expect(200);
      assert.deepEqual(await decision(original, alternative, peerClient), { approved: false, reason: "food_pair_exclusion" });
      await change(clientBlock, 0).expect(200);
      assert.deepEqual(await decision(original, alternative, client), { approved: false, reason: "client_exclusion" });
      await change(individualBlock, 1, "revoked").expect(200);
      await setAudience(first, 3, "all_clients", []).expect(200);
      assert.deepEqual(await decision(original, alternative, client), { approved: false, reason: "client_exclusion" });
      await setAudience(first, 4, "selected_only", [peerClient]).expect(200);
      await change(clientBlock, 1, "revoked").expect(200);
      assert.deepEqual(await decision(original, alternative, client), denied);
      const updates = (await get(historyEndpoint, owner.uid, {
        exchange_list_id: firstList, action: "exchange_list_approval_updated",
      }).expect(200)).body.data.entries;
      assert.deepEqual(updates.map((entry: DocumentData) => entry.after.revision), [5, 4, 3, 2]);
      assert.deepEqual(updates[0].after.audience_client_ids, [peerClient]);
    } finally {
      await assign(newClient, null);
    }
  });

  it("Given audience management, when callers read or submit selections, then access and input are validated", async () => {
    const relation = { kind: "food_approval", original_food_id: "avocado-raw", alternative_food_id: "carrot-raw" } as const;
    const input = { ...relation, status: "active", revision: 0 };
    const put = (fields: Record<string, unknown>, uid = owner.uid as string) => request(api).put(endpoint)
      .set("Authorization", "Bearer " + tokens[uid]).send({ ...input, ...fields });
    for (const bad of [
      { audience_mode: "unknown", audience_client_ids: [] },
      { audience_mode: "selected_only" },
      { audience_client_ids: [client] },
      { audience_mode: "selected_only", audience_client_ids: [] },
      { audience_mode: "all_except_selected", audience_client_ids: [] },
      { audience_mode: "all_clients", audience_client_ids: [client] },
      { audience_mode: "selected_only", audience_client_ids: "client" },
      { audience_mode: "selected_only", audience_client_ids: [null] },
      { audience_mode: "selected_only", audience_client_ids: ["bad/path"] },
      { audience_mode: "selected_only", audience_client_ids: Array(101).fill(client) },
      { audience_mode: "all_clients", audience_client_ids: [], audience_assignment_keys: {} },
      { reselect_client_ids: [client] },
      { audience_mode: "all_except_selected", audience_client_ids: [client], reselect_client_ids: [client] },
      { audience_mode: "selected_only", audience_client_ids: [client], reselect_client_ids: [peerClient] },
      { audience_mode: "all_clients", audience_client_ids: [], dietitian_id: other },
      { kind: "food_pair_exclusion", audience_mode: "all_clients", audience_client_ids: [] },
      { kind: "client_exclusion", client_id: client, original_food_id: undefined,
        audience_mode: "all_clients", audience_client_ids: [] },
    ]) await put(bad).expect(400);
    for (const id of [anotherClient, newClient, owner.uid, "no-client"]) {
      const denied = await put({ audience_mode: "selected_only", audience_client_ids: [id] }).expect(403);
      assert.ok(!JSON.stringify(denied.body).includes('"'+id+'"'));
    }
    const account = db.doc("users/" + peerClient);
    await account.update({ account_status: "inactive" });
    try {
      await put({ audience_mode: "all_except_selected", audience_client_ids: [peerClient] }).expect(403);
    } finally {
      await account.update({ account_status: "active" });
    }
    await put({ audience_mode: "selected_only", audience_client_ids: [client] }, client).expect(403);
    await get(endpoint, client, { status: "all" }).expect(403);
    await get(historyEndpoint, client, { action: "food_approval_updated" }).expect(403);
    for (const uid of [owner.uid, client]) {
      await get(endpoint + "/eligibility", uid, {
        client_id: anotherClient, original_food_id: "avocado-raw", alternative_food_id: "carrot-raw",
      }).expect(403);
    }
    assert.equal((await approvalDocument(relation).get()).exists, false);
  });

  it("Given a returning client, when historical selections are filtered, then explicit reselection is required", async () => {
    const original = "avocado-raw", alternative = "cucumber-raw-with-peel";
    const approval = { kind: "food_approval", original_food_id: original, alternative_food_id: alternative } as const;
    const history = async () => {
      const data = (await get(historyEndpoint, owner.uid, { food_id: original }).expect(200)).body.data;
      assert.doesNotMatch(JSON.stringify(data), /audience_assignment_keys/);
      return (data.entries as DocumentData[]).filter(entry => entry.approval_id === approvalRecordId(approval));
    };
    const audienceFields = (snapshot: DocumentData) => [
      snapshot.audience_mode, snapshot.audience_client_ids,
      snapshot.audience_selection_count, snapshot.audience_obsolete_count,
    ];
    const created = (await setAudience(approval, 0, "selected_only", [client]).expect(200)).body.data.approval;
    assert.deepEqual(audienceFields((await history())[0]!.after), ["selected_only", [client], 1, 0]);
    const auditRef = approvalScope(db, owner.uid).history.doc((await approvalDocument(approval).get()).get("history_id"));
    const stored = (await auditRef.get()).data()!;
    assert.ok(stored.after.audience_assignment_keys[client]);

    await assign(client, other);
    try {
      assert.deepEqual(audienceFields((await history())[0]!.after), ["selected_only", [], 1, 1]);
      await setAudience(approval, created.revision, "selected_only", [client], [client]).expect(409);
    } finally {
      await assign(client, owner.uid);
    }
    const refreshed = await managed(approval);
    assert.equal(refreshed.revision, created.revision);
    assert.deepEqual(audienceFields(refreshed), ["selected_only", [], 1, 1]);
    assert.deepEqual(audienceFields((await history())[0]!.after), ["selected_only", [], 1, 1]);
    const selection = [...created.audience_client_ids, peerClient];
    const conflict = await setAudience(approval, created.revision, "selected_only", selection).expect(409);
    assert.equal(conflict.body.code, "approval-changed");
    assert.equal((await history()).length, 1);
    assert.equal((await managed(approval)).revision, created.revision);
    for (const id of [client, peerClient]) {
      assert.deepEqual(await decision(original, alternative, id), { approved: false, reason: "audience_restricted" });
    }

    const selectAgain = () => setAudience(approval, refreshed.revision, "selected_only", selection, [client]);
    const updated = (await selectAgain().expect(200)).body.data.approval;
    assert.deepEqual((await selectAgain().expect(200)).body.data.approval, updated);
    assert.doesNotMatch(JSON.stringify(updated), /audience_assignment_keys|reselect_client_ids/);
    assert.equal((await decision(original, alternative, client))?.approved, true);
    assert.equal((await decision(original, alternative, peerClient))?.approved, true);
    await assign(peerClient, other);
    try {
      const entries = await history();
      assert.equal(entries.length, 2);
      assert.equal(entries[0]!.action, "food_approval_updated");
      assert.deepEqual(audienceFields(entries[0]!.before), ["selected_only", [], 1, 1]);
      assert.deepEqual(audienceFields(entries[0]!.after), ["selected_only", [client], 2, 1]);
      assert.deepEqual(audienceFields(entries[1]!.after), ["selected_only", [], 1, 1]);
      assert.ok(!JSON.stringify(entries).includes(peerClient));
      assert.deepEqual((await auditRef.get()).data(), stored);
    } finally {
      await assign(peerClient, owner.uid);
    }
  });

  it("Given positive selections, when an assignment ends, then obsolete selections cannot transfer to a new assignment", async () => {
    const original = "red-bell-pepper-raw", alternative = "cucumber-raw-with-peel";
    const approval = { kind: "food_approval", original_food_id: original, alternative_food_id: alternative } as const;
    const created = (await setAudience(approval, 0, "selected_only", [client, peerClient]).expect(200)).body.data.approval;
    const denied = { approved: false, reason: "audience_restricted" };
    assert.equal((await decision(original, alternative, client))?.approved, true);
    await assign(client, other);
    try {
      assert.deepEqual(await decision(original, alternative, client), { approved: false, reason: "no_approval" });
      const row = await managed(approval);
      assert.deepEqual(row.audience_client_ids, [peerClient]);
      assert.equal(row.audience_obsolete_count, 1);
      assert.equal(row.audience_selection_count, 2);
      assert.equal(row.audience_assignment_keys, undefined);
      await change(approval, 1, "revoked").expect(200);
      const restored = (await change(approval, 2).expect(200)).body.data.approval;
      assert.equal(restored.audience_mode, "selected_only");
      assert.equal(restored.created_at, created.created_at);
    } finally {
      await assign(client, null);
      await assign(client, owner.uid);
    }
    assert.deepEqual(await decision(original, alternative, client), denied);
    assert.equal((await managed(approval)).audience_obsolete_count, 1);
    await setAudience(approval, 3, "selected_only", [peerClient]).expect(200);
    assert.equal((await managed(approval)).audience_selection_count, 1);
    await setAudience(approval, 4, "selected_only", [client, peerClient]).expect(200);
    assert.equal((await decision(original, alternative, client))?.approved, true);
    assert.equal((await managed(approval)).audience_obsolete_count, 0);
    const changed = (await setAudience(approval, 5, "all_except_selected", [peerClient]).expect(200)).body.data.approval;
    assert.equal(changed.revision, 6);
    assert.deepEqual(await decision(original, alternative, peerClient), denied);
    await change(approval, 6, "revoked").expect(200);
    const reactivated = (await setAudience(approval, 7, "selected_only", [peerClient]).expect(200)).body.data.approval;
    assert.equal(reactivated.id, created.id);
    assert.equal(reactivated.revision, 8);
    assert.equal((await decision(original, alternative, peerClient))?.approved, true);
    assert.deepEqual(await decision(original, alternative, client), denied);
  });

  it("Given audience updates, when data is saved and read, then history survives normalization and malformed audiences deny access", async t => {
    const original = "black-beans-boiled", alternative = "chickpeas-boiled";
    const approval = { kind: "food_approval", original_food_id: original, alternative_food_id: alternative } as const;
    const legacy = (await change(approval, 0).expect(200)).body.data.approval;
    assert.equal(legacy.audience_mode, undefined);
    const updated = (await setAudience(approval, 1, "selected_only", [peerClient, client, peerClient]).expect(200)).body.data.approval;
    assert.equal(updated.revision, 2);
    assert.equal(updated.id, legacy.id);
    assert.deepEqual(updated.audience_client_ids, [client, peerClient]);
    assert.deepEqual((await setAudience(approval, 1, "selected_only", [client, peerClient]).expect(200)).body.data.approval, updated);
    assert.deepEqual((await setAudience(approval, 2, "selected_only", [peerClient, client]).expect(200)).body.data.approval, updated);
    assert.deepEqual((await change(approval, 2).expect(200)).body.data.approval, updated);
    assert.equal((await setAudience(approval, 1, "all_clients", []).expect(409)).body.code, "approval-changed");

    const results = await Promise.all([
      setAudience(approval, 2, "all_except_selected", [client]),
      setAudience(approval, 2, "selected_only", [client]),
    ]);
    assert.deepEqual(results.map(result => result.status).sort(), [200, 409]);
    const row = await managed(approval);
    assert.equal(row.revision, 3);
    assert.deepEqual(row.audience_client_ids, [client]);

    const scope = approvalScope(db, owner.uid);
    const events = await scope.history.where("approval_id", "==", approvalRecordId(approval)).get();
    const occupied = events.docs[0]!.ref;
    const originalTransaction = db.runTransaction.bind(db);
    await setAudience(approval, 3, "all_clients", []).expect(200);
    const list = await createList("malformed-audience-bypass", [original, alternative]);
    await change({ kind: "exchange_list_approval", exchange_list_id: list }, 0).expect(200);
    const reference = approvalDocument(approval);
    const currentlySaved = (await reference.get()).data()!;
    await reference.update({ audience_mode: "selected_only", audience_client_ids: FieldValue.delete() });
    try {
      assert.deepEqual(await decision(original, alternative), { approved: false, reason: "audience_restricted" });
    } finally {
      await reference.set(currentlySaved);
    }

    const inject = t.mock.method(db, "runTransaction", (handler: (tx: Transaction) => Promise<unknown>) =>
      originalTransaction(tx => {
        const create = tx.create.bind(tx);
        t.mock.method(tx, "create", (ref: DocumentReference, data: DocumentData) =>
          create(ref.parent.id === "history" ? occupied : ref, data));
        return handler(tx);
      }));
    try {
      await setAudience(approval, 4, "selected_only", [peerClient]).expect(500);
    } finally {
      inject.mock.restore();
    }
    assert.deepEqual((await reference.get()).data(), currentlySaved);
    const history = (await get(historyEndpoint, owner.uid, {
      food_id: original, action: "food_approval_updated",
    }).expect(200)).body.data.entries.filter((entry: DocumentData) => entry.approval_id === legacy.id);
    assert.deepEqual(history.map((entry: DocumentData) => entry.after.revision), [4, 3, 2]);
    assert.equal(history[2].before.audience_mode, undefined);
    assert.deepEqual(history[2].after.audience_client_ids, [client, peerClient]);
    assert.equal(history[2].after.audience_assignment_keys, undefined);
    const old = (await get(historyEndpoint, owner.uid, { food_id: original, action: "food_approval_added" }).expect(200))
      .body.data.entries.find((entry: DocumentData) => entry.approval_id === legacy.id);
    assert.equal(old.after.audience_mode, undefined);
  });

  it("Given 100 overlapping selections, when management and history load, then bounded reads deduplicate clients", async t => {
    const source = foodCatalogueSeed.at(-1)!.id;
    const alternatives = foodCatalogueSeed.slice(-9, -1).map(food => food.id);
    const groups: string[][] = [];
    for (let group = 0; group < 7; group++) {
      const ids = Array.from({ length: 100 }, (_, index) => `approval-batch-${group}-${String(index).padStart(3, "0")}`);
      const batch = db.batch();
      for (const id of ids) {
        batch.set(db.doc("users/" + id), { role: "client", account_status: "active", created_at: time, updated_at: time });
        batch.set(db.doc("client_assignments/" + id), {
          client_id: id, dietitian_id: owner.uid, active: true, version: 1, assigned_at: time.toDate().toISOString(),
        });
      }
      await batch.commit();
      groups.push(ids);
    }
    for (const [index, alternative] of alternatives.entries()) {
      const relation = { kind: "food_approval", original_food_id: source, alternative_food_id: alternative } as const;
      const ids = groups[index] ?? groups[1]!;
      const result = (await setAudience(relation, 0, "selected_only", ids).expect(200)).body.data.approval;
      assert.deepEqual(result.audience_client_ids, ids);
      assert.equal(result.audience_selection_count, 100);
      assert.equal(result.audience_obsolete_count, 0);
    }
    const relation = { kind: "food_approval", original_food_id: source, alternative_food_id: alternatives[0]! } as const;
    await setAudience(relation, 1, "selected_only", groups[1]!).expect(200);

    const reads: Record<"assignments" | "accounts", string[][]> = { assignments: [], accounts: [] };
    const runTransaction = db.runTransaction.bind(db);
    const observe = t.mock.method(db, "runTransaction", (handler: (tx: Transaction) => Promise<unknown>,
      options?: FirebaseFirestore.ReadOnlyTransactionOptions) => runTransaction(tx => {
      const getAll = tx.getAll.bind(tx);
      t.mock.method(tx, "getAll", (...args: Parameters<Transaction["getAll"]>) => {
        const refs = args.filter((arg): arg is DocumentReference => "parent" in arg);
        const path = refs[0]?.parent.id;
        if (path === "client_assignments") reads.assignments.push(refs.map(ref => ref.id));
        if (path === "users") reads.accounts.push(refs.map(ref => ref.id));
        return getAll(...args);
      });
      return handler(tx);
    }, options));
    try {
      for (const [path, field, expectedCount] of [[endpoint, "approvals", 8], [historyEndpoint, "entries", 9]] as const) {
        reads.assignments.length = 0;
        reads.accounts.length = 0;
        const result = (await get(path, owner.uid, { food_id: source }).expect(200)).body.data;
        assert.equal(result[field].length, expectedCount);
        assert.doesNotMatch(JSON.stringify(result), /audience_assignment_keys/);
        const expectedIds = field === "approvals" ? groups.slice(1).flat() : groups.flat();
        for (const calls of Object.values(reads)) {
          assert.deepEqual(calls.map(call => call.length), [500, expectedIds.length - 500]);
          assert.deepEqual(calls.flat().sort(), expectedIds.sort());
        }
        if (field === "entries") {
          const update = result.entries.find((entry: DocumentData) => entry.action === "food_approval_updated");
          assert.deepEqual(update.before.audience_client_ids, groups[0]);
          assert.deepEqual(update.after.audience_client_ids, groups[1]);
        }
      }
    } finally {
      observe.mock.restore();
    }
  });

  async function clientTimeline(id: string, query: Record<string, string> = {}, uid = owner.uid as string) {
    const entries: DocumentData[] = [];
    const cursors = new Set<string>();
    let after: string | null = null;
    do {
      const page: DocumentData = (await get(clientHistoryEndpoint, uid, {
        client_id: id, ...query, ...(after ? { after } : {}),
      }).expect(200)).body.data;
      entries.push(...page.entries);
      after = page.next_cursor;
      if (after) {
        assert.ok(!cursors.has(after));
        cursors.add(after);
      }
    } while (after);
    return entries;
  }

  it("Given individual approval changes, when a timeline loads, then both sides appear without unrelated edits or private data", async () => {
    await assign(timelineClient, owner.uid);
    await assign(timelinePeer, owner.uid);
    const alternative = await createFood(owner.uid, "Timeline rice patties");
    const approval = { ...pair, alternative_food_id: alternative };
    const audience = (revision: number, mode: string, ids: string[]) =>
      setAudience(approval, revision, mode, ids).expect(200);
    await change(approval, 0, "active", "Private note about " + timelinePeer).expect(200);
    const generalAudit = approvalScope(db, owner.uid).history.doc((await approvalDocument(approval).get()).get("history_id"));
    const originalAudit = (await generalAudit.get()).data();
    await audience(1, "all_except_selected", [timelinePeer]);
    await audience(2, "selected_only", [timelinePeer]);
    await audience(3, "selected_only", [timelineClient, timelinePeer]);
    await audience(4, "selected_only", [timelineClient, timelinePeer, peerClient]);
    await audience(5, "selected_only", [timelinePeer, peerClient]);
    await audience(6, "selected_only", [timelineClient, timelinePeer]);
    await audience(7, "all_except_selected", [timelineClient, timelinePeer]);
    await audience(8, "all_except_selected", [timelineClient, timelinePeer, peerClient]);
    await audience(9, "all_except_selected", [timelinePeer, peerClient]);
    await audience(10, "all_except_selected", [timelineClient, timelinePeer, peerClient]);
    await change(approval, 11, "revoked", "Private revocation reason").expect(200);
    await change(approval, 12).expect(200);
    const excludedPair = { ...approval, kind: "food_pair_exclusion" } as const;
    await change(excludedPair, 0).expect(200);
    await change(excludedPair, 1, "revoked").expect(200);

    const query = { food_id: alternative };
    const direct = await clientTimeline(timelineClient, query);
    const configurations = (rows: DocumentData[]) => rows.map(entry => [
      entry.event_type, entry.before?.client_configuration, entry.after.client_configuration,
    ]);
    const included = "explicitly_included", excluded = "explicitly_excluded", implicit = "not_explicitly_configured";
    assert.deepEqual(configurations(direct), [
      ["reactivated", excluded, excluded], ["revoked", excluded, excluded],
      ["audience_changed", implicit, excluded], ["audience_changed", excluded, implicit],
      ["audience_changed", included, excluded], ["audience_changed", implicit, included],
      ["audience_changed", included, implicit], ["audience_changed", implicit, included],
    ]);
    assert.ok(direct.every(entry => entry.event_scope === "client_specific"));
    assert.equal(direct[4]!.before.audience_mode, "selected_only");
    assert.equal(direct[4]!.after.audience_mode, "all_except_selected");
    const peer = await clientTimeline(timelinePeer, query);
    assert.deepEqual(configurations(peer), [
      ["reactivated", excluded, excluded], ["revoked", excluded, excluded],
      ["audience_changed", included, excluded], ["audience_changed", excluded, included],
      ["audience_changed", implicit, excluded],
    ]);

    const combined = await clientTimeline(timelineClient, { ...query, include_general_changes: "true" });
    assert.deepEqual(combined.filter(entry => entry.event_scope === "general").map(entry => entry.event_type),
      ["exclusion_removed", "exclusion_added", "audience_changed", "created"]);
    assert.deepEqual(combined.filter(entry => entry.event_scope === "client_specific"), direct);
    assert.equal(new Set(combined.map(entry => entry.id)).size, combined.length);
    assert.doesNotMatch(JSON.stringify(combined), /approval-timeline-peer|approval-client-c|audience_client_ids|assignment_keys|Private/);
    assert.deepEqual((await generalAudit.get()).data(), originalAudit);
    assert.equal(originalAudit!.reason, "Private note about " + timelinePeer);
    const storedHistory = (await get(historyEndpoint, owner.uid, query).expect(200)).body.data.entries;
    assert.ok(storedHistory.some((entry: DocumentData) => entry.after.audience_client_ids?.includes(timelinePeer)));
  });

  it("Given exchange list audience actions, when manual exclusions apply, then each scope is respected", async () => {
    await assign(newClient, owner.uid);
    try {
      const listId = await createList("timeline-exchanges");
      const list = { kind: "exchange_list_approval", exchange_list_id: listId } as const;
      const unrelated = { ...list, exchange_list_id: await createList("timeline-exchanges-unrelated") };
      await setAudience(list, 0, "selected_only", [timelinePeer]).expect(200);
      await setAudience(list, 1, "selected_only", [newClient, timelinePeer]).expect(200);
      await setAudience(list, 2, "selected_only", [timelinePeer]).expect(200);
      await setAudience(list, 3, "all_except_selected", [newClient]).expect(200);
      await change(list, 4, "revoked").expect(200);
      await change(list, 5).expect(200);
      await setAudience(list, 6, "all_except_selected", [timelinePeer]).expect(200);
      await setAudience(unrelated, 0, "selected_only", [timelinePeer]).expect(200);

      const target = { kind: "client_exclusion", client_id: newClient, alternative_food_id: brownRice } as const;
      const scopes = [
        target, { ...target, original_food_id: rice }, { ...target, exchange_list_id: listId },
        { ...target, original_food_id: rice, exchange_list_id: listId },
      ];
      for (const exclusion of scopes) {
        await change(exclusion, 0, "active", "Confidential").expect(200);
        await change(exclusion, 1, "revoked").expect(200);
      }
      const combined = await clientTimeline(newClient, { include_general_changes: "true" });
      const group = combined.filter(entry => entry.kind === "exchange_list_approval");
      assert.deepEqual(group.map(entry => [entry.event_type, entry.after.client_configuration]), [
        ["audience_changed", "not_explicitly_configured"], ["reactivated", "explicitly_excluded"],
        ["revoked", "explicitly_excluded"], ["audience_changed", "explicitly_excluded"],
        ["audience_changed", "not_explicitly_configured"], ["audience_changed", "explicitly_included"],
      ]);
      assert.ok(group.every(entry => entry.exchange_list_id === listId && entry.after.exchange_list_name === "Test cereals"));
      const exclusions = combined.filter(entry => entry.kind === "client_exclusion");
      assert.equal(exclusions.length, 8);
      for (const relationship of scopes) {
        const events = exclusions.filter(entry => entry.approval_id === approvalRecordId(relationship));
        assert.deepEqual(events.map(entry => [entry.event_type, entry.original_food_id, entry.exchange_list_id]), [
          ["exclusion_removed", "original_food_id" in relationship ? rice : undefined,
            "exchange_list_id" in relationship ? listId : undefined],
          ["exclusion_added", "original_food_id" in relationship ? rice : undefined,
            "exchange_list_id" in relationship ? listId : undefined],
        ]);
        assert.equal(events[0]!.after.food_labels[brownRice], "Brown rice (long-grain, cooked)");
      }
      assert.doesNotMatch(JSON.stringify(combined), /Confidential|approval-timeline-peer|assignment_keys/);
      const filtered = await clientTimeline(newClient, {
        exchange_list_id: listId, food_id: rice, action: "exchange_list_approval_updated",
        event_type: "audience_changed",
      });
      assert.equal(filtered.length, 4);
      assert.ok(filtered.every(entry => typeof entry.after.food_labels[rice] === "string"));
    } finally {
      await assign(newClient, null);
    }
  });

  it("Given a reassigned client, when they are reselected, then only the current assignment timeline appears", async () => {
    const query = { client_id: timelineClient, include_general_changes: "true" };
    await request(api).get(clientHistoryEndpoint).query(query).expect(401);
    for (const uid of [timelineClient, other, "approval-admin", "approval-staff", "approval-unverified"]) {
      await get(clientHistoryEndpoint, uid, query).expect(403);
    }
    await get(clientHistoryEndpoint, owner.uid, { ...query, client_id: newClient }).expect(403);
    for (const filters of [
      { ...query, dietitian_id: other }, { include_general_changes: "true" },
      { ...query, include_general_changes: "1" }, { ...query, event_type: "unknown" },
      { ...query, from: "2026-02-30" }, { ...query, after: "../bad" },
    ]) await get(clientHistoryEndpoint, owner.uid, filters as Record<string, string>).expect(400);

    const approval = { ...pair, alternative_food_id: await createFood(owner.uid, "Reassignment rice patties") };
    const exclusion = { kind: "client_exclusion", alternative_food_id: approval.alternative_food_id,
      client_id: timelineClient } as const;
    await setAudience(approval, 0, "selected_only", [timelineClient]).expect(200);
    await change(exclusion, 0).expect(200);
    const food = { food_id: approval.alternative_food_id };
    assert.deepEqual((await clientTimeline(timelineClient, food)).map(entry => entry.event_type), ["exclusion_added", "created"]);
    const account = db.doc("users/" + timelineClient);
    await account.update({ account_status: "inactive" });
    try {
      await get(clientHistoryEndpoint, owner.uid, query).expect(403);
    } finally {
      await account.update({ account_status: "active" });
    }
    await assign(timelineClient, other);
    await get(clientHistoryEndpoint, owner.uid, query).expect(403);
    assert.deepEqual(await clientTimeline(timelineClient, food, other), []);
    await assign(timelineClient, owner.uid);
    assert.deepEqual(await clientTimeline(timelineClient, { ...food, include_general_changes: "true" }), []);
    // Revoking or reactivating the old configuration does not restore its selected-only grant.
    await change(approval, 1, "revoked").expect(200);
    await change(approval, 2).expect(200);
    assert.deepEqual(await clientTimeline(timelineClient, { ...food, include_general_changes: "true" }), []);
    await setAudience(approval, 3, "selected_only", [timelineClient], [timelineClient]).expect(200);
    const [reselected, ...others] = await clientTimeline(timelineClient, food);
    assert.deepEqual(others, []);
    assert.equal(reselected!.event_type, "client_reselected");
    assert.equal(reselected!.before.client_configuration, "not_explicitly_configured");
    assert.equal(reselected!.after.client_configuration, "explicitly_included");

    // Account reactivation can keep assigned_at, but ends access to events from the old role revision.
    const assignment = db.doc("client_assignments/" + timelineClient);
    const access = db.doc("account_access/" + timelineClient);
    const batch = db.batch();
    batch.update(account, { role_revision: 1 });
    batch.update(assignment, { client_role_revision: 1 });
    batch.set(access, { revision: 1, updated_at: FieldValue.serverTimestamp() });
    await batch.commit();
    assert.deepEqual(await clientTimeline(timelineClient, { ...food, include_general_changes: "true" }), []);
  });

  it("Given tied events and assignment changes, when sparse timeline pages merge, then timestamp and ID ordering stays stable", async t => {
    const general = approvalScope(db, other).history;
    const manual = approvalScope(db, other, anotherClient).history;
    const exclusion = { ...pair, kind: "client_exclusion", client_id: anotherClient } as const;
    const date = { from: "2031-09-20", through: "2031-09-20" };
    const at = Timestamp.fromDate(new Date("2031-09-20T04:00:00.000Z"));
    const later = new Timestamp(at.seconds, 1000);
    const earlier = new Timestamp(at.seconds - 1, 0);
    const id = (n: number) => String(n).padStart(20, "0");
    const batch = db.batch();
    const seed = (dest: typeof general, n: number, occurredAt: Timestamp, revoked = false) => {
      const relation = dest === general ? pair : exclusion;
      batch.create(dest.doc(id(n)), {
        ...relation, approval_id: approvalRecordId(relation), actor_id: other, dietitian_id: other,
        action: `${relation.kind}_${revoked ? "removed" : "added"}`, occurred_at: occurredAt,
        before: revoked ? active : null,
        after: revoked ? { ...active, status: "revoked", revision: 2 } : active,
        reason: "Private stored note",
      });
    };
    seed(general, 0, later);
    for (let n = 1; n <= 70; n++) {
      seed(general, n, at);
      seed(manual, n, at);
    }
    for (let n = 71; n <= 133; n++) seed(general, n, earlier, n === 71);
    await batch.commit();

    const query = { client_id: anotherClient, include_general_changes: "true", ...date };
    const reads: { document: string[]; history: number[] } = { document: [], history: [] };
    const transaction = db.runTransaction.bind(db);
    const observe = t.mock.method(db, "runTransaction", <T>(handler: (tx: Transaction) => Promise<T>,
      options?: FirebaseFirestore.ReadOnlyTransactionOptions) => transaction(tx => {
      const get = tx.get.bind(tx);
      t.mock.method(tx, "get", async (target: DocumentReference | FirebaseFirestore.Query) => {
        if ("path" in target) {
          reads.document.push(target.path);
          return get(target);
        }
        const result = await get(target);
        reads.history.push(result.size);
        return result;
      });
      return handler(tx);
    }, options));
    try {
      const page = async (after?: string) => (await get(clientHistoryEndpoint, other, {
        ...query, ...(after ? { after } : {}),
      }).expect(200)).body.data;
      const first = await page();
      assert.deepEqual(reads.history, [51, 51]);
      assert.deepEqual(reads.document.sort(), [`client_assignments/${anotherClient}`, `users/${anotherClient}`, `users/${other}`]);
      assert.equal(first.entries.length, 50);
      assert.equal(first.entries[0].id, id(0)); // Newer nanosecond value despite the smaller ID.
      assert.equal(first.entries[49].kind, "client_exclusion");
      assert.ok(first.next_cursor);
      assert.doesNotMatch(JSON.stringify(first), /approval-client-a|assignment_keys|Private stored note/);

      await general.doc(id(134)).create({
        ...(await general.doc(id(0)).get()).data(), occurred_at: new Timestamp(at.seconds + 1, 0),
      });
      const all: DocumentData[] = [...first.entries];
      let next = first.next_cursor;
      for (let n = 0; next && n < 5; n++) {
        reads.history.length = 0;
        reads.document.length = 0;
        const nextPage = await page(next);
        assert.equal(reads.history.length, 2);
        assert.ok(reads.history.every(count => count <= 51));
        assert.equal(reads.document.length, 4);
        assert.notEqual(nextPage.next_cursor, next);
        all.push(...nextPage.entries);
        next = nextPage.next_cursor;
      }
      assert.equal(next, null);
      assert.deepEqual(all.map(entry => [entry.kind, entry.id]), [
        ["food_approval", id(0)],
        ...Array.from({ length: 70 }, (_, n) => [
          ["client_exclusion", id(70 - n)], ["food_approval", id(70 - n)],
        ]).flat(),
        ...Array.from({ length: 63 }, (_, n) => ["food_approval", id(133 - n)]),
      ]);
      assert.equal((await page()).entries[0].id, id(134));

      const sparseQuery = { ...query, event_type: "revoked" };
      const sparse = (await get(clientHistoryEndpoint, other, sparseQuery).expect(200)).body.data;
      assert.deepEqual(sparse.entries, []);
      assert.ok(sparse.next_cursor);
      assert.deepEqual((await clientTimeline(anotherClient, sparseQuery, other)).map(entry => entry.id), [id(71)]);
      const incompatibleFilters: Record<string, string>[] = [
        { event_type: "revoked" }, { include_general_changes: "false" }, { food_id: rice },
        { from: "2031-09-19" }, { exchange_list_id: "timeline-list" }, { action: "food_approval_added" },
      ];
      for (const incompatible of incompatibleFilters) {
        await get(clientHistoryEndpoint, other, {
          ...query, ...incompatible, after: first.next_cursor,
        }).expect(400);
      }
      const badAnchor = (first.next_cursor as string).replace(/\.[0-9]{20}\./, `.${id(999)}.`);
      const invalid = await get(clientHistoryEndpoint, other, { ...query, after: badAnchor }).expect(400);
      assert.equal(invalid.body.code, "invalid-history-cursor");
      const empty = (await get(clientHistoryEndpoint, other, { ...query, from: "2031-09-21", through: "2031-09-21" })
        .expect(200)).body.data;
      assert.deepEqual(empty, { entries: [], next_cursor: null });

      await assign(anotherClient, owner.uid);
      await get(clientHistoryEndpoint, other, { ...query, after: first.next_cursor }).expect(403);
      await assign(anotherClient, other);
      await get(clientHistoryEndpoint, other, { ...query, after: first.next_cursor }).expect(400);
    } finally {
      observe.mock.restore();
    }
  });

  it("Given historical exchange list snapshots, when history is filtered, then Nepal dates are inclusive and historic food IDs match", async () => {
    const list = { kind: "exchange_list_approval", exchange_list_id: "timeline-historical-list" } as const;
    const history = approvalScope(db, other).history;
    const previous = { ...active, exchange_list_name: "Former breakfast list", exchange_list_revision: 1,
      food_labels: { ...pairLabels, [rice]: "Historical white rice" } };
    const updated = { ...previous, revision: 2, exchange_list_name: "Renamed breakfast list", exchange_list_revision: 2,
      food_labels: { [brownRice]: pairLabels[brownRice], "roti-whole-wheat": "Roti" },
      audience_mode: "selected_only", audience_client_ids: ["unrelated-fictional-client"],
      audience_assignment_keys: { "unrelated-fictional-client": "1:0:" + time.toDate().toISOString() } };
    const boundary = Timestamp.fromDate(new Date("2032-09-19T18:15:00.000Z"));
    const nextDay = Timestamp.fromDate(new Date("2032-09-20T18:15:00.000Z"));
    const batch = db.batch();
    for (const [i, occurred_at] of [new Timestamp(boundary.seconds - 1, 999999000), boundary,
      new Timestamp(nextDay.seconds - 1, 999999000), nextDay].entries()) {
      batch.create(history.doc("timelineboundary000" + i), {
        ...list, approval_id: approvalRecordId(list), actor_id: other, dietitian_id: other,
        occurred_at, action: "exchange_list_approval_updated", before: previous, after: updated,
      });
    }
    await batch.commit();
    const rows = await clientTimeline(anotherClient, {
      from: "2032-09-20", through: "2032-09-20", exchange_list_id: list.exchange_list_id, food_id: rice,
      action: "exchange_list_approval_updated", event_type: "audience_changed", include_general_changes: "true",
    }, other);
    assert.deepEqual(rows.map(entry => entry.id), ["timelineboundary0002", "timelineboundary0001"]);
    assert.equal(rows[0]!.occurred_at, "2032-09-20T18:14:59.999Z");
    for (const row of rows) {
      assert.equal(row.event_scope, "general");
      assert.equal(row.before.food_labels[rice], "Historical white rice");
      assert.equal(row.before.exchange_list_name, "Former breakfast list");
      assert.equal(row.after.exchange_list_name, "Renamed breakfast list");
      assert.deepEqual(row.after.food_labels, {});
      assert.doesNotMatch(JSON.stringify(row), /unrelated-fictional-client/);
    }
  });

  it("Given a managed exchange list, when a client discovers and confirms a swap, then both histories record it", async () => {
    const quinoa = "quinoa-cooked";
    const foods = resolvePlanFoodItems([{ food_id: rice, amount: 200 }]);
    const meals = [{ title: "Lunch", items: foods }, { title: "Dinner", items: foods }];
    const plan = db.collection("diet_plans").doc();
    const membershipStart = Date.now() - 60_000;
    await Promise.all([flowClient, flowPeer].flatMap(uid => [
      db.doc(`users/${uid}`).update({ date_of_birth: "1990-01-01" }),
      new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
        age: 36, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
      }),
      db.doc(`customer_purchases/${uid}/purchases/active`).set({
        is_active: true, purchased_at: Timestamp.fromMillis(membershipStart),
        expires_at: Timestamp.fromMillis(membershipStart + 86_400_000),
      }),
    ]));
    await assign(flowClient, flowDietitian);
    await assign(flowPeer, flowDietitian);

    const listId = await createList("us55-swap-flow", [rice, quinoa, "dahi-plain", "chicken-breast-roasted"], flowDietitian);
    const relationship = { kind: "exchange_list_approval", exchange_list_id: listId } as const;
    const path = `/clients/${flowClient}/daily-meals`;
    const post = (url: string, body: Record<string, unknown>, uid = flowClient) =>
      request(api).post(url).set("Authorization", "Bearer " + tokens[uid]).send(body);
    const submit = (version: number, allergies: string, dietary_restrictions: string, uid = flowClient) =>
      post("/intakes/me/submit", {
        expected_client_id: uid, expected_version: version, expected_draft_revision: 0,
        request_id: "us52-intake-version-" + version, guardian_consent_confirmed: false,
        answers: {
          height_cm: "175", weight_kg: "70", dietary_preference: "Non-vegetarian", disliked_foods: "Quinoa",
          medical_history: "None", medications: "None", diabetes: "No", allergies, dietary_restrictions,
        },
      }, uid).expect(response => assert.equal(response.status, 200, response.body.error));
    await submit(0, "Milk", "Vegetarian");
    await submit(0, "None", "None", flowPeer);
    const now = Date.now();
    const date = nepalCalendarDate(now);
    const nextDate = nepalCalendarDate(now + 86_400_000);
    const publishedAt = Timestamp.fromMillis(now);
    const published = { client_id: flowClient, dietitian_id: flowDietitian, plan_id: plan.id,
      status: "published", version: 1, title: "Fixture plan", published_at: publishedAt,
      created_at: publishedAt, days: [{ day: 1, meals }, { day: 2, meals }] };
    await Promise.all([
      db.doc(`consultations/attended-${flowClient}`).set({ client_id: flowClient, status: "completed",
        completed_by: flowDietitian, scheduled_at: publishedAt, completed_at: publishedAt }),
      plan.set(published), plan.collection("versions").doc("1").set(published),
    ]);
    const discover = (uid = flowClient) =>
      post("/food-alternatives", { name: "Rice", portion: "200 g", food_id: rice }, uid).expect(200);
    const swap = (token?: string, uid = flowClient, meal = "meal-0") => post(path + "/swaps", {
      plan_id: plan.id, plan_version: 1, scheduled_date: date, meal_key: meal, index: 0,
      action: token ? "confirm" : "preview", token,
    }, uid);
    const readDay = async (day = date) => (await get(path, flowClient, { date: day }).expect(200)).body.data;
    assert.deepEqual((await discover()).body.data.foods, []);
    await change(relationship, 0, "active", undefined, flowClient).expect(403);
    await change(relationship, 0, "active", undefined, flowDietitian).expect(200);
    const dairy = { kind: "food_approval", original_food_id: rice, alternative_food_id: "dahi-plain" } as const;
    await change(dairy, 0, "active", undefined, flowDietitian).expect(200);
    const block = { kind: "food_pair_exclusion", original_food_id: rice, alternative_food_id: quinoa } as const;
    await change(block, 0, "active", undefined, flowDietitian).expect(200);
    const blocked = (await discover()).body.data;
    assert.deepEqual(blocked.foods, []);
    assert.equal(blocked.empty_reason, "restrictions-conflict");
    assert.equal(blocked.restrictions_checked, undefined);
    await change(block, 1, "revoked", undefined, flowDietitian).expect(200);
    const discovery = (await discover()).body.data;
    assert.equal(discovery.restrictions_checked, true);
    assert.deepEqual(discovery.foods.map((food: DocumentData) => [food.id, food.suggested_grams]), [[quinoa, 215]]);
    assert.deepEqual(new Set((await discover(flowPeer)).body.data.foods.map((food: DocumentData) => food.id)),
      new Set([quinoa, "dahi-plain", "chicken-breast-roasted"]));
    await swap(undefined, anotherClient).expect(403);
    await get(path, anotherClient, { date }).expect(403);

    const preview = (await swap().expect(200)).body.data;
    assert.equal(preview.restrictions_checked, true);
    assert.deepEqual(preview.options.map((row: DocumentData) => row.replacement.food_id), [quinoa]);
    assert.equal((await readDay()).food_swaps, undefined);
    const token: string = preview.options[0].token;
    await submit(1, " Milk and QUINOA ", "Vegetarian");
    assert.deepEqual((await swap().expect(200)).body.data.options, []);
    assert.equal((await discover()).body.data.empty_reason, "restrictions-conflict");
    const forgedRestrictions = await post(path + "/swaps", {
      plan_id: plan.id, plan_version: 1, scheduled_date: date, meal_key: "meal-0", index: 0,
      action: "confirm", token, allergies: [], dietary_restrictions: "None", allergen_tags: [],
    }).expect(400);
    assert.equal(forgedRestrictions.body.code, "restrictions-conflict");
    assert.equal((await readDay()).food_swaps, undefined);
    const swapDays = db.collection(`users/${flowClient}/food_swap_days`);
    assert.deepEqual(await swapDays.listDocuments(), []);

    await submit(2, "Milk", "Vegetarian");
    const refreshed = (await swap().expect(200)).body.data.options[0].token;
    await submit(3, "Milk", "Vegetarian; no quinoa");
    assert.equal((await swap(refreshed).expect(400)).body.code, "restrictions-conflict");
    assert.deepEqual(await swapDays.listDocuments(), []);
    assert.equal((await readDay()).food_swaps, undefined);
    assert.equal((await discover(flowPeer)).body.data.foods.length, 3);

    await submit(4, "Milk", "Vegetarian");
    const compatible = (await swap().expect(200)).body.data.options[0].token;
    await submit(5, "Milk", "Vegetarian and no sesame");
    const confirmations = await Promise.all([swap(compatible), swap(compatible)]);
    assert.deepEqual(confirmations.map(response => response.status).sort(), [200, 400]);
    const updated = await readDay();
    assert.deepEqual(updated.food_swaps.map((row: DocumentData) => [row.meal_key, row.index, row.replacement.food_id]), [["meal-0", 0, quinoa]]);
    assert.deepEqual(updated.plan.days, published.days);
    assert.equal((await readDay(nextDate)).food_swaps, undefined);

    const dinner: string = (await swap(undefined, flowClient, "meal-1").expect(200)).body.data.options[0].token;
    const exclusion = { kind: "client_exclusion", client_id: flowClient, alternative_food_id: quinoa } as const;
    await change(exclusion, 0, "active", undefined, owner.uid).expect(403);
    await change(exclusion, 0, "active", undefined, flowDietitian).expect(200);
    assert.deepEqual((await discover()).body.data.foods, []);
    assert.equal((await swap(dinner, flowClient, "meal-1").expect(400)).body.code, "swap-unavailable");
    await change(exclusion, 1, "revoked", undefined, flowDietitian).expect(200);
    assert.equal((await discover()).body.data.foods[0].id, quinoa);
    await assign(flowClient, other);
    assert.deepEqual((await discover()).body.data.foods, []);
    await swap(dinner, flowClient, "meal-1").expect(400);
    await get(clientHistoryEndpoint, flowDietitian, { client_id: flowClient }).expect(403);
    await assign(flowClient, flowDietitian);
    await swap(dinner, flowClient, "meal-1").expect(400);
    await change(relationship, 1, "revoked", undefined, flowDietitian).expect(200);
    assert.deepEqual((await discover()).body.data.foods, []);

    assert.deepEqual((await plan.collection("versions").doc("1").get()).get("days"), published.days);
    assert.equal((await readDay()).food_swaps.length, 1);
    const [swapDay] = await db.collection(`users/${flowClient}/food_swap_days`).listDocuments();
    const events = await swapDay!.collection("items/meal-0-0/history").get();
    assert.equal(events.size, 1);
    assert.equal(events.docs[0]!.get("original.food_id"), rice);
    assert.equal(events.docs[0]!.get("replacement.food_id"), quinoa);
    assert.deepEqual(events.docs[0]!.get("list_ids"), [listId]);
    const history = (await get(historyEndpoint, flowDietitian, { exchange_list_id: listId }).expect(200)).body.data.entries;
    assert.deepEqual(history.map((row: DocumentData) => row.action), ["exchange_list_approval_removed", "exchange_list_approval_added"]);

    await submit(6, "None", "None");
    const custom = await createFood(flowDietitian, "Snack", ["Paneer"]);
    await change({ kind: "food_approval", original_food_id: rice, alternative_food_id: custom },
      0, "active", undefined, flowDietitian).expect(200);
    assert.ok((await discover()).body.data.foods.some((food: DocumentData) => food.id === custom));
    const customOption = (await swap(undefined, flowClient, "meal-1").expect(200)).body.data.options
      .find((option: DocumentData) => option.replacement.food_id === custom);
    assert.ok(customOption);

    await submit(7, "Milk", "None");
    assert.partialDeepStrictEqual((await discover()).body.data, { foods: [], empty_reason: "restrictions-conflict" });
    assert.partialDeepStrictEqual((await swap(undefined, flowClient, "meal-1").expect(200)).body.data,
      { options: [], empty_reason: "restrictions-conflict" });
    assert.equal((await swap(customOption.token, flowClient, "meal-1").expect(400)).body.code, "restrictions-conflict");
    await submit(8, "Unclassified fixture allergen", "None");
    assert.partialDeepStrictEqual((await discover()).body.data,
      { foods: [], empty_reason: "restriction-information-required" });
    assert.partialDeepStrictEqual((await swap(undefined, flowClient, "meal-1").expect(200)).body.data,
      { options: [], empty_reason: "restriction-information-required" });
    assert.equal((await swap(customOption.token, flowClient, "meal-1").expect(400)).body.code,
      "restriction-information-required");
    const dinnerSwap = swapDay!.collection("items").doc("meal-1-0");
    assert.equal((await dinnerSwap.get()).exists, false);
    assert.equal((await dinnerSwap.collection("history").get()).empty, true);
    assert.deepEqual((await readDay()).food_swaps, updated.food_swaps);
  });

});
