import { createHash } from "node:crypto";
import { Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AccountInputError, accountFrom, accountMatchesActor } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { readMealTracking } from "./client_daily_meals";
import { readEngagement, saveEngagement } from "./client_engagement";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate, nepalTimeZone } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { readWaterDay, waterClientRef, waterDayRef, WaterIntakeEntry, waterTotal, waterTotalUntil } from "./water_day";
import { WaterIntakeError } from "./water_intake_error";
import { readHistoricalWaterTarget, readWaterTarget } from "./water_targets";

const dayMillis = 86_400_000;
const maxEntryMl = 10_000;
/** Undone entries count too, so one day always stays small enough to read in one transaction. */
export const maxWaterEntriesPerDay = 100;
const weekDays = 7;

export function isWaterDate(value: unknown): value is string {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;
}

const shiftDate = (date: string, days: number) =>
  new Date(Date.parse(date) + days * dayMillis).toISOString().slice(0, 10);

export function parseWaterIntakeInput(input: Record<string, unknown>): {
  amount_ml: number; request_id?: string; date?: string;
} {
  if (Object.keys(input).some(key => !["date", "amount_ml", "request_id"].includes(key))) {
    throw new AccountInputError("Only amount_ml and request_id may be supplied.");
  }
  const { date, amount_ml: amount, request_id } = input;
  if (date !== undefined && !isWaterDate(date)) {
    throw new AccountInputError("Choose a valid date (YYYY-MM-DD).");
  }
  if (typeof amount !== "number" || !Number.isSafeInteger(amount) || amount < 1 || amount > maxEntryMl) {
    throw new AccountInputError("Enter a water amount between 1 and 10,000 ml.");
  }
  if (request_id !== undefined && (typeof request_id !== "string" || !/^[A-Za-z0-9_-]{16,128}$/.test(request_id))) {
    throw new AccountInputError("Supply a valid request ID.");
  }
  return { amount_ml: amount, ...(request_id === undefined ? {} : { request_id: request_id as string }),
    ...(date === undefined ? {} : { date }) };
}

function assertOwner(actor: AuthenticatedUser, clientId: string) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
}

/** Writing needs an active account and the current privacy acceptance, like recording a meal. */
async function assertCanRecord(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, clientId: string) {
  const account = accountFrom(clientId, (await transaction.get(db.doc(`users/${clientId}`))).data());
  if (!accountMatchesActor(account, actor) ||
      !(await new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction))) {
    throw new PermissionDeniedError();
  }
}

async function readDayState(db: Firestore, transaction: Transaction, clientId: string, now: number) {
  const engagement = await readEngagement(db, transaction, clientId, now);
  const { today } = engagement.state;
  const [water, target, meals] = await Promise.all([
    readWaterDay(db, transaction, clientId, today), readWaterTarget(db, transaction, clientId, today),
    readMealTracking(db, transaction, clientId, today),
  ]);
  return { today, water, target, meals, engagement: engagement.state };
}

const daySummary = (date: string, total_ml: number, entries: readonly WaterIntakeEntry[],
  target: { target_ml: number; source: string }) => ({
  date, total_ml, target_ml: target.target_ml, target_source: target.source, latest_entry_id: entries.at(-1)?.id ?? null,
});

/**
 * Adds water to the current Nepal day by the server's clock. The same
 * `request_id` never adds twice, also when the retry arrives after midnight
 * or after the entry was undone.
 */
export async function logWaterIntake(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string) {
  assertOwner(actor, clientId);
  const { amount_ml, request_id, date } = parseWaterIntakeInput(input);
  const entryId = request_id === undefined ? db.collection("client_water_intake").doc().id
    : createHash("sha256").update(JSON.stringify([clientId, "water_intake", request_id])).digest("hex");
  const client = waterClientRef(db, clientId);
  const requestRef = request_id === undefined ? null : client.collection("requests").doc(entryId);
  return db.runTransaction(async transaction => {
    await assertCanRecord(db, transaction, actor, clientId);
    const now = Date.now();
    const { today, water, target, meals, engagement } = await readDayState(db, transaction, clientId, now);
    const entryRef = water.ref.collection("entries").doc(entryId);
    if (requestRef) {
      const request = await transaction.get(requestRef);
      const previous = request.exists
        ? await transaction.get(waterDayRef(db, clientId, request.get("date") as string).collection("entries").doc(entryId))
        : await findLegacyWaterRequest(transaction, client, entryId);
      if (previous?.exists) {
        if (previous.get("amount_ml") !== amount_ml) {
          throw new WaterIntakeError(409, "request-conflict", "This water entry was already saved with another amount.");
        }
        if (!request.exists) transaction.create(requestRef, { date: previous.get("date") });
        return { already_recorded: true, undone: previous.get("voided_at") !== undefined,
          entry: { id: entryId, client_id: clientId, date: previous.get("date") as string, amount_ml,
            recorded_at: (previous.get("recorded_at") as Timestamp).toDate().toISOString() },
          ...daySummary(today, water.total_ml, water.entries, target) };
      }
    }
    if (date !== undefined && date !== today) {
      throw new AccountInputError("Water can be added only for today in Nepal time. Refresh and try again.");
    }
    if (water.stored_count >= maxWaterEntriesPerDay) {
      throw new AccountInputError("You have reached the number of water entries for one day.");
    }
    const recorded_at = Timestamp.fromMillis(now);
    const entry: WaterIntakeEntry = { id: entryId, client_id: clientId, date: today, amount_ml,
      recorded_at: recorded_at.toDate().toISOString() };
    const total_ml = water.total_ml + amount_ml;
    if (requestRef) transaction.create(requestRef, { date: today });
    transaction.create(entryRef, { client_id: clientId, date: today, amount_ml, recorded_at,
      sequence: water.stored_count + 1 });
    transaction.set(water.ref, { client_id: clientId, date: today, total_ml, target_ml: target.target_ml,
      updated_at: recorded_at }, { merge: true });
    saveEngagement(db, transaction, clientId, engagement, { meals, water_ml: total_ml, target },
      { now, actor, correlationId });
    return { already_recorded: false, undone: false, entry,
      ...daySummary(today, total_ml, [...water.entries, entry], target) };
  });
}

async function findLegacyWaterRequest(transaction: Transaction, client: ReturnType<typeof waterClientRef>, entryId: string) {
  // Only day summaries from the original keyed tracker have target_source. Keep
  // it on those days so a retry can find and index an entry saved before this change.
  const days = await transaction.get(client.collection("days").where("target_source", "in", ["default", "dietitian"]).select());
  if (days.empty) return undefined;
  const entries = await transaction.getAll(...days.docs.map(day => day.ref.collection("entries").doc(entryId)));
  return entries.find(entry => entry.exists);
}

/**
 * Undoes the latest entry of the current Nepal day. The entry is kept and
 * marked, never deleted; undoing the same entry again changes nothing.
 */
export async function undoWaterIntake(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string) {
  assertOwner(actor, clientId);
  const { entry_id } = input;
  if (Object.keys(input).length !== 1 || typeof entry_id !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(entry_id)) {
    throw new AccountInputError("Choose the water entry to undo.");
  }
  return db.runTransaction(async transaction => {
    await assertCanRecord(db, transaction, actor, clientId);
    const now = Date.now();
    const { today, water, target, meals, engagement } = await readDayState(db, transaction, clientId, now);
    const stored = await transaction.get(water.ref.collection("entries").doc(entry_id));
    if (!stored.exists) {
      throw new WaterIntakeError(404, "not-found", "This entry is not one of today's. Refresh and try again.");
    }
    if (stored.get("voided_at") !== undefined) {
      return { undone_entry_id: entry_id, already_undone: true,
        ...daySummary(today, water.total_ml, water.entries, target) };
    }
    if (water.entries.at(-1)?.id !== entry_id) {
      throw new WaterIntakeError(409, "not-latest", "A newer water entry was added. Refresh and try again.");
    }
    const entries = water.entries.slice(0, -1);
    const total_ml = waterTotal(entries);
    const voided_at = Timestamp.fromMillis(now);
    transaction.update(stored.ref, { voided_at });
    transaction.set(water.ref, { client_id: clientId, date: today, total_ml, target_ml: target.target_ml,
      updated_at: voided_at }, { merge: true });
    saveEngagement(db, transaction, clientId, engagement, { meals, water_ml: total_ml, target },
      { now, actor, correlationId, undoing: true });
    new FirestoreAuditWriter(db).appendInTransaction(transaction, {
      actor, action: "water_intake.undone", outcome: "succeeded", correlationId,
      targetType: "health_record", targetId: `${clientId}/water-intake/${entry_id}`, clientId,
    });
    return { undone_entry_id: entry_id, already_undone: false, ...daySummary(today, total_ml, entries, target) };
  });
}

/**
 * The tracker: today's entries, yesterday up to the same Nepal time and the
 * last seven days. Nepal has no daylight saving, so the same local time
 * yesterday is always exactly 24 hours ago. A past `date` returns that day only.
 */
export async function readWaterIntake(db: Firestore, transaction: Transaction, actor: AuthenticatedUser,
  clientId: string, date?: string) {
  assertOwner(actor, clientId);
  const now = Date.now();
  const today = nepalCalendarDate(now);
  const requested = date ?? today;
  const water = await readWaterDay(db, transaction, clientId, requested);
  if (requested !== today) {
    const target = requested < today
      ? await readHistoricalWaterTarget(db, transaction, clientId, requested)
      : await readWaterTarget(db, transaction, clientId, requested);
    return { ...daySummary(requested, water.total_ml, water.entries, target), today, entries: water.entries };
  }
  const yesterday = shiftDate(today, -1);
  const dates = Array.from({ length: weekDays }, (_, index) => shiftDate(today, index - weekDays + 1));
  const [target, before, days] = await Promise.all([
    readWaterTarget(db, transaction, clientId, today), readWaterDay(db, transaction, clientId, yesterday),
    transaction.getAll(...dates.map(day => waterDayRef(db, clientId, day))),
  ]);
  const count = (value: unknown) => Number.isSafeInteger(value) && value as number >= 0 ? value as number : null;
  return {
    ...daySummary(today, water.total_ml, water.entries, target),
    today, time_zone: nepalTimeZone, entries: water.entries, next_target: target.next,
    yesterday: { date: yesterday, total_by_now_ml: waterTotalUntil(before.entries, now - dayMillis) },
    week: dates.map((day, index) => day === today
      ? { date: day, total_ml: water.total_ml, target_ml: target.target_ml }
      : { date: day, total_ml: day === yesterday ? before.total_ml : count(days[index]!.get("total_ml")) ?? 0, target_ml: count(days[index]!.get("target_ml")) }),
  };
}
