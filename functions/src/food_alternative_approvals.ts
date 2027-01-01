import { createHash } from "node:crypto";
import { FieldPath, FieldValue, Firestore, QueryDocumentSnapshot, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, FirestoreAccountService, assignmentIncludesActor, getCurrentAssignment,
  getOwnedClientAssignments, identifier } from "./account_service";
import { auditDateRange } from "./audit_reader";
import { PermissionDeniedError } from "./authorization_policy";
import { customFoodCollection } from "./custom_foods";
import { AuthenticatedUser } from "./domain";
import { exchangeListCollection, exchangeListLimits } from "./exchange_lists";
import { catalogueFoodById, isCatalogueFoodId, isCustomFoodId } from "./food_catalogue";
import { isRecord, requireDietitian } from "./meal_library";

const kinds = ["food_approval", "exchange_list_approval", "food_pair_exclusion", "client_exclusion"] as const;
type Kind = typeof kinds[number];
const actions = [
  ...kinds.flatMap(kind => [`${kind}_added`, `${kind}_removed`] as const),
  "food_approval_updated", "exchange_list_approval_updated",
] as const;
type Action = typeof actions[number];

type FoodPair = { original_food_id: string; alternative_food_id: string };
export type ApprovalRelationship =
  | ({ kind: "food_approval" | "food_pair_exclusion" } & FoodPair)
  | { kind: "exchange_list_approval"; exchange_list_id: string }
  | { kind: "client_exclusion"; client_id: string; alternative_food_id: string;
      original_food_id?: string; exchange_list_id?: string };

type State = { status: "active" | "revoked"; revision: number };
type ApprovalSnapshot = State & Partial<Audience> & {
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

const audienceModes = ["all_clients", "all_except_selected", "selected_only"] as const;
type AudienceSelection = { audience_mode: typeof audienceModes[number]; audience_client_ids: string[] };
type Audience = AudienceSelection & { audience_assignment_keys?: Record<string, string> };
const allClients: Audience = { audience_mode: "all_clients", audience_client_ids: [] };
const maxAudienceClients = 100;
const supportsAudience = (kind: Kind) => kind === "food_approval" || kind === "exchange_list_approval";
class InvalidApprovalAudience extends Error {}
const invalidAudience = () => new InvalidApprovalAudience("Invalid stored food alternative audience.");

function readAudienceSelection(data: Record<string, unknown>, kind: Kind, invalid: () => Error): AudienceSelection | undefined {
  if (!Object.hasOwn(data, "audience_mode") && !Object.hasOwn(data, "audience_client_ids")) return undefined;
  const mode = audienceModes.find(value => value === data.audience_mode);
  const ids = data.audience_client_ids;
  if (!supportsAudience(kind) || !mode || !Array.isArray(ids) || ids.length > maxAudienceClients ||
      !ids.every(validId) || (mode === "all_clients" ? ids.length !== 0 : ids.length === 0)) throw invalid();
  return { audience_mode: mode, audience_client_ids: [...new Set<string>(ids)].sort() };
}

function assignmentKey(data: Record<string, unknown> | undefined): string | undefined {
  const { version, assigned_at: assignedAt, client_role_revision: roleRevision = 0 } = data ?? {};
  const at = typeof assignedAt === "string" ? Date.parse(assignedAt) : NaN;
  if (!positiveInteger(version) || (roleRevision !== 0 && !positiveInteger(roleRevision)) ||
      !Number.isFinite(at) || new Date(at).toISOString() !== assignedAt) return undefined;
  return `${version}:${roleRevision}:${assignedAt}`;
}

function readAudience(data: Record<string, unknown>, kind: Kind): Audience | undefined {
  const selection = readAudienceSelection(data, kind, invalidAudience);
  if (selection?.audience_mode !== "selected_only") {
    if (Object.hasOwn(data, "audience_assignment_keys")) throw invalidAudience();
    return selection;
  }
  const keys = data.audience_assignment_keys;
  if (!isRecord(keys) || Object.keys(keys).length !== selection.audience_client_ids.length) throw invalidAudience();
  const entries = selection.audience_client_ids.map(id => {
    const key = Object.hasOwn(keys, id) ? keys[id] : undefined;
    if (typeof key !== "string" || key.length > 66) throw invalidAudience();
    const [version, role] = key.split(":", 2);
    if (assignmentKey({ version: Number(version), client_role_revision: Number(role),
      assigned_at: key.slice(`${version}:${role}:`.length) }) !== key) throw invalidAudience();
    return [id, key] as const;
  });
  return { ...selection, audience_assignment_keys: Object.fromEntries(entries) };
}

function sameSelection(left: AudienceSelection | undefined, right: AudienceSelection | undefined) {
  const a = left ?? allClients, b = right ?? allClients;
  return a.audience_mode === b.audience_mode && a.audience_client_ids.length === b.audience_client_ids.length &&
    a.audience_client_ids.every((id, index) => id === b.audience_client_ids[index]);
}

function sameAudience(left: Audience | undefined, right: Audience | undefined) {
  return sameSelection(left, right) && Object.entries(left?.audience_assignment_keys ?? {})
    .every(([id, key]) => right?.audience_assignment_keys?.[id] === key);
}

function bindAudience(requested: AudienceSelection, previous: Audience | undefined,
  assignments: ReadonlyMap<string, Record<string, unknown>>, reselected: ReadonlySet<string>): Audience {
  const retained = previous?.audience_mode === requested.audience_mode ? new Set(previous.audience_client_ids) : new Set<string>();
  const keys: [string, string][] = [];
  for (const id of requested.audience_client_ids) {
    const assignment = assignments.get(id);
    if (requested.audience_mode === "selected_only") {
      const previousKey = retained.has(id) ? previous?.audience_assignment_keys?.[id] : undefined;
      const currentKey = assignmentKey(assignment);
      const assignmentChanged = previousKey && currentKey && previousKey !== currentKey;
      if ((assignmentChanged && !reselected.has(id)) || (reselected.has(id) && !currentKey)) {
        throw new FoodAlternativeApprovalError(409, "approval-changed", "Client assignments changed. Refresh and reselect before continuing.");
      }
      if (!assignment && !previousKey) throw new PermissionDeniedError("Select only currently assigned clients.");
      const key = currentKey ?? previousKey;
      if (!key) throw new AccountInputError("A selected client needs a current versioned assignment.");
      keys.push([id, key]);
    } else if (!assignment && !retained.has(id)) {
      throw new PermissionDeniedError("Select only currently assigned clients.");
    }
  }
  return { ...requested, ...(requested.audience_mode === "selected_only" ? {
    audience_assignment_keys: Object.fromEntries(keys),
  } : {}) };
}

function audienceAllows(audience: Audience | undefined, clientId: string, key: string | undefined) {
  if (!audience || audience.audience_mode === "all_clients") return true;
  if (audience.audience_mode === "all_except_selected") return !audience.audience_client_ids.includes(clientId);
  return key !== undefined && Object.hasOwn(audience.audience_assignment_keys ?? {}, clientId) &&
    audience.audience_assignment_keys?.[clientId] === key;
}

function publicAudience(audience: Audience | undefined, assignments: ReadonlyMap<string, Record<string, unknown>>) {
  if (!audience) return {};
  const selected = audience.audience_client_ids.filter(id => assignments.has(id) &&
    (audience.audience_mode !== "selected_only" || audienceAllows(audience, id, assignmentKey(assignments.get(id)))));
  return {
    audience_mode: audience.audience_mode, audience_client_ids: selected,
    audience_selection_count: audience.audience_client_ids.length,
    audience_obsolete_count: audience.audience_client_ids.length - selected.length,
  };
}

export class FoodAlternativeApprovalError extends Error {
  constructor(readonly statusCode: 400 | 404 | 409, readonly code: string, message: string) {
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
  const audience = readAudience(value, relationship.kind);
  if ((source !== undefined && !Object.hasOwn(food_labels, source)) ||
      (alternative !== undefined && !Object.hasOwn(food_labels, alternative))) throw invalidRecord();

  if (hasList) {
    if (typeof exchange_list_name !== "string" || !exchange_list_name.trim() ||
        exchange_list_name.length > exchangeListLimits.nameMaxLength || !positiveInteger(exchange_list_revision) ||
        labels.length < exchangeListLimits.minItems ||
        labels.length > exchangeListLimits.maxItems + Number(!!source) + Number(!!alternative)) throw invalidRecord();
    return { ...readState(value), ...audience, food_labels: Object.fromEntries(labels),
      exchange_list_name, exchange_list_revision };
  }
  if (exchange_list_name !== undefined || exchange_list_revision !== undefined ||
      labels.length !== (source === undefined ? 1 : 2)) throw invalidRecord();
  return { ...readState(value), ...audience, food_labels: Object.fromEntries(labels) };
}

function readChange(relationship: ApprovalRelationship, beforeValue: unknown, afterValue: unknown) {
  const before = beforeValue === null ? null : readSnapshot(beforeValue, relationship);
  const after = readSnapshot(afterValue, relationship);
  const sameStatus = before?.status === after.status;
  const audienceChanged = !sameAudience(
    before ? readAudience(before, relationship.kind) : undefined, readAudience(after, relationship.kind),
  );
  if (after.revision !== (before?.revision ?? 0) + 1 ||
      (after.status === "revoked" && (!before || sameStatus || audienceChanged)) ||
      (sameStatus && !audienceChanged)) throw invalidRecord();
  let action: Action;
  if (sameStatus) {
    if (!supportsAudience(relationship.kind)) throw invalidRecord();
    action = relationship.kind === "food_approval" ? "food_approval_updated" : "exchange_list_approval_updated";
  } else {
    action = `${relationship.kind}_${after.status === "active" ? "added" : "removed"}`;
  }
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

function publicSnapshot({ audience_mode, audience_client_ids, audience_assignment_keys, ...snapshot }: ApprovalSnapshot,
  assignments: ReadonlyMap<string, Record<string, unknown>>) {
  const audience = audience_mode === undefined || audience_client_ids === undefined
    ? undefined : { audience_mode, audience_client_ids, audience_assignment_keys };
  return { ...snapshot, ...publicAudience(audience, assignments) };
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
    const records = page.docs.slice(0, pageSize).map(doc => {
      const data = doc.data();
      const row = readApproval(doc.id, data, actor.uid, clientId);
      return { ...row, audience: readAudience(data, row.kind) };
    })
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
    const selectedIds = matching.flatMap(record => record.audience?.audience_client_ids ?? []);
    const assignments = await getOwnedClientAssignments(db, actor, tx, selectedIds);

    return { approvals: matching.map(({ audience, ...record }) => {
      const projected = { ...record, ...publicAudience(audience, assignments) };
      if (status !== "all") return projected;
      const listId = listOf(record);
      const list = listId === undefined ? undefined : lists.get(listId);
      const foodIds = [sourceOf(record), alternativeOf(record)].filter(id => id !== undefined);
      // Archived lists retain their exclusion context while their current members remain available.
      const listAvailable = list !== undefined &&
        (record.kind !== "exchange_list_approval" || list.active) &&
        [...list.labels.keys()].filter(id => foods.has(id)).length >= exchangeListLimits.minItems &&
        foodIds.every(id => list.labels.has(id));
      return {
        ...projected,
        references_available: foodIds.every(id => foods.has(id)) && (listId === undefined || listAvailable),
        ...(listId === undefined ? {} : {
          exchange_list_status: list === undefined ? "unavailable" : list.active ? "active" : "archived",
        }),
      };
    }), next_cursor };
  }, { readOnly: true });
}

const historyFilters = ["client_id", "food_id", "exchange_list_id", "action", "from", "through", "after"];

function parseHistoryFilters(filters: Record<string, unknown>) {
  const foodId = optional(filters.food_id, isCatalogueFoodId, "food identifier");
  const listId = optional(filters.exchange_list_id, validId, "exchange list identifier");
  const action = optional(filters.action, (value): value is Action => actions.includes(value as Action), "approval action");
  return { foodId, listId, action, ...auditDateRange(filters.from, filters.through) };
}

function historyQuery(history: ReturnType<typeof approvalScope>["history"], from?: Timestamp, until?: Timestamp) {
  let query = history.orderBy("occurred_at", "desc").orderBy(FieldPath.documentId(), "desc");
  if (from !== undefined) query = query.where("occurred_at", ">=", from);
  if (until !== undefined) query = query.where("occurred_at", "<", until);
  return query;
}

type HistoryEntry = ReturnType<typeof readHistory>;

function matchesHistory(entry: HistoryEntry, { foodId, listId, action }: ReturnType<typeof parseHistoryFilters>) {
  return (action === undefined || entry.action === action) &&
    (listId === undefined || listOf(entry) === listId) &&
    (foodId === undefined || Object.hasOwn(entry.after.food_labels, foodId) ||
      (entry.before !== null && Object.hasOwn(entry.before.food_labels, foodId)));
}

export async function listApprovalHistory(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  filters: Record<string, unknown>) {
  assertQueryFields(filters, historyFilters);
  const clientId = optional(filters.client_id, validId, "client identifier");
  const parsed = parseHistoryFilters(filters);
  const after = optional(filters.after, (value): value is string =>
    typeof value === "string" && historyId.test(value), "approval history cursor");
  const db = accounts.firestore;
  return db.runTransaction(async tx => {
    const { history } = await authorizeScope(accounts, actor, tx, clientId);
    let query = historyQuery(history, parsed.from, parsed.until);
    if (after !== undefined) {
      const cursor = await tx.get(history.doc(after));
      if (!(cursor.get("occurred_at") instanceof Timestamp)) throw new AccountInputError("Invalid approval history cursor.");
      query = query.startAfter(cursor);
    }
    const page = await tx.get(query.limit(pageSize + 1));
    const entries = page.docs.slice(0, pageSize).map(doc => readHistory(doc.id, doc.data(), actor.uid, clientId))
      .filter(entry => matchesHistory(entry, parsed));
    const selectedIds = entries.flatMap(({ before, after }) => [
      ...(before?.audience_client_ids ?? []), ...(after.audience_client_ids ?? []),
    ]);
    const assignments = await getOwnedClientAssignments(db, actor, tx, selectedIds);
    return {
      entries: entries.map(entry => ({
        ...entry, before: entry.before && publicSnapshot(entry.before, assignments),
        after: publicSnapshot(entry.after, assignments),
      })),
      next_cursor: page.size > pageSize ? page.docs[pageSize - 1]!.id : null,
    };
  }, { readOnly: true });
}

const clientHistoryEventTypes = [
  "created", "revoked", "reactivated", "audience_changed", "client_reselected", "exclusion_added", "exclusion_removed",
] as const;
type ClientHistoryEventType = typeof clientHistoryEventTypes[number];

function clientConfiguration(snapshot: ApprovalSnapshot, clientId: string, key: string) {
  if (snapshot.audience_mode === "selected_only" && snapshot.audience_assignment_keys?.[clientId] === key) {
    return "explicitly_included";
  }
  if (snapshot.audience_mode === "all_except_selected" && snapshot.audience_client_ids?.includes(clientId)) {
    return "explicitly_excluded";
  }
  return "not_explicitly_configured";
}

function projectClientHistory(entry: HistoryEntry, clientId: string, key: string, includeGeneral: boolean, foodId?: string) {
  const { before, after, kind, id, approval_id, action, actor_id } = entry;
  const hasAudience = supportsAudience(kind);
  const previous = before && hasAudience ? clientConfiguration(before, clientId, key) : null;
  const updated = hasAudience ? clientConfiguration(after, clientId, key) : null;
  const explicitlyConfigured = [previous, updated].some(
    value => value === "explicitly_included" || value === "explicitly_excluded",
  );
  const statusChanged = before?.status !== after.status;
  const direct = kind === "client_exclusion" || (explicitlyConfigured && (statusChanged || previous !== updated));
  if (!direct) {
    if (!includeGeneral) return undefined;
    const allows = (snapshot: ApprovalSnapshot | null) => snapshot?.status === "active" &&
      audienceAllows(readAudience(snapshot, kind), clientId, key);
    if (hasAudience && allows(before) === allows(after)) return undefined;
  }

  let event_type: ClientHistoryEventType;
  if (!hasAudience) {
    event_type = after.status === "active" ? "exclusion_added" : "exclusion_removed";
  } else if (after.status === "revoked") {
    event_type = "revoked";
  } else if (before === null) {
    event_type = "created";
  } else if (before.status === "revoked") {
    event_type = "reactivated";
  } else {
    event_type = before.audience_mode === "selected_only" && updated === "explicitly_included" &&
      Object.hasOwn(before.audience_assignment_keys ?? {}, clientId) && previous !== updated
      ? "client_reselected" : "audience_changed";
  }

  const original = sourceOf(entry);
  const alternative = alternativeOf(entry);
  const list = listOf(entry);
  const labelIds = [...new Set([original, alternative, foodId].filter(value => value !== undefined))];
  const snapshot = (state: ApprovalSnapshot, configuration: typeof updated) => ({
    food_labels: Object.fromEntries(labelIds.filter(food => Object.hasOwn(state.food_labels, food))
      .map(food => [food, state.food_labels[food]])),
    exchange_list_name: state.exchange_list_name,
    audience_mode: hasAudience ? state.audience_mode ?? "all_clients" : undefined,
    client_configuration: configuration ?? undefined,
  });
  // Free-text reasons can contain information about other clients, even on manual exclusions.
  return {
    id, approval_id, actor_id, action, kind, event_type, event_scope: direct ? "client_specific" : "general",
    client_id: kind === "client_exclusion" ? clientId : undefined,
    original_food_id: original, alternative_food_id: alternative, exchange_list_id: list,
    before: before && snapshot(before, previous), after: snapshot(after, updated),
  };
}

const clientHistorySources = ["client", "general"] as const;
type ClientHistorySource = typeof clientHistorySources[number];
const clientHistoryCursor = /^v1\.(client|general)\.([A-Za-z0-9]{20})\.([a-f0-9]{64})$/;
const invalidHistoryCursor = () =>
  new FoodAlternativeApprovalError(400, "invalid-history-cursor", "Invalid client approval history cursor. Refresh and try again.");

export async function listClientApprovalHistory(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  filters: Record<string, unknown>) {
  assertQueryFields(filters, [...historyFilters, "include_general_changes", "event_type"]);
  const clientId = filters.client_id;
  if (!validId(clientId)) throw new AccountInputError("Supply a valid client identifier.");
  const parsed = parseHistoryFilters(filters);
  const eventType = optional(filters.event_type,
    (value): value is ClientHistoryEventType => clientHistoryEventTypes.includes(value as ClientHistoryEventType),
    "client approval event type");
  const general = optional(filters.include_general_changes,
    (value): value is "true" | "false" => value === "true" || value === "false", "include general changes filter") === "true";
  const cursor = typeof filters.after === "string" ? clientHistoryCursor.exec(filters.after) : null;
  if (filters.after !== undefined && !cursor) throw invalidHistoryCursor();
  if (actor.role !== "dietitian") throw new PermissionDeniedError();

  const db = accounts.firestore;
  return db.runTransaction(async tx => {
    const assignment = await getCurrentAssignment(db, clientId, tx);
    if (!assignment || !assignmentIncludesActor(actor, assignment)) throw new PermissionDeniedError();
    const key = assignmentKey(assignment.data);
    let from = key ? Timestamp.fromDate(new Date(assignment.data.assigned_at as string)) : undefined;
    if (from && assignment.client.role_revision > 0) {
      // Reactivation can advance the account revision while retaining the original assigned_at.
      const access = await tx.get(db.doc(`account_access/${clientId}`));
      const changedAt = access.get("updated_at");
      if (access.get("revision") !== assignment.client.role_revision || !(changedAt instanceof Timestamp)) {
        from = undefined;
      } else if (changedAt.valueOf() > from.valueOf()) {
        from = changedAt;
      }
    }
    if (!from || !key) {
      if (cursor) throw invalidHistoryCursor();
      return { entries: [], next_cursor: null };
    }
    if (parsed.from && parsed.from.valueOf() > from.valueOf()) from = parsed.from;
    const { until, foodId, listId, action } = parsed;
    const binding = createHash("sha256").update(JSON.stringify([
      actor.uid, actor.roleRevision ?? 0, clientId, key, general, foodId, listId, action, eventType, filters.from, filters.through,
    ])).digest("hex");
    const historyFor = (source: ClientHistorySource) =>
      approvalScope(db, actor.uid, source === "client" ? clientId : undefined).history;
    let anchorTime: Timestamp | undefined;
    if (cursor) {
      if (cursor[3] !== binding) throw invalidHistoryCursor();
      const anchor = await tx.get(historyFor(cursor[1] as ClientHistorySource).doc(cursor[2]!));
      const at = anchor.get("occurred_at");
      if (!(at instanceof Timestamp) || at.valueOf() < from.valueOf() ||
          (until && at.valueOf() >= until.valueOf())) throw invalidHistoryCursor();
      anchorTime = at;
    }
    if (until && from.valueOf() >= until.valueOf()) return { entries: [], next_cursor: null };

    const pages = await Promise.all(clientHistorySources.map(async source => {
      let query = historyQuery(historyFor(source), from, until);
      if (cursor && anchorTime) {
        // The client source sorts first when both the timestamp and document ID tie.
        query = source === "general" && cursor[1] === "client"
          ? query.startAt(anchorTime, cursor[2]) : query.startAfter(anchorTime, cursor[2]);
      }
      const page = await tx.get(query.limit(pageSize + 1));
      return page.docs.map(doc => {
        const at = doc.get("occurred_at");
        if (!(at instanceof Timestamp) || !historyId.test(doc.id)) throw invalidRecord();
        return { doc, source, at };
      });
    }));
    const scanned = pages.flat().sort((a, b) => {
      const timeOrder = b.at.seconds - a.at.seconds || b.at.nanoseconds - a.at.nanoseconds;
      if (timeOrder) return timeOrder;
      if (a.doc.id !== b.doc.id) return a.doc.id > b.doc.id ? -1 : 1;
      return a.source === b.source ? 0 : a.source === "client" ? -1 : 1;
    });
    const batch = scanned.slice(0, pageSize);
    const entries = batch.flatMap(({ doc, source, at }) => {
      const entry = readHistory(doc.id, doc.data(), actor.uid, source === "client" ? clientId : undefined);
      if (!matchesHistory(entry, parsed)) return [];
      const projected = projectClientHistory(entry, clientId, key, general, foodId);
      if (!projected || (eventType !== undefined && projected.event_type !== eventType)) return [];
      // Truncate milliseconds so a displayed timestamp cannot roll over into the next Nepal day.
      return [{ ...projected, occurred_at: new Date(at.toMillis()).toISOString() }];
    });
    const last = batch.at(-1);
    // Resume after the last scanned document, including on pages with no visible matches.
    return { entries, next_cursor: last && scanned.length > pageSize
      ? `v1.${last.source}.${last.doc.id}.${binding}` : null };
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
  current: ApprovalRow, historyIdValue: unknown, audience: Audience | undefined): Promise<ApprovalSnapshot> {
  const clientId = clientOf(current);
  if (historyIdValue === undefined) {
    // Foundation-era records have no pointer to their last event.
    const matches = await tx.get(scope.history.where("approval_id", "==", current.id)
      .where("after.revision", "==", current.revision).limit(2));
    if (matches.size > 1) throw invalidRecord();
    const event = matches.docs[0];
    if (!event) {
      const snapshot = await snapshotForActivation(db, tx, current.dietitian_id, current, current.revision, true);
      return { ...snapshot, ...audience, status: current.status };
    }
    historyIdValue = event.id;
  }
  if (typeof historyIdValue !== "string" || !historyId.test(historyIdValue)) throw invalidRecord();
  const event = await tx.get(scope.history.doc(historyIdValue));
  const data = event.data();
  if (!data) throw invalidRecord();
  const entry = readHistory(event.id, data, current.dietitian_id, clientId);
  if (entry.approval_id !== current.id || entry.after.status !== current.status ||
      entry.after.revision !== current.revision ||
      !sameAudience(readAudience(entry.after, current.kind), audience)) throw invalidRecord();
  return entry.after;
}

export async function setApprovalStatus(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  input: Record<string, unknown>): Promise<ApprovalRow & ReturnType<typeof publicAudience>> {
  const fields = ["kind", "original_food_id", "alternative_food_id", "exchange_list_id", "client_id", "status",
    "revision", "reason", "audience_mode", "audience_client_ids", "reselect_client_ids"];
  if (Object.keys(input).some(key => !fields.includes(key))) {
    throw new AccountInputError("The approval change includes an unsupported field.");
  }
  const relationship = parseRelationship(input, () => new AccountInputError("Choose a valid approval relationship."));
  const { status, revision } = input;
  if (status !== "active" && status !== "revoked") throw new AccountInputError("Choose an approval status.");
  if (revision !== 0 && !positiveInteger(revision)) throw new AccountInputError("Supply a valid approval revision.");
  const requested = readAudienceSelection(input, relationship.kind,
    () => new AccountInputError("Choose a valid approval audience of up to 100 clients."));
  if (status === "revoked" && requested) throw new AccountInputError("Revocation preserves the saved approval audience.");
  const reselected = optional(input.reselect_client_ids, (value): value is string[] =>
    requested?.audience_mode === "selected_only" && Array.isArray(value) && value.length <= maxAudienceClients &&
    value.every(id => validId(id) && requested.audience_client_ids.includes(id)), "approval audience reselect_client_ids");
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
    const previous = data ? readAudience(data, relationship.kind) : undefined;
    if (current === null && status === "revoked") {
      throw new FoodAlternativeApprovalError(404, "not-found", "Approval relationship not found.");
    }
    const currentRevision = current?.revision ?? 0;
    const retry = current?.status === status && revision === currentRevision - 1 &&
      (requested === undefined || sameSelection(previous, requested));
    if (revision !== currentRevision && !retry) {
      throw new FoodAlternativeApprovalError(409, "approval-changed", "This approval changed. Refresh before continuing.");
    }
    const selected = (requested ?? previous)?.audience_client_ids ?? [];
    const assignments = await getOwnedClientAssignments(db, actor, tx, selected);
    const audience = requested && !retry ? bindAudience(requested, previous, assignments, new Set(reselected)) : previous;
    const projection = publicAudience(audience, assignments);
    if (current?.status === status && (retry || sameAudience(previous, audience))) return { current, projection };

    const before = current ? await previousApprovalSnapshot(db, tx, scope, current, data?.history_id, previous) : null;
    const nextRevision = currentRevision + 1;
    const after: ApprovalSnapshot = status === "revoked" && before
      ? { ...before, status, revision: nextRevision }
      : { ...await snapshotForActivation(db, tx, actor.uid, relationship, nextRevision), ...audience };
    const now = FieldValue.serverTimestamp();
    const eventId = appendApprovalHistory(db, tx, actor, relationship, before, after, reason ?? undefined);
    const update = { status, revision: nextRevision, updated_at: now, updated_by: actor.uid, history_id: eventId,
      ...audience,
      ...(previous?.audience_assignment_keys && !audience?.audience_assignment_keys
        ? { audience_assignment_keys: FieldValue.delete() } : {}),
    };
    if (current) tx.update(ref, update);
    else tx.create(ref, { ...relationship, ...update, dietitian_id: actor.uid, created_at: now, created_by: actor.uid });
    return { current, nextRevision, projection, eventRef: scope.history.doc(eventId) };
  });

  if (!outcome.eventRef) return { ...outcome.current!, ...outcome.projection };
  // The immutable event keeps the response tied to this write if another update commits first.
  const at = (await outcome.eventRef.get()).get("occurred_at");
  if (!(at instanceof Timestamp)) throw invalidRecord();
  const updatedAt = at.toDate().toISOString();
  return { id, ...relationship, ...outcome.projection, status, revision: outcome.nextRevision, dietitian_id: actor.uid,
    created_at: outcome.current?.created_at ?? updatedAt, created_by: actor.uid, updated_at: updatedAt, updated_by: actor.uid };
}

export type FoodAlternativeApprovalDecision =
  | { approved: true; individualApprovalId: string | null; exchangeListIds: readonly string[] }
  | { approved: false; reason: "assignment_unavailable" | "food_unavailable" | "client_exclusion" |
      "food_pair_exclusion" | "audience_restricted" | "no_approval" };

export async function readClientApprovalDecisions(accounts: FirestoreAccountService, actor: AuthenticatedUser,
  query: Record<string, unknown>) {
  assertQueryFields(query, ["client_id", "original_food_id", "alternative_food_id"]);
  const { client_id: clientId, original_food_id: source, alternative_food_id: alternatives } = query;
  const ids = Array.isArray(alternatives) ? alternatives : [alternatives];
  if (!validId(clientId) || !isCatalogueFoodId(source) || !ids.length || ids.length > pageSize ||
      !ids.every(isCatalogueFoodId)) throw new AccountInputError("Choose an assigned client and up to 50 alternative food IDs.");
  const db = accounts.firestore;
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  return db.runTransaction(async tx => {
    const result = await resolveFoodAlternativeApprovals(db, tx, clientId, source, ids, actor);
    return { decisions: [...result].map(([alternative_food_id, decision]) => decision.approved
      ? { alternative_food_id, approved: true, individual_approval_id: decision.individualApprovalId,
        exchange_list_ids: decision.exchangeListIds }
      : { alternative_food_id, approved: false, reason: decision.reason }) };
  }, { readOnly: true });
}

/** Pass trusted client/plan context and a transaction before any swap writes. */
export async function resolveFoodAlternativeApprovals(db: Firestore, tx: Transaction,
  clientId: string, originalFoodId: string, alternativeFoodIds: readonly string[],
  dietitian?: AuthenticatedUser,
): Promise<ReadonlyMap<string, FoodAlternativeApprovalDecision>> {
  const decisions = new Map<string, FoodAlternativeApprovalDecision>();
  const ids = [...new Set(alternativeFoodIds)];
  if (!ids.length) return decisions;
  const assignment = validId(clientId) ? await getCurrentAssignment(db, clientId, tx) : null;
  if (dietitian && (!assignment || !assignmentIncludesActor(dietitian, assignment))) {
    throw new PermissionDeniedError("The client is outside the current assignment.");
  }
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
  const individual = new Map<string, { id: string; allowed: boolean }>();
  const blockedPairs = new Set<string>();
  const approvedLists = new Map<string, boolean>();
  const key = assignmentKey(assignment?.data);
  for (const doc of generalDocs) {
    const data = doc.data();
    if (!data) continue;
    const row = readApproval(doc.id, data, uid);
    if (row.status !== "active") continue;
    if (row.kind === "food_pair_exclusion") blockedPairs.add(row.alternative_food_id);
    if (row.kind === "food_approval" || row.kind === "exchange_list_approval") {
      let allowed: boolean;
      try {
        allowed = audienceAllows(readAudience(data, row.kind), clientId, key);
      } catch (error) {
        if (!(error instanceof InvalidApprovalAudience)) throw error;
        allowed = false;
      }
      if (row.kind === "food_approval") individual.set(row.alternative_food_id, { id: row.id, allowed });
      else if (row.kind === "exchange_list_approval") approvedLists.set(row.exchange_list_id, allowed);
    }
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
      const directApproval = individual.get(id);
      const exchangeListIds = [...approvedLists.keys()].filter(listId => lists.get(listId)?.labels.has(id)).sort();
      if (directApproval?.allowed === false || exchangeListIds.some(listId => approvedLists.get(listId) === false)) {
        decisions.set(id, { approved: false, reason: "audience_restricted" });
      } else {
        decisions.set(id, directApproval || exchangeListIds.length
          ? { approved: true, individualApprovalId: directApproval?.id ?? null, exchangeListIds }
          : { approved: false, reason: "no_approval" });
      }
    }
  }
  return decisions;
}
