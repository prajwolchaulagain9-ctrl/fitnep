import { createHash } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { customFoodsForPlan } from "./custom_foods";
import { AuthenticatedUser } from "./domain";
import { parsePlanFoodSelections, PlanFoodItem, PlanFoodSelection, resolvePlanFoodItems } from "./food_catalogue";
import {
  containsContactDetails, isRecord, parseRequestId, parseRevision, readSummary, requireDietitian,
} from "./meal_library";

// A dietitian's own exchange lists (US21 Phase 4): food alternatives that the
// dietitian chose by hand, each with its own portion. The server never
// compares alternatives, calculates equivalence or suggests substitutions;
// it only stores the dietitian's choices with server-resolved food details.
// Lists hold no client, plan or health information and are never shown to
// clients.

export const exchangeListLimits = {
  maxActive: 100,
  maxArchived: 100,
  minItems: 2,
  maxItems: 30,
  nameMaxLength: 60,
  descriptionMaxLength: 300,
  maxAmount: 10_000,
} as const;

/** A filter label only; it never implies nutritional equivalence. */
export const foodGroups = [
  "cereals_grains", "pulses_legumes", "milk_dairy", "meat_fish_egg",
  "vegetables", "fruits", "fats_oils_nuts", "other",
] as const;
export type FoodGroup = (typeof foodGroups)[number];
type ListStatus = "active" | "archived";

export class ExchangeListError extends Error {
  constructor(readonly statusCode: 404, message: string) {
    super(message);
    this.name = "ExchangeListError";
  }
}

const notFound = () => new ExchangeListError(404, "Exchange list not found.");
export const exchangeListCollection = (db: Firestore, uid: string) => db.collection(`users/${uid}/exchange_lists`);
const summaryRef = (db: Firestore, uid: string) => db.doc(`users/${uid}/exchange_list_state/summary`);
const changedMessage = "This exchange list changed. Refresh before continuing.";

// ---------------------------------------------------------------------------
// Input parsing
// ---------------------------------------------------------------------------

type ListContent = {
  name: string;
  description: string;
  food_group: FoodGroup | null;
  items: PlanFoodSelection[];
};

function requireKeys(input: Record<string, unknown>, allowed: readonly string[]): void {
  if (Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError("The exchange list includes an unsupported field.");
  }
}

function rejectContactDetails(value: string, field: string): void {
  if (containsContactDetails(value)) {
    // Never echo the detected value back.
    throw new AccountInputError(`Remove e-mail addresses and phone numbers from the ${field}.`);
  }
}

function parseFoodGroup(value: unknown): FoodGroup {
  const group = foodGroups.find(option => option === value);
  if (!group) throw new AccountInputError("Choose a food group.");
  return group;
}

export function parseExchangeListContent(input: Record<string, unknown>): ListContent {
  const rawName = input.name;
  const name = typeof rawName === "string" ? rawName.trim() : "";
  if (!name || name.length > exchangeListLimits.nameMaxLength || /[\u0000-\u001f\u007f]/.test(name)) {
    throw new AccountInputError(`Enter a list name of up to ${exchangeListLimits.nameMaxLength} characters.`);
  }
  rejectContactDetails(name, "list name");
  const rawDescription = input.description;
  const description = typeof rawDescription === "string" ? rawDescription.trim() : "";
  // Line breaks and tabs are allowed in the description.
  if (!description || description.length > exchangeListLimits.descriptionMaxLength ||
      /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(description)) {
    throw new AccountInputError(
      `Enter a description of up to ${exchangeListLimits.descriptionMaxLength} characters.`);
  }
  rejectContactDetails(description, "description");
  const foodGroup = input.food_group === undefined || input.food_group === null
    ? null : parseFoodGroup(input.food_group);
  const rawItems = input.items;
  if (!Array.isArray(rawItems) || rawItems.length < exchangeListLimits.minItems ||
      rawItems.length > exchangeListLimits.maxItems) {
    throw new AccountInputError(
      `Add between ${exchangeListLimits.minItems} and ${exchangeListLimits.maxItems} food alternatives.`);
  }
  // Each alternative is the shared plan-food portion; refresh flags and
  // schedule slots do not apply to a list.
  for (const item of rawItems) {
    if (isRecord(item) && Object.keys(item).some(key => key === "slot" || key === "refresh_nutrition")) {
      throw new AccountInputError("Each alternative needs only a food and its portion.");
    }
  }
  const items = parsePlanFoodSelections(rawItems);
  const seen = new Set<string>();
  for (const [index, item] of items.entries()) {
    if (seen.has(item.food_id)) {
      throw new AccountInputError("Each food can appear only once in an exchange list.");
    }
    seen.add(item.food_id);
    if (item.amount !== undefined && item.amount > exchangeListLimits.maxAmount) {
      throw new AccountInputError(
        `Enter an amount of up to ${exchangeListLimits.maxAmount.toLocaleString("en")} for each food.`);
    }
    if (item.amount_text !== undefined) rejectContactDetails(item.amount_text, `quantity of food ${index + 1}`);
  }
  return { name, description, food_group: foodGroup, items };
}

export function parseExchangeListId(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new AccountInputError("Choose an exchange list.");
  }
  return value;
}

export function parseExchangeListQuery(query: Record<string, unknown>): { status: ListStatus; foodGroup?: FoodGroup } {
  if (Object.keys(query).some(key => key !== "status" && key !== "food_group")) {
    throw new AccountInputError("Filter exchange lists by status or food group only.");
  }
  const { status = "active", food_group: foodGroup } = query;
  if (status !== "active" && status !== "archived") {
    throw new AccountInputError("Choose active or archived exchange lists.");
  }
  return foodGroup === undefined ? { status } : { status, foodGroup: parseFoodGroup(foodGroup) };
}

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------

function isoTime(value: unknown): string | null {
  return value instanceof Timestamp ? value.toDate().toISOString() : null;
}

/** The stored list as returned to its owner: no totals or comparisons. */
export function publicExchangeList(id: string, data: DocumentData) {
  return {
    id, name: data.name as string, description: data.description as string,
    food_group: (data.food_group ?? null) as FoodGroup | null,
    items: (data.items ?? []) as PlanFoodItem[],
    status: data.status as ListStatus, revision: data.revision as number,
    created_at: isoTime(data.created_at), updated_at: isoTime(data.updated_at),
    archived_at: isoTime(data.archived_at),
  };
}

function ownedList(data: DocumentData | undefined, uid: string): DocumentData {
  // Only the caller's own path is read; a missing list and another
  // dietitian's list ID are reported the same way.
  if (!data || data.owner_id !== uid) throw notFound();
  return data;
}

function auditList(
  audit: FirestoreAuditWriter, transaction: Transaction, actor: AuthenticatedUser, correlationId: string,
  action: "exchange_list.created" | "exchange_list.updated" | "exchange_list.archived" | "exchange_list.restored",
  listId: string, revision: number, status: ListStatus,
) {
  audit.appendInTransaction(transaction, {
    actor, action, targetType: "exchange_list", targetId: listId, revision, status,
    outcome: "succeeded", correlationId,
  });
}

export async function listExchangeLists(db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>) {
  const filter = parseExchangeListQuery(query);
  await requireDietitian(db, actor);
  const [snapshot, summary] = await Promise.all([exchangeListCollection(db, actor.uid).get(), summaryRef(db, actor.uid).get()]);
  const counts = readSummary(summary.data());
  const found = snapshot.docs
    .filter(doc => doc.get("owner_id") === actor.uid && doc.get("status") === filter.status &&
      (filter.foodGroup === undefined || doc.get("food_group") === filter.foodGroup))
    .map(doc => publicExchangeList(doc.id, doc.data()))
    .sort((a, b) => a.name.localeCompare(b.name, "en", { sensitivity: "base" }) || a.id.localeCompare(b.id));
  return {
    lists: found,
    counts: { active: counts.active_count, archived: counts.archived_count },
    limits: { active_max: exchangeListLimits.maxActive, archived_max: exchangeListLimits.maxArchived },
  };
}

export async function createExchangeList(
  db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["name", "description", "food_group", "items", "request_id"]);
  const content = parseExchangeListContent(input);
  const requestId = parseRequestId(input.request_id);
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "exchange_lists", requestId])).digest("hex");
  const fingerprint = createHash("sha256").update(JSON.stringify(content)).digest("hex");
  const ref = exchangeListCollection(db, actor.uid).doc(id);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [existing, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    if (existing.exists) {
      // A retried creation returns the saved list; different content under
      // the same request ID is refused.
      if (existing.get("request_fingerprint") !== fingerprint) {
        throw new AccountInputError(
          "This exchange list was already saved. Open it from your exchange lists to make changes.");
      }
      return;
    }
    const counts = readSummary(summary.data());
    if (counts.active_count >= exchangeListLimits.maxActive) {
      throw new AccountInputError(`You have ${exchangeListLimits.maxActive} active exchange lists, the most ` +
        "allowed. Archive a list before adding another.");
    }
    // Names, units, nutrition and allergen tags come from the catalogue or
    // the caller's own custom foods; anything else is refused.
    const items = resolvePlanFoodItems(content.items,
      await customFoodsForPlan(db, transaction, actor.uid, content.items, [], { activeOnly: true }));
    const now = FieldValue.serverTimestamp();
    transaction.create(ref, {
      owner_id: actor.uid, name: content.name, description: content.description,
      food_group: content.food_group, items, status: "active", revision: 1,
      request_fingerprint: fingerprint, created_at: now, updated_at: now, archived_at: null,
    });
    transaction.set(summaryRef(db, actor.uid), { ...counts, active_count: counts.active_count + 1, updated_at: now });
    auditList(audit, transaction, scopedActor, correlationId, "exchange_list.created", id, 1, "active");
  });
  return publicExchangeList(id, (await ref.get()).data()!);
}

export async function updateExchangeList(
  db: Firestore, actor: AuthenticatedUser, listId: string, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["name", "description", "food_group", "items", "revision"]);
  const content = parseExchangeListContent(input);
  const revision = parseExchangeRevision(input.revision);
  const ref = exchangeListCollection(db, actor.uid).doc(listId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const current = ownedList((await transaction.get(ref)).data(), actor.uid);
    if (current.status !== "active") throw new AccountInputError("Restore this exchange list before editing it.");
    if (current.revision !== revision) throw new AccountInputError(changedMessage);
    const previous = (current.items ?? []) as PlanFoodItem[];
    const items = resolvePlanFoodItems(content.items,
      await customFoodsForPlan(db, transaction, actor.uid, content.items, previous, { activeOnly: true }), previous);
    const next = revision + 1;
    transaction.update(ref, {
      name: content.name, description: content.description, food_group: content.food_group, items,
      revision: next, updated_at: FieldValue.serverTimestamp(),
    });
    auditList(audit, transaction, scopedActor, correlationId, "exchange_list.updated", listId, next, "active");
  });
  return publicExchangeList(listId, (await ref.get()).data()!);
}

export async function setExchangeListStatus(
  db: Firestore, actor: AuthenticatedUser, listId: string, target: ListStatus,
  input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["revision"]);
  const revision = parseExchangeRevision(input.revision);
  const ref = exchangeListCollection(db, actor.uid).doc(listId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [snapshot, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    const current = ownedList(snapshot.data(), actor.uid);
    if (current.status === target) {
      // A replay after a lost response keeps the list as it is.
      if (revision === current.revision || revision === current.revision - 1) return;
      throw new AccountInputError(changedMessage);
    }
    if (current.revision !== revision) throw new AccountInputError(changedMessage);
    const counts = readSummary(summary.data());
    if (target === "archived" && counts.archived_count >= exchangeListLimits.maxArchived) {
      throw new AccountInputError(`Your archive is full (${exchangeListLimits.maxArchived} exchange lists). ` +
        "Restore an archived list first.");
    }
    if (target === "active" && counts.active_count >= exchangeListLimits.maxActive) {
      throw new AccountInputError(`You have ${exchangeListLimits.maxActive} active exchange lists, the most ` +
        "allowed. Archive a list before restoring another.");
    }
    const next = revision + 1;
    const now = FieldValue.serverTimestamp();
    transaction.update(ref, {
      status: target, revision: next, updated_at: now, archived_at: target === "archived" ? now : null,
    });
    const delta = target === "archived" ? 1 : -1;
    transaction.set(summaryRef(db, actor.uid), {
      active_count: Math.max(0, counts.active_count - delta),
      archived_count: Math.max(0, counts.archived_count + delta),
      updated_at: now,
    });
    auditList(audit, transaction, scopedActor, correlationId,
      target === "archived" ? "exchange_list.archived" : "exchange_list.restored", listId, next, target);
  });
  return publicExchangeList(listId, (await ref.get()).data()!);
}

/** The Phase 1 revision check, with a message about exchange lists. */
function parseExchangeRevision(value: unknown): number {
  try {
    return parseRevision(value);
  } catch {
    throw new AccountInputError("Reload your exchange lists before making changes.");
  }
}
