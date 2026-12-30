import { createHash } from "node:crypto";
import { FieldPath, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, FirestoreAccountService, identifier } from "./account_service";
import { auditDateRange } from "./audit_reader";
import { PermissionDeniedError } from "./authorization_policy";
import { customFoodCollection } from "./custom_foods";
import { AuthenticatedUser } from "./domain";
import { exchangeListCollection, exchangeListLimits } from "./exchange_lists";
import { catalogueContainsFood, isCatalogueFoodId, isCustomFoodId } from "./food_catalogue";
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

function parseRelationship(data: Record<string, unknown>): ApprovalRelationship {
  const { kind, original_food_id, alternative_food_id, exchange_list_id, client_id } = data;
  if (original_food_id !== undefined && !isCatalogueFoodId(original_food_id) ||
      alternative_food_id !== undefined && !isCatalogueFoodId(alternative_food_id) ||
      exchange_list_id !== undefined && !validId(exchange_list_id) ||
      client_id !== undefined && !validId(client_id) ||
      original_food_id !== undefined && original_food_id === alternative_food_id) throw invalidRecord();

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
  throw invalidRecord();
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
  const foods = new Set(ids.filter(catalogueContainsFood));
  const refs = ids.filter(isCustomFoodId).map(id => customFoodCollection(db, uid).doc(id));
  if (refs.length) {
    for (const doc of await tx.getAll(...refs)) {
      if (doc.get("id") === doc.id && doc.get("is_custom") === true && doc.get("status") !== "archived") foods.add(doc.id);
    }
  }
  return foods;
}

async function ownedLists(db: Firestore, tx: Transaction, uid: string, ids: string[]) {
  const lists = new Map<string, { active: boolean; foodIds: Set<string> }>();
  if (ids.length) {
    const refs = ids.map(id => exchangeListCollection(db, uid).doc(id));
    for (const doc of await tx.getAll(...refs)) {
      const items: unknown = doc.get("items");
      const status = doc.get("status");
      if (doc.get("owner_id") === uid && (status === "active" || status === "archived") && Array.isArray(items)) {
        const foodIds = new Set(items.flatMap((item: unknown) =>
          isRecord(item) && isCatalogueFoodId(item.food_id) ? [item.food_id] : []));
        if (foodIds.size >= exchangeListLimits.minItems) lists.set(doc.id, { active: status === "active", foodIds });
      }
    }
  }
  return lists;
}

export async function listApprovalConfiguration(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  filters: Record<string, unknown>) {
  assertQueryFields(filters, ["client_id", "food_id", "kind", "after"]);
  const clientId = optional(filters.client_id, validId, "client identifier");
  const foodId = optional(filters.food_id, isCatalogueFoodId, "food identifier");
  const kind = optional(filters.kind, (value): value is Kind => kinds.includes(value as Kind), "approval kind");
  const after = optional(filters.after, (value): value is string =>
    typeof value === "string" && recordId.test(value), "approval cursor");
  const db = accounts.firestore;
  return db.runTransaction(async tx => {
    const scope = await authorizeScope(accounts, actor, tx, clientId);
    let query = scope.records.orderBy(FieldPath.documentId());
    if (kind !== undefined) query = query.where("kind", "==", kind);
    if (after !== undefined) query = query.startAfter(after);
    const page = await tx.get(query.limit(pageSize + 1));
    const records = page.docs.slice(0, pageSize).map(doc => readApproval(doc.id, doc.data(), actor.uid, clientId))
      .filter(row => row.status === "active");
    const ids = new Set(foodId === undefined ? [] : [foodId]);
    const listIds = new Set<string>();
    for (const record of records) {
      for (const id of [sourceOf(record), alternativeOf(record)]) if (id !== undefined) ids.add(id);
      const list = listOf(record);
      if (list !== undefined) listIds.add(list);
    }
    const [foods, lists] = await Promise.all([
      availableFoods(db, tx, actor.uid, [...ids]), ownedLists(db, tx, actor.uid, [...listIds]),
    ]);
    if (foodId !== undefined && !foods.has(foodId)) throw new AccountInputError("Choose a food from your catalogue.");
    const approvals = records.filter(record => {
      const source = sourceOf(record);
      const alternative = alternativeOf(record);
      const listId = listOf(record);
      const list = listId === undefined ? undefined : lists.get(listId);
      if ((source !== undefined && !foods.has(source)) || (alternative !== undefined && !foods.has(alternative))) return false;
      if (record.kind === "exchange_list_approval" && !list?.active) return false;
      if (foodId === undefined) return true;
      if (source !== undefined) return source === foodId;
      return listId === undefined || list?.foodIds.has(foodId) === true;
    });
    return { approvals, next_cursor: page.size > pageSize ? page.docs[pageSize - 1]!.id : null };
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
