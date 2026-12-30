import { createHash } from "node:crypto";
import { FieldPath, FieldValue, Firestore, QueryDocumentSnapshot, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, FirestoreAccountService, getCurrentAssignment, identifier } from "./account_service";
import { auditDateRange } from "./audit_reader";
import { PermissionDeniedError } from "./authorization_policy";
import { customFoodCollection } from "./custom_foods";
import { AuthenticatedUser } from "./domain";
import { exchangeListCollection, exchangeListLimits } from "./exchange_lists";
import { catalogueFoodById, isCatalogueFoodId, isCustomFoodId } from "./food_catalogue";
import { isRecord, requireDietitian } from "./meal_library";

const kinds = ["food_approval", "exchange_list_approval", "food_pair_exclusion", "client_exclusion"] as const;
type Kind = typeof kinds[number];
const actions = kinds.flatMap(kind => [`${kind}_added`, `${kind}_removed`] as const);
type Action = typeof actions[number];

type FoodPair = { original_food_id: string; alternative_food_id: string };
export type ApprovalRelationship =
  | ({ kind: "food_approval" | "food_pair_exclusion" } & FoodPair)
  | { kind: "exchange_list_approval"; exchange_list_id: string }
  | { kind: "client_exclusion"; client_id: string; alternative_food_id: string;
      original_food_id?: string; exchange_list_id?: string };

type State = { status: "active" | "revoked"; revision: number };
type ApprovalSnapshot = State & {
  food_labels: Record<string, string>;
  exchange_list_name?: string;
  exchange_list_revision?: number;
};

const pageSize = 50;
const maxReasonLength = 500;
const recordId = /^[a-f0-9]{64}$/;
const historyId = /^[A-Za-z0-9]{20}$/;
const validId = (value: unknown): value is string =>
  typeof value === "string" && /^[A-Za-z0-9_-]{1,128}$/.test(value) && !/^__.*__$/.test(value);
const invalidRecord = () => new Error("Invalid stored food alternative approval data.");

export class FoodAlternativeApprovalError extends Error {
  constructor(readonly statusCode: 404 | 409, readonly code: string, message: string) {
    super(message);
  }
}

export function approvalScope(db: Firestore, uid: string, clientId?: string) {
  const scope = db.collection(`users/${identifier(uid)}/food_alternative_scopes`)
    .doc(clientId === undefined ? "general" : `client-${identifier(clientId)}`);
  return { records: scope.collection("approvals"), history: scope.collection("history") };
}

// The key preserves direction and keeps exclusions distinct from approvals.
export function approvalRecordId(relationship: ApprovalRelationship): string {
  return createHash("sha256").update(JSON.stringify([
    relationship.kind,
    "client_id" in relationship ? relationship.client_id : null,
    "original_food_id" in relationship ? relationship.original_food_id : null,
    "alternative_food_id" in relationship ? relationship.alternative_food_id : null,
    "exchange_list_id" in relationship ? relationship.exchange_list_id : null,
  ])).digest("hex");
}

function parseRelationship(data: Record<string, unknown>, invalid = invalidRecord): ApprovalRelationship {
  const { kind, original_food_id, alternative_food_id, exchange_list_id, client_id } = data;
  if (original_food_id !== undefined && !isCatalogueFoodId(original_food_id) ||
      alternative_food_id !== undefined && !isCatalogueFoodId(alternative_food_id) ||
      exchange_list_id !== undefined && !validId(exchange_list_id) ||
      client_id !== undefined && !validId(client_id) ||
      original_food_id !== undefined && original_food_id === alternative_food_id) throw invalid();

  if ((kind === "food_approval" || kind === "food_pair_exclusion") &&
      original_food_id && alternative_food_id && exchange_list_id === undefined && client_id === undefined) {
    return { kind, original_food_id, alternative_food_id };
  }
  if (kind === "exchange_list_approval" && exchange_list_id &&
      original_food_id === undefined && alternative_food_id === undefined && client_id === undefined) {
    return { kind, exchange_list_id };
  }
  if (kind === "client_exclusion" && client_id && alternative_food_id) {
    return { kind, client_id, alternative_food_id,
      ...(original_food_id === undefined ? {} : { original_food_id }),
      ...(exchange_list_id === undefined ? {} : { exchange_list_id }) };
  }
  throw invalid();
}

const clientOf = (relationship: ApprovalRelationship) => "client_id" in relationship ? relationship.client_id : undefined;
const listOf = (relationship: ApprovalRelationship) => "exchange_list_id" in relationship ? relationship.exchange_list_id : undefined;
const sourceOf = (relationship: ApprovalRelationship) => "original_food_id" in relationship ? relationship.original_food_id : undefined;
const alternativeOf = (relationship: ApprovalRelationship) => "alternative_food_id" in relationship ? relationship.alternative_food_id : undefined;
const positiveInteger = (value: unknown): value is number => typeof value === "number" && Number.isSafeInteger(value) && value > 0;

function scopedRelationship(data: Record<string, unknown>, uid: string, clientId?: string) {
  const relationship = parseRelationship(data);
  if (data.dietitian_id !== uid || clientOf(relationship) !== clientId) throw invalidRecord();
  return relationship;
}

function readState({ status, revision }: Record<string, unknown>): State {
  if ((status !== "active" && status !== "revoked") || !positiveInteger(revision)) throw invalidRecord();
  return { status, revision };
}

function readApproval(id: string, data: Record<string, unknown>, uid: string, clientId?: string) {
  const relationship = scopedRelationship(data, uid, clientId);
  const { created_at, updated_at, created_by, updated_by } = data;
  if (id !== approvalRecordId(relationship) || created_by !== uid || updated_by !== uid ||
      !(created_at instanceof Timestamp) || !(updated_at instanceof Timestamp) ||
      created_at.valueOf() > updated_at.valueOf()) throw invalidRecord();
  return {
    id, ...relationship, ...readState(data), dietitian_id: uid, created_by, updated_by,
    created_at: created_at.toDate().toISOString(), updated_at: updated_at.toDate().toISOString(),
  };
}

function readSnapshot(value: unknown, relationship: ApprovalRelationship): ApprovalSnapshot {
  if (!isRecord(value) || !isRecord(value.food_labels)) throw invalidRecord();
  const { food_labels, exchange_list_name, exchange_list_revision } = value;
  const labels = Object.entries(food_labels).map(([id, name]) => {
    if (!isCatalogueFoodId(id) || typeof name !== "string" ||
        !name.trim() || name.length > 120) throw invalidRecord();
    return [id, name] as const;
  });
  const source = sourceOf(relationship);
  const alternative = alternativeOf(relationship);
  const hasList = listOf(relationship) !== undefined;
  if ((source !== undefined && !Object.hasOwn(food_labels, source)) ||
      (alternative !== undefined && !Object.hasOwn(food_labels, alternative))) throw invalidRecord();

  if (hasList) {
    if (typeof exchange_list_name !== "string" || !exchange_list_name.trim() ||
        exchange_list_name.length > exchangeListLimits.nameMaxLength || !positiveInteger(exchange_list_revision) ||
        labels.length < exchangeListLimits.minItems ||
        labels.length > exchangeListLimits.maxItems + Number(!!source) + Number(!!alternative)) throw invalidRecord();
    return { ...readState(value), food_labels: Object.fromEntries(labels),
      exchange_list_name, exchange_list_revision };
  }
  if (exchange_list_name !== undefined || exchange_list_revision !== undefined ||
      labels.length !== (source === undefined ? 1 : 2)) throw invalidRecord();
  return { ...readState(value), food_labels: Object.fromEntries(labels) };
}

function readChange(relationship: ApprovalRelationship, beforeValue: unknown, afterValue: unknown) {
  const before = beforeValue === null ? null : readSnapshot(beforeValue, relationship);
  const after = readSnapshot(afterValue, relationship);
  if (after.revision !== (before?.revision ?? 0) + 1 ||
      after.status === before?.status || (!before && after.status !== "active")) throw invalidRecord();
  const action: Action = `${relationship.kind}_${after.status === "active" ? "added" : "removed"}`;
  return { action, before, after };
}

function parseReason(value: unknown): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== "string" || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(value) ||
      value.trim().length > maxReasonLength) throw new AccountInputError("Supply a valid change reason of up to 500 characters.");
  return value.trim() || null;
}

/** Used inside the same transaction as an authorized configuration mutation. */
export function appendApprovalHistory(db: Firestore, tx: Transaction, actor: AuthenticatedUser,
  relationship: ApprovalRelationship, before: ApprovalSnapshot | null, after: ApprovalSnapshot, reason?: string) {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const refs = parseRelationship(relationship);
  const ref = approvalScope(db, actor.uid, clientOf(refs)).history.doc();
  tx.create(ref, {
    ...refs, ...readChange(refs, before, after), approval_id: approvalRecordId(refs),
    dietitian_id: actor.uid, actor_id: actor.uid, reason: parseReason(reason), occurred_at: FieldValue.serverTimestamp(),
  });
  return ref.id;
}

function readHistory(id: string, data: Record<string, unknown>, uid: string, clientId?: string) {
  const relationship = scopedRelationship(data, uid, clientId);
  const change = readChange(relationship, data.before, data.after);
  const { approval_id, actor_id, occurred_at, reason } = data;
  if (approval_id !== approvalRecordId(relationship) || actor_id !== uid ||
      data.action !== change.action || !(occurred_at instanceof Timestamp)) throw invalidRecord();
  return { id, ...relationship, ...change, approval_id, actor_id, dietitian_id: uid,
    reason: parseReason(reason), occurred_at: occurred_at.toDate().toISOString() };
}

function optional<T>(value: unknown, valid: (value: unknown) => value is T, name: string): T | undefined {
  if (value === undefined) return undefined;
  if (!valid(value)) throw new AccountInputError(`Invalid ${name}.`);
  return value;
}

function assertQueryFields(query: Record<string, unknown>, fields: readonly string[]) {
  if (Object.keys(query).some(key => !fields.includes(key))) throw new AccountInputError("Unknown approval filter.");
}

async function authorizeScope(accounts: FirestoreAccountService, actor: AuthenticatedUser, tx: Transaction, clientId?: string) {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  if (clientId !== undefined) await accounts.assertAssigned(actor, clientId, tx);
  else await requireDietitian(accounts.firestore, actor, tx);
  return approvalScope(accounts.firestore, actor.uid, clientId);
}

async function availableFoods(db: Firestore, tx: Transaction, uid: string, ids: string[]) {
  const foods = new Map<string, string>();
  for (const id of ids) {
    const food = catalogueFoodById(id);
    if (food) foods.set(id, food.name);
  }
  const refs = [...new Set(ids.filter(isCustomFoodId))].map(id => customFoodCollection(db, uid).doc(id));
  if (refs.length) {
    for (const doc of await tx.getAll(...refs)) {
      const { id, is_custom, status, name, standard_portion_size, standard_portion_unit,
        calories_kcal, protein_g, carbohydrates_g, fat_g } = doc.data() ?? {};
      if (id === doc.id && is_custom === true && (status === undefined || status === "active") &&
          foodLabel(name) && ["g", "ml", "piece", "serving"].includes(standard_portion_unit) &&
          typeof standard_portion_size === "number" && standard_portion_size > 0 && Number.isFinite(standard_portion_size) &&
          [calories_kcal, protein_g, carbohydrates_g, fat_g].every(value =>
            typeof value === "number" && Number.isFinite(value) && value >= 0)) foods.set(id, name);
    }
  }
  return foods;
}

const foodLabel = (name: unknown): name is string =>
  typeof name === "string" && !!name.trim() && name.length <= 120;

function readOwnedList(data: Record<string, unknown> | undefined, uid: string) {
  if (!data || data.owner_id !== uid) return undefined;
  const { status, items, name, revision } = data;
  if ((status !== "active" && status !== "archived") || typeof name !== "string" || !name.trim() ||
      name.length > exchangeListLimits.nameMaxLength || !positiveInteger(revision) || !Array.isArray(items) ||
      items.length < exchangeListLimits.minItems || items.length > exchangeListLimits.maxItems) return undefined;
  const labels = new Map<string, string>();
  for (const item of items) {
    if (!isRecord(item) || !isCatalogueFoodId(item.food_id) || !foodLabel(item.name) ||
        labels.has(item.food_id)) return undefined;
    labels.set(item.food_id, item.name);
  }
  return { active: status === "active", labels, name, revision };
}

async function ownedLists(db: Firestore, tx: Transaction, uid: string, ids: string[]) {
  const lists = new Map<string, NonNullable<ReturnType<typeof readOwnedList>>>();
  if (ids.length) {
    const refs = ids.map(id => exchangeListCollection(db, uid).doc(id));
    for (const doc of await tx.getAll(...refs)) {
      const list = readOwnedList(doc.data(), uid);
      if (list) lists.set(doc.id, list);
    }
  }
  return lists;
}

export async function listApprovalConfiguration(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  filters: Record<string, unknown>) {
  assertQueryFields(filters, ["client_id", "food_id", "kind", "after", "status"]);
  const clientId = optional(filters.client_id, validId, "client identifier");
  const foodId = optional(filters.food_id, isCatalogueFoodId, "food identifier");
  const kind = optional(filters.kind, (value): value is Kind => kinds.includes(value as Kind), "approval kind");
  const after = optional(filters.after, (value): value is string =>
    typeof value === "string" && recordId.test(value), "approval cursor");
  const status = optional(filters.status, (value): value is "active" | "all" =>
    value === "active" || value === "all", "approval status filter");
  const db = accounts.firestore;
  return db.runTransaction(async tx => {
    const scope = await authorizeScope(accounts, actor, tx, clientId);
    let query = scope.records.orderBy(FieldPath.documentId());
    if (kind !== undefined) query = query.where("kind", "==", kind);
    if (after !== undefined) query = query.startAfter(after);
    const page = await tx.get(query.limit(pageSize + 1));
    const records = page.docs.slice(0, pageSize).map(doc => readApproval(doc.id, doc.data(), actor.uid, clientId))
      .filter(row => status === "all" || row.status === "active");
    const next_cursor = page.size > pageSize ? page.docs[pageSize - 1]!.id : null;
    const ids = new Set(foodId === undefined ? [] : [foodId]);
    const listIds = new Set<string>();
    for (const record of records) {
      for (const id of [sourceOf(record), alternativeOf(record)]) if (id !== undefined) ids.add(id);
      const list = listOf(record);
      if (list !== undefined) listIds.add(list);
    }
    const lists = await ownedLists(db, tx, actor.uid, [...listIds]);
    if (status === "all") {
      for (const list of lists.values()) {
        for (const id of list.labels.keys()) ids.add(id);
      }
    }
    const foods = await availableFoods(db, tx, actor.uid, [...ids]);
    if (status !== "all" && foodId !== undefined && !foods.has(foodId)) {
      throw new AccountInputError("Choose a food from your catalogue.");
    }
    const matching = records.filter(record => {
      const source = sourceOf(record);
      const alternative = alternativeOf(record);
      const listId = listOf(record);
      const list = listId === undefined ? undefined : lists.get(listId);
      if (status !== "all" && ((source !== undefined && !foods.has(source)) ||
          (alternative !== undefined && !foods.has(alternative)) ||
          (record.kind === "exchange_list_approval" && !list?.active))) return false;
      if (foodId === undefined) return true;
      if (source !== undefined) return source === foodId;
      return listId === undefined || list?.labels.has(foodId) === true;
    });
    if (status !== "all") return { approvals: matching, next_cursor };

    return { approvals: matching.map(record => {
      const listId = listOf(record);
      const list = listId === undefined ? undefined : lists.get(listId);
      const foodIds = [sourceOf(record), alternativeOf(record)].filter(id => id !== undefined);
      // Archived lists retain their exclusion context while their current members remain available.
      const listAvailable = list !== undefined &&
        (record.kind !== "exchange_list_approval" || list.active) &&
        [...list.labels.keys()].filter(id => foods.has(id)).length >= exchangeListLimits.minItems &&
        foodIds.every(id => list.labels.has(id));
      return {
        ...record,
        references_available: foodIds.every(id => foods.has(id)) && (listId === undefined || listAvailable),
        ...(listId === undefined ? {} : {
          exchange_list_status: list === undefined ? "unavailable" : list.active ? "active" : "archived",
        }),
      };
    }), next_cursor };
  }, { readOnly: true });
}

export async function listApprovalHistory(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  filters: Record<string, unknown>) {
  assertQueryFields(filters, ["client_id", "food_id", "exchange_list_id", "action", "from", "through", "after"]);
  const clientId = optional(filters.client_id, validId, "client identifier");
  const foodId = optional(filters.food_id, isCatalogueFoodId, "food identifier");
  const listId = optional(filters.exchange_list_id, validId, "exchange list identifier");
  const action = optional(filters.action, (value): value is Action => actions.includes(value as Action), "approval action");
  const after = optional(filters.after, (value): value is string =>
    typeof value === "string" && historyId.test(value), "approval history cursor");
  const { from, until } = auditDateRange(filters.from, filters.through);
  return accounts.firestore.runTransaction(async tx => {
    const { history } = await authorizeScope(accounts, actor, tx, clientId);
    let query = history.orderBy("occurred_at", "desc").orderBy(FieldPath.documentId(), "desc");
    if (from !== undefined) query = query.where("occurred_at", ">=", from);
    if (until !== undefined) query = query.where("occurred_at", "<", until);
    if (after !== undefined) {
      const cursor = await tx.get(history.doc(after));
      if (!(cursor.get("occurred_at") instanceof Timestamp)) throw new AccountInputError("Invalid approval history cursor.");
      query = query.startAfter(cursor);
    }
    const page = await tx.get(query.limit(pageSize + 1));
    const entries = page.docs.slice(0, pageSize).map(doc => readHistory(doc.id, doc.data(), actor.uid, clientId))
      .filter(entry => (action === undefined || entry.action === action) &&
        (listId === undefined || listOf(entry) === listId) &&
        (foodId === undefined || Object.hasOwn(entry.after.food_labels, foodId) ||
          (entry.before !== null && Object.hasOwn(entry.before.food_labels, foodId))));
    return { entries, next_cursor: page.size > pageSize ? page.docs[pageSize - 1]!.id : null };
  }, { readOnly: true });
}

async function snapshotForActivation(db: Firestore, tx: Transaction, uid: string,
  relationship: ApprovalRelationship, revision: number, allowArchivedList = false): Promise<ApprovalSnapshot> {
  const listId = listOf(relationship);
  const list = listId === undefined ? undefined : (await ownedLists(db, tx, uid, [listId])).get(listId);
  if (listId !== undefined && (!list || !list.active && relationship.kind === "exchange_list_approval" && !allowArchivedList)) {
    throw new AccountInputError("Choose an available exchange list from your library.");
  }

  const pairIds = [sourceOf(relationship), alternativeOf(relationship)].filter(id => id !== undefined);
  const ids = [...new Set([...pairIds, ...(list?.labels.keys() ?? [])])];
  const foods = await availableFoods(db, tx, uid, ids);
  if (pairIds.some(id => !foods.has(id) || list !== undefined && !list.labels.has(id))) {
    throw new AccountInputError("Choose available foods from your catalogue and the specified exchange list.");
  }
  if (relationship.kind === "exchange_list_approval" && foods.size < exchangeListLimits.minItems) {
    throw new AccountInputError("Choose an exchange list with at least two available foods.");
  }

  const labels = new Map(list?.labels);
  for (const [id, name] of foods) labels.set(id, name);
  return {
    status: "active", revision, food_labels: Object.fromEntries(labels),
    ...(list ? { exchange_list_name: list.name, exchange_list_revision: list.revision } : {}),
  };
}

type ApprovalRow = ReturnType<typeof readApproval>;

async function previousApprovalSnapshot(db: Firestore, tx: Transaction, scope: ReturnType<typeof approvalScope>,
  current: ApprovalRow, historyIdValue: unknown): Promise<ApprovalSnapshot> {
  const clientId = clientOf(current);
  if (historyIdValue === undefined) {
    // Foundation-era records have no pointer to their last event.
    const matches = await tx.get(scope.history.where("approval_id", "==", current.id)
      .where("after.revision", "==", current.revision).limit(2));
    if (matches.size > 1) throw invalidRecord();
    const event = matches.docs[0];
    if (!event) {
      const snapshot = await snapshotForActivation(db, tx, current.dietitian_id, current, current.revision, true);
      return { ...snapshot, status: current.status };
    }
    historyIdValue = event.id;
  }
  if (typeof historyIdValue !== "string" || !historyId.test(historyIdValue)) throw invalidRecord();
  const event = await tx.get(scope.history.doc(historyIdValue));
  const data = event.data();
  if (!data) throw invalidRecord();
  const entry = readHistory(event.id, data, current.dietitian_id, clientId);
  if (entry.approval_id !== current.id || entry.after.status !== current.status ||
      entry.after.revision !== current.revision) throw invalidRecord();
  return entry.after;
}

export async function setApprovalStatus(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  input: Record<string, unknown>): Promise<ApprovalRow> {
  const fields = ["kind", "original_food_id", "alternative_food_id", "exchange_list_id", "client_id", "status", "revision", "reason"];
  if (Object.keys(input).some(key => !fields.includes(key))) {
    throw new AccountInputError("The approval change includes an unsupported field.");
  }
  const relationship = parseRelationship(input, () => new AccountInputError("Choose a valid approval relationship."));
  const { status, revision } = input;
  if (status !== "active" && status !== "revoked") throw new AccountInputError("Choose an approval status.");
  if (revision !== 0 && !positiveInteger(revision)) throw new AccountInputError("Supply a valid approval revision.");
  const reason = parseReason(input.reason);
  const id = approvalRecordId(relationship);
  const clientId = clientOf(relationship);
  const db = accounts.firestore;
  const outcome = await db.runTransaction(async tx => {
    const scope = await authorizeScope(accounts, actor, tx, clientId);
    const ref = scope.records.doc(id);
    const saved = await tx.get(ref);
    const data = saved.data();
    const current = data ? readApproval(id, data, actor.uid, clientId) : null;
    if (current === null && status === "revoked") {
      throw new FoodAlternativeApprovalError(404, "not-found", "Approval relationship not found.");
    }
    const currentRevision = current?.revision ?? 0;
    if (current?.status === status && (revision === currentRevision || revision === currentRevision - 1)) {
      return { current };
    }
    if (revision !== currentRevision) {
      throw new FoodAlternativeApprovalError(409, "approval-changed", "This approval changed. Refresh before continuing.");
    }

    const before = current ? await previousApprovalSnapshot(db, tx, scope, current, data?.history_id) : null;
    const nextRevision = currentRevision + 1;
    const after: ApprovalSnapshot = status === "revoked" && before
      ? { ...before, status, revision: nextRevision }
      : await snapshotForActivation(db, tx, actor.uid, relationship, nextRevision);
    const now = FieldValue.serverTimestamp();
    const eventId = appendApprovalHistory(db, tx, actor, relationship, before, after, reason ?? undefined);
    const update = { status, revision: nextRevision, updated_at: now, updated_by: actor.uid, history_id: eventId };
    if (current) tx.update(ref, update);
    else tx.create(ref, { ...relationship, ...update, dietitian_id: actor.uid, created_at: now, created_by: actor.uid });
    return { current, nextRevision, eventRef: scope.history.doc(eventId) };
  });

  if (!outcome.eventRef) return outcome.current!;
  // The immutable event keeps the response tied to this write if another update commits first.
  const at = (await outcome.eventRef.get()).get("occurred_at");
  if (!(at instanceof Timestamp)) throw invalidRecord();
  const updatedAt = at.toDate().toISOString();
  return { id, ...relationship, status, revision: outcome.nextRevision, dietitian_id: actor.uid,
    created_at: outcome.current?.created_at ?? updatedAt, created_by: actor.uid, updated_at: updatedAt, updated_by: actor.uid };
}

export type FoodAlternativeApprovalDecision =
  | { approved: true; individualApprovalId: string | null; exchangeListIds: readonly string[] }
  | { approved: false; reason: "assignment_unavailable" | "food_unavailable" | "client_exclusion" |
      "food_pair_exclusion" | "no_approval" };

/** Pass trusted client/plan context and a transaction before any swap writes. */
export async function resolveFoodAlternativeApprovals(db: Firestore, tx: Transaction,
  clientId: string, originalFoodId: string, alternativeFoodIds: readonly string[],
): Promise<ReadonlyMap<string, FoodAlternativeApprovalDecision>> {
  const decisions = new Map<string, FoodAlternativeApprovalDecision>();
  const ids = [...new Set(alternativeFoodIds)];
  if (!ids.length) return decisions;
  const assignment = validId(clientId) ? await getCurrentAssignment(db, clientId, tx) : null;
  const uid = assignment?.team.dietitianId;
  if (!uid) {
    for (const id of ids) decisions.set(id, { approved: false, reason: "assignment_unavailable" });
    return decisions;
  }

  const foods = await availableFoods(db, tx, uid, [originalFoodId, ...ids].filter(isCatalogueFoodId));
  const candidates = new Set<string>();
  for (const id of ids) {
    if (id !== originalFoodId && foods.has(id) && foods.has(originalFoodId)) candidates.add(id);
    else decisions.set(id, { approved: false, reason: "food_unavailable" });
  }
  if (!candidates.size) return decisions;

  // US21 caps the owner's active and archived lists. Filter this bounded library by current membership.
  const listDocs = await tx.get(exchangeListCollection(db, uid).where("status", "in", ["active", "archived"])
    .select("owner_id", "status", "name", "revision", "items"));
  const lists = new Map<string, NonNullable<ReturnType<typeof readOwnedList>>>();
  for (const doc of listDocs.docs) {
    const list = readOwnedList(doc.data(), uid);
    if (list?.labels.has(originalFoodId) && [...candidates].some(id => list.labels.has(id))) lists.set(doc.id, list);
  }

  const general = approvalScope(db, uid).records;
  const client = approvalScope(db, uid, clientId).records;
  const relationships: ApprovalRelationship[] = [];
  for (const id of candidates) {
    relationships.push({ kind: "food_approval", original_food_id: originalFoodId, alternative_food_id: id },
      { kind: "food_pair_exclusion", original_food_id: originalFoodId, alternative_food_id: id });
  }
  for (const [id, list] of lists) {
    if (list.active) relationships.push({ kind: "exchange_list_approval", exchange_list_id: id });
  }
  const direct = relationships.map(relationship => general.doc(approvalRecordId(relationship)));

  // Firestore supports up to 30 values in an "in" query. Scope each query to candidate alternatives.
  const matchingExclusions: Promise<QueryDocumentSnapshot[]>[] = [];
  const candidateIds = [...candidates];
  for (let index = 0; index < candidateIds.length; index += 30) {
    matchingExclusions.push(tx.get(client.where("alternative_food_id", "in", candidateIds.slice(index, index + 30)))
      .then(page => page.docs));
  }
  const [generalDocs, exclusionPages] = await Promise.all([tx.getAll(...direct), Promise.all(matchingExclusions)]);
  const individual = new Map<string, string>();
  const blockedPairs = new Set<string>();
  const approvedLists = new Set<string>();
  for (const doc of generalDocs) {
    const data = doc.data();
    if (!data) continue;
    const row = readApproval(doc.id, data, uid);
    if (row.status !== "active") continue;
    if (row.kind === "food_approval") individual.set(row.alternative_food_id, row.id);
    if (row.kind === "food_pair_exclusion") blockedPairs.add(row.alternative_food_id);
    if (row.kind === "exchange_list_approval") approvedLists.add(row.exchange_list_id);
  }
  const blockedForClient = new Set<string>();
  for (const doc of exclusionPages.flat()) {
    const row = readApproval(doc.id, doc.data(), uid, clientId);
    if (row.kind !== "client_exclusion" || row.status !== "active") continue;
    const sourceMatches = row.original_food_id === undefined || row.original_food_id === originalFoodId;
    const listMatches = row.exchange_list_id === undefined || lists.get(row.exchange_list_id)?.labels.has(row.alternative_food_id);
    // List scope is determined by membership even if a different source grants the positive approval.
    if (sourceMatches && listMatches) blockedForClient.add(row.alternative_food_id);
  }
  for (const id of candidates) {
    if (blockedForClient.has(id)) decisions.set(id, { approved: false, reason: "client_exclusion" });
    else if (blockedPairs.has(id)) decisions.set(id, { approved: false, reason: "food_pair_exclusion" });
    else {
      const individualApprovalId = individual.get(id) ?? null;
      const exchangeListIds = [...approvedLists].filter(listId => lists.get(listId)?.labels.has(id)).sort();
      decisions.set(id, individualApprovalId || exchangeListIds.length
        ? { approved: true, individualApprovalId, exchangeListIds }
        : { approved: false, reason: "no_approval" });
    }
  }
  return decisions;
}
