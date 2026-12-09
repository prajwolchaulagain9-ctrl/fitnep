import { createHash } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { customFoodsForPlan } from "./custom_foods";
import { AuthenticatedUser } from "./domain";
import { parsePlanFoodSelections, PlanFoodItem, PlanFoodSelection, resolvePlanFoodItems } from "./food_catalogue";

// A dietitian's reusable meals. Each meal lives under its owner's account and
// holds only meal content (name, note, type and food portions): no client,
// plan or health information. Plans receive copies, never references.

export const mealLibraryLimits = {
  maxActive: 200,
  maxArchived: 200,
  maxItems: 50,
  titleMaxLength: 60,
  noteMaxLength: 200,
} as const;

export const mealTypes = ["early_morning", "breakfast", "lunch", "snack", "dinner", "other"] as const;
export type MealType = (typeof mealTypes)[number];
type MealStatus = "active" | "archived";

export class MealLibraryError extends Error {
  constructor(readonly statusCode: 404, message: string) {
    super(message);
    this.name = "MealLibraryError";
  }
}

const notFound = () => new MealLibraryError(404, "Saved meal not found.");
const meals = (db: Firestore, uid: string) => db.collection(`users/${uid}/meal_library`);
const summaryRef = (db: Firestore, uid: string) => db.doc(`users/${uid}/meal_library_state/summary`);

// ---------------------------------------------------------------------------
// Contact-detail detection for free text (meal name, note, text quantities).
// Only free-text fields are checked; numeric amounts, IDs and system fields
// never are. Rules are deliberately narrow so food quantities, ranges,
// decimals, times and nutrient values are accepted.
// ---------------------------------------------------------------------------

function prepareForContactCheck(text: string): string {
  return text.normalize("NFKC")
    .replace(/[​-‍⁠﻿]/g, "")
    .replace(/[०-९]/g, digit => String(digit.charCodeAt(0) - 0x0966));
}

const emailPattern = /[\p{L}\p{N}._%+-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.\p{L}{2,}/u;
const spelledAt = String.raw`(?:\s+at\s+|\s*[\[(]\s*at\s*[\])]\s*)`;
const spelledDot = String.raw`(?:\s+dot\s+|\s*[\[(]\s*dot\s*[\])]\s*)`;
const spelledEmailPattern = new RegExp(
  String.raw`[\p{L}\p{N}._%+-]+${spelledAt}[\p{L}\p{N}-]+${spelledDot}(?:com|net|org|np|edu|gov|info|co)(?![\p{L}\p{N}])`, "iu");
const longDigitRun = /\d{7,}/;
// Digit groups joined by at most one space, dot or hyphen (and optional
// parentheses). Wider separators such as " - ", "/", "," or words end a group,
// so ranges like "980 - 1000 kcal" are never joined into one number.
const digitGroupSource = String.raw`\+?\(?\d+\)?(?:[ .\-]?\(?\d+\)?)*`;
const digitGroups = new RegExp(digitGroupSource, "g");
const landlinePattern = /(?<![\d.])0\d{1,2}-\d{6,7}(?![\d.])/;
const labelledNumber = new RegExp(
  String.raw`(?<![\p{L}\p{N}\p{M}])(?:phone|ph|tel|mobile|mob|cell|contact|call|whatsapp|viber|फोन|मोबाइल|सम्पर्क)` +
  String.raw`(?![\p{L}\p{N}\p{M}])[\s:.\-]{0,3}(${digitGroupSource})`, "giu");

function isNepalMobile(digits: string): boolean {
  const local = digits.length === 13 && digits.startsWith("977") ? digits.slice(3)
    : digits.length === 11 && digits.startsWith("0") ? digits.slice(1) : digits;
  return local.length === 10 && /^9[78]/.test(local);
}

export function containsContactDetails(value: string): boolean {
  const text = prepareForContactCheck(value);
  if (emailPattern.test(text) || spelledEmailPattern.test(text) || longDigitRun.test(text) ||
      landlinePattern.test(text)) return true;
  for (const [group] of text.matchAll(digitGroups)) {
    const digits = group.replace(/\D/g, "");
    if (isNepalMobile(digits) || (group.startsWith("+") && digits.length >= 8)) return true;
  }
  for (const match of text.matchAll(labelledNumber)) {
    if (match[1]!.replace(/\D/g, "").length >= 6) return true;
  }
  return false;
}

function rejectContactDetails(value: string, field: string): void {
  if (containsContactDetails(value)) {
    // Never echo the detected value back.
    throw new AccountInputError(`Remove e-mail addresses and phone numbers from the ${field}.`);
  }
}

// ---------------------------------------------------------------------------
// Input parsing
// ---------------------------------------------------------------------------

type MealContent = {
  title: string;
  note: string | null;
  meal_type: MealType;
  items: PlanFoodSelection[];
};

export function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function requireKeys(input: Record<string, unknown>, allowed: readonly string[]): void {
  if (Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError("The meal includes an unsupported field.");
  }
}

export function parseMealContent(input: Record<string, unknown>): MealContent {
  const rawTitle = input.title;
  const title = typeof rawTitle === "string" ? rawTitle.trim() : "";
  if (!title || title.length > mealLibraryLimits.titleMaxLength || /[\u0000-\u001f\u007f]/.test(title)) {
    throw new AccountInputError(`Enter a meal name of up to ${mealLibraryLimits.titleMaxLength} characters.`);
  }
  rejectContactDetails(title, "meal name");
  const rawNote = input.note;
  if (rawNote !== undefined && rawNote !== null && typeof rawNote !== "string") {
    throw new AccountInputError("Enter a valid meal note.");
  }
  const note = typeof rawNote === "string" ? rawNote.trim() : "";
  // Line breaks and tabs are allowed so notes copied from a plan meal fit.
  if (note.length > mealLibraryLimits.noteMaxLength || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(note)) {
    throw new AccountInputError(`Enter a meal note of up to ${mealLibraryLimits.noteMaxLength} characters.`);
  }
  if (note) rejectContactDetails(note, "meal note");
  const mealType = mealTypes.find(option => option === input.meal_type);
  if (!mealType) throw new AccountInputError("Choose a meal type.");
  const rawItems = input.items;
  if (!Array.isArray(rawItems) || rawItems.length === 0 || rawItems.length > mealLibraryLimits.maxItems) {
    throw new AccountInputError(`Add between 1 and ${mealLibraryLimits.maxItems} foods to the meal.`);
  }
  const items = parsePlanFoodSelections(rawItems);
  for (const [index, item] of items.entries()) {
    if (item.slot !== undefined) throw new AccountInputError("A saved meal cannot schedule foods by day.");
    if (item.amount_text !== undefined) rejectContactDetails(item.amount_text, `quantity of food ${index + 1}`);
  }
  return { title, note: note || null, meal_type: mealType, items };
}

export function parseRevision(value: unknown): number {
  if (!Number.isSafeInteger(value) || (value as number) < 1) {
    throw new AccountInputError("Reload your meal library before making changes.");
  }
  return value as number;
}

export function parseRequestId(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new AccountInputError("Supply a valid request ID.");
  }
  return value;
}

export function parseMealId(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new AccountInputError("Choose a saved meal.");
  }
  return value;
}

export function parseMealLibraryQuery(query: Record<string, unknown>): { status: MealStatus; mealType?: MealType } {
  if (Object.keys(query).some(key => key !== "status" && key !== "meal_type")) {
    throw new AccountInputError("Filter saved meals by status or meal type only.");
  }
  const { status = "active", meal_type: mealType } = query;
  if (status !== "active" && status !== "archived") {
    throw new AccountInputError("Choose active or archived meals.");
  }
  if (mealType === undefined) return { status };
  const type = mealTypes.find(option => option === mealType);
  if (!type) throw new AccountInputError("Choose a meal type.");
  return { status, mealType: type };
}

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------

function isoTime(value: unknown): string | null {
  return value instanceof Timestamp ? value.toDate().toISOString() : null;
}

export function publicMeal(id: string, data: DocumentData) {
  return {
    id, title: data.title as string, note: (data.note ?? null) as string | null,
    meal_type: data.meal_type as MealType, items: (data.items ?? []) as PlanFoodItem[],
    status: data.status as MealStatus, revision: data.revision as number,
    created_at: isoTime(data.created_at), updated_at: isoTime(data.updated_at),
    archived_at: isoTime(data.archived_at),
  };
}

export type Summary = { active_count: number; archived_count: number };

export function readSummary(data: DocumentData | undefined): Summary {
  const count = (value: unknown) => Number.isSafeInteger(value) && (value as number) >= 0 ? value as number : 0;
  return { active_count: count(data?.active_count), archived_count: count(data?.archived_count) };
}

export async function requireDietitian(db: Firestore, actor: AuthenticatedUser, transaction?: Transaction) {
  const ref = db.doc(`users/${actor.uid}`);
  const snapshot = transaction ? await transaction.get(ref) : await ref.get();
  const account = accountFrom(actor.uid, snapshot.data());
  if (actor.role !== "dietitian" || !accountMatchesActor(account, actor)) throw new PermissionDeniedError();
  return { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
}

function ownedMeal(data: DocumentData | undefined, uid: string): DocumentData {
  // Only the caller's own path is ever read; a missing document (including
  // another dietitian's meal ID) is reported the same way.
  if (!data || data.owner_id !== uid) throw notFound();
  return data;
}

function auditMeal(
  audit: FirestoreAuditWriter, transaction: Transaction, actor: AuthenticatedUser, correlationId: string,
  action: "meal_library.created" | "meal_library.updated" | "meal_library.archived" | "meal_library.restored",
  mealId: string, revision: number, status: MealStatus,
) {
  audit.appendInTransaction(transaction, {
    actor, action, targetType: "meal_library_item", targetId: mealId, revision, status,
    outcome: "succeeded", correlationId,
  });
}

export async function listLibraryMeals(db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>) {
  const filter = parseMealLibraryQuery(query);
  await requireDietitian(db, actor);
  const [snapshot, summary] = await Promise.all([meals(db, actor.uid).get(), summaryRef(db, actor.uid).get()]);
  const counts = readSummary(summary.data());
  const list = snapshot.docs
    .filter(doc => doc.get("owner_id") === actor.uid && doc.get("status") === filter.status &&
      (filter.mealType === undefined || doc.get("meal_type") === filter.mealType))
    .map(doc => publicMeal(doc.id, doc.data()))
    .sort((a, b) => a.title.localeCompare(b.title, "en", { sensitivity: "base" }) || a.id.localeCompare(b.id));
  return {
    meals: list,
    counts: { active: counts.active_count, archived: counts.archived_count },
    limits: { active_max: mealLibraryLimits.maxActive, archived_max: mealLibraryLimits.maxArchived },
  };
}

export async function createLibraryMeal(
  db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["title", "note", "meal_type", "items", "request_id"]);
  const content = parseMealContent(input);
  const requestId = parseRequestId(input.request_id);
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "meal_library", requestId])).digest("hex");
  const fingerprint = createHash("sha256").update(JSON.stringify(content)).digest("hex");
  const ref = meals(db, actor.uid).doc(id);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [existing, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    if (existing.exists) {
      // A retried creation returns the saved meal; a different meal under the
      // same request ID is refused.
      if (existing.get("request_fingerprint") !== fingerprint) {
        throw new AccountInputError("This meal was already saved. Open it from your meal library to make changes.");
      }
      return;
    }
    const counts = readSummary(summary.data());
    if (counts.active_count >= mealLibraryLimits.maxActive) {
      throw new AccountInputError(
        `Your meal library is full (${mealLibraryLimits.maxActive} meals). Archive a meal before adding another.`);
    }
    const items = resolvePlanFoodItems(content.items,
      await customFoodsForPlan(db, transaction, actor.uid, content.items, []));
    const now = FieldValue.serverTimestamp();
    transaction.create(ref, {
      owner_id: actor.uid, title: content.title, note: content.note, meal_type: content.meal_type, items,
      status: "active", revision: 1, request_fingerprint: fingerprint,
      created_at: now, updated_at: now, archived_at: null,
    });
    transaction.set(summaryRef(db, actor.uid), { ...counts, active_count: counts.active_count + 1, updated_at: now });
    auditMeal(audit, transaction, scopedActor, correlationId, "meal_library.created", id, 1, "active");
  });
  return publicMeal(id, (await ref.get()).data()!);
}

export async function updateLibraryMeal(
  db: Firestore, actor: AuthenticatedUser, mealId: string, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["title", "note", "meal_type", "items", "revision"]);
  const content = parseMealContent(input);
  const revision = parseRevision(input.revision);
  const ref = meals(db, actor.uid).doc(mealId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const current = ownedMeal((await transaction.get(ref)).data(), actor.uid);
    if (current.status !== "active") throw new AccountInputError("Restore this meal before editing it.");
    if (current.revision !== revision) throw new AccountInputError("This meal changed. Refresh before continuing.");
    const previous = (current.items ?? []) as PlanFoodItem[];
    const items = resolvePlanFoodItems(content.items,
      await customFoodsForPlan(db, transaction, actor.uid, content.items, previous), previous);
    const next = revision + 1;
    transaction.update(ref, {
      title: content.title, note: content.note, meal_type: content.meal_type, items,
      revision: next, updated_at: FieldValue.serverTimestamp(),
    });
    auditMeal(audit, transaction, scopedActor, correlationId, "meal_library.updated", mealId, next, "active");
  });
  return publicMeal(mealId, (await ref.get()).data()!);
}

export async function setLibraryMealStatus(
  db: Firestore, actor: AuthenticatedUser, mealId: string, target: MealStatus,
  input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  requireKeys(input, ["revision"]);
  const revision = parseRevision(input.revision);
  const ref = meals(db, actor.uid).doc(mealId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [snapshot, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    const current = ownedMeal(snapshot.data(), actor.uid);
    if (current.status === target) {
      // A replay after a lost response (or a repeat of the same action) keeps
      // the meal as it is and writes nothing.
      if (revision === current.revision || revision === current.revision - 1) return;
      throw new AccountInputError("This meal changed. Refresh before continuing.");
    }
    if (current.revision !== revision) throw new AccountInputError("This meal changed. Refresh before continuing.");
    const counts = readSummary(summary.data());
    if (target === "archived" && counts.archived_count >= mealLibraryLimits.maxArchived) {
      throw new AccountInputError(
        `Your archive is full (${mealLibraryLimits.maxArchived} meals). Restore or reuse an archived meal first.`);
    }
    if (target === "active" && counts.active_count >= mealLibraryLimits.maxActive) {
      throw new AccountInputError(
        `Your meal library is full (${mealLibraryLimits.maxActive} meals). Archive a meal before restoring another.`);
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
    auditMeal(audit, transaction, scopedActor, correlationId,
      target === "archived" ? "meal_library.archived" : "meal_library.restored", mealId, next, target);
  });
  return publicMeal(mealId, (await ref.get()).data()!);
}
