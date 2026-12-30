import { DocumentData, DocumentSnapshot, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { accountFrom, AccountInputError, accountMatchesActor } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { isScheduledMealDate } from "./client_daily_meals";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate, nepalOffsetMinutes } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { isTransactionContention } from "./support_chat";

/**
 * A client's daily step history.
 *
 * `client_activity_days/{clientId}/days/{YYYY-MM-DD}` holds one total for one
 * Nepal day. The app always sends that day's whole total, never an amount to
 * add, so sending it again cannot raise it. `client_activity_days/{clientId}`
 * holds no steps: only when the history was last deleted, and the generation
 * that days saved since then carry. A day of another generation is deleted,
 * even while its document is still waiting to be removed.
 */
export const activityDayLimits = {
  steps: 200_000,
  daysPerUpload: 31,
  daysPerRead: 90,
  /** The oldest day that can still be uploaded, counted back from today. */
  daysBack: 30,
  installationsPerDay: 5,
  /** How far a phone's clock may run ahead of the server's. */
  clockSkewMillis: 5 * 60_000,
} as const;

const dayMillis = 86_400_000;
const deletePageSize = 300;

export type ActivityReading = { steps: number; observedAt: number };
export type ActivityUpload = { installationId: string; days: (ActivityReading & { date: string })[] };
export type ActivityRange = { from: string; to: string };

/** One saved day. The total is always the winning reading of `readings`. */
export type StoredActivityDay = ActivityReading & {
  readings: ReadonlyMap<string, ActivityReading>;
  revision: number;
};

/** What clients and the care team may see of a day. `steps` is null when nothing was saved. */
export type ActivityDay = { date: string; steps: number | null; in_progress: boolean; complete: boolean };

export type ActivityUploadStatus =
  /** The reading was stored. The day's total may still come from another installation. */
  | "saved"
  /** The same reading again, or a lower total read at the same moment. */
  | "unchanged"
  /** This installation already sent a newer reading of that day. */
  | "ignored_older"
  /** The client deleted this part of their history; it is not brought back. */
  | "ignored_deleted"
  /** The day already has readings from the most installations it can hold. */
  | "ignored_limit";

/** Uploads of one client collided too often. Nothing was saved, and sending again is safe. */
export class ActivityDaysBusyError extends Error {
  readonly statusCode = 503;
  readonly code = "activity-busy";
  constructor() {
    super("Your activity is being updated. Try again in a moment.");
    this.name = "ActivityDaysBusyError";
  }
}

const headRef = (db: Firestore, clientId: string) => db.doc(`client_activity_days/${clientId}`);
const daysRef = (db: Firestore, clientId: string) => headRef(db, clientId).collection("days");

const shiftDate = (date: string, days: number) =>
  new Date(Date.parse(date) + days * dayMillis).toISOString().slice(0, 10);

/** The instant a Nepal calendar day begins: 18:15 UTC the evening before. */
export const nepalDayStart = (date: string) => Date.parse(date) - nepalOffsetMinutes * 60_000;

const validSteps = (value: unknown): value is number => typeof value === "number" &&
  Number.isSafeInteger(value) && value >= 0 && value <= activityDayLimits.steps;

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function requireOnly(input: Record<string, unknown>, allowed: readonly string[], message: string) {
  if (Object.keys(input).some(key => !allowed.includes(key))) throw new AccountInputError(message);
}

/** An ISO instant with an explicit offset, so a phone's local time is never guessed. */
function observedMillis(value: unknown): number {
  if (typeof value !== "string" || !isScheduledMealDate(value.slice(0, 10)) ||
      !/^.{10}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/.test(value)) return NaN;
  return Date.parse(value);
}

/** Checks the whole upload before anything is written: one invalid day refuses all of it. */
export function parseActivityUpload(input: Record<string, unknown>, now: number): ActivityUpload {
  requireOnly(input, ["installation_id", "days"], "Only installation_id and days may be supplied.");
  const { installation_id, days } = input;
  if (typeof installation_id !== "string" || !/^[A-Za-z0-9][A-Za-z0-9_-]{7,63}$/.test(installation_id)) {
    throw new AccountInputError("Supply a valid installation ID.");
  }
  if (!Array.isArray(days) || days.length < 1 || days.length > activityDayLimits.daysPerUpload) {
    throw new AccountInputError(`Supply 1 to ${activityDayLimits.daysPerUpload} days.`);
  }
  const today = nepalCalendarDate(now);
  const oldest = shiftDate(today, -activityDayLimits.daysBack);
  const seen = new Set<string>();
  return { installationId: installation_id, days: days.map((day: unknown) => {
    if (!isObject(day)) throw new AccountInputError("Supply a date, steps and observed_at for each day.");
    // Fixture markers such as `source` or `is_mock` are refused here too.
    requireOnly(day, ["date", "steps", "observed_at"], "Only date, steps and observed_at may be supplied for a day.");
    const { date, steps } = day;
    if (!isScheduledMealDate(date)) throw new AccountInputError("Choose valid dates (YYYY-MM-DD).");
    if (date > today) throw new AccountInputError("Dates after today cannot be saved.");
    if (date < oldest) {
      throw new AccountInputError(`Only the last ${activityDayLimits.daysBack} days and today can be saved.`);
    }
    if (seen.has(date)) throw new AccountInputError("Supply each date only once.");
    seen.add(date);
    if (!validSteps(steps)) throw new AccountInputError("Steps must be a whole number from 0 to 200,000.");
    const observedAt = observedMillis(day.observed_at);
    if (!Number.isFinite(observedAt)) {
      throw new AccountInputError("Supply observed_at as an ISO time with its UTC offset.");
    }
    if (observedAt < nepalDayStart(date)) {
      throw new AccountInputError("Steps cannot be read before their day begins in Nepal.");
    }
    if (observedAt > now + activityDayLimits.clockSkewMillis) {
      throw new AccountInputError("Check the date and time on your phone.");
    }
    // `+ 0` turns a JSON -0 into 0.
    return { date, steps: steps + 0, observedAt };
  }) };
}

/** Accepts only `from` and `to`, both Nepal dates, at most 90 days, not after today. */
export function parseActivityRange(query: Record<string, unknown>, now: number): ActivityRange {
  requireOnly(query, ["from", "to"], "Only from and to can be used to choose activity dates.");
  const { from, to } = query;
  if (!isScheduledMealDate(from) || !isScheduledMealDate(to)) {
    throw new AccountInputError("Choose valid from and to dates (YYYY-MM-DD).");
  }
  if (from > to) throw new AccountInputError("The from date must be on or before the to date.");
  if (to > nepalCalendarDate(now)) throw new AccountInputError("Dates after today cannot be chosen.");
  if ((Date.parse(to) - Date.parse(from)) / dayMillis + 1 > activityDayLimits.daysPerRead) {
    throw new AccountInputError(`Choose a range of ${activityDayLimits.daysPerRead} days or fewer.`);
  }
  return { from, to };
}

/**
 * Adds one installation's reading to a day. Each installation keeps its newest
 * reading, which may be lower than its last one: that is a correction. The
 * day's total is the highest of them and never their sum, because two phones
 * can count the same walk.
 */
export function applyActivityReading(day: StoredActivityDay | null, installationId: string,
  reading: ActivityReading): { status: ActivityUploadStatus; day: StoredActivityDay | null } {
  const previous = day?.readings.get(installationId);
  if (previous) {
    if (reading.observedAt < previous.observedAt) return { status: "ignored_older", day };
    if (reading.observedAt === previous.observedAt && reading.steps <= previous.steps) {
      return { status: "unchanged", day };
    }
  } else if (day && day.readings.size >= activityDayLimits.installationsPerDay) {
    return { status: "ignored_limit", day };
  }
  const readings = new Map(day?.readings);
  readings.set(installationId, { steps: reading.steps, observedAt: reading.observedAt });
  const best = [...readings.values()].reduce((winner, other) =>
    other.steps > winner.steps || (other.steps === winner.steps && other.observedAt > winner.observedAt)
      ? other : winner);
  return { status: "saved", day: { ...best, readings, revision: (day?.revision ?? 0) + 1 } };
}

/**
 * A day counts as complete once its total was read after the day ended. A
 * phone that last synced in the evening leaves a real but unfinished total.
 */
export function activityDayView(date: string, day: ActivityReading | null, today: string): ActivityDay {
  return {
    date,
    steps: day?.steps ?? null,
    in_progress: date === today,
    complete: day !== null && date < today && day.observedAt >= nepalDayStart(shiftDate(date, 1)),
  };
}

type HistoryState = { generation: number; deletedAt: number | null };

function historyState(data: DocumentData | undefined): HistoryState {
  return {
    generation: Number.isSafeInteger(data?.generation) ? data!.generation as number : 0,
    deletedAt: data?.deleted_at instanceof Timestamp ? data.deleted_at.toMillis() : null,
  };
}

/**
 * Deletion is permanent, but a phone still holds its own copy and will offer it
 * again. Days before the deletion stay deleted; the day of the deletion starts
 * again only from a reading made after it.
 */
export function isDeletedReading(date: string, observedAt: number, deletedAt: number | null): boolean {
  if (deletedAt === null) return false;
  const deletedOn = nepalCalendarDate(deletedAt);
  return date < deletedOn || (date === deletedOn && observedAt <= deletedAt);
}

function storedReading(value: unknown): ActivityReading | null {
  return isObject(value) && validSteps(value.steps) && value.observed_at instanceof Timestamp
    ? { steps: value.steps, observedAt: value.observed_at.toMillis() } : null;
}

/** Null for a missing, deleted or damaged day, which is then shown as not recorded. */
function storedDay(snapshot: DocumentSnapshot, clientId: string, generation: number): StoredActivityDay | null {
  const data = snapshot.data();
  const total = storedReading(data);
  if (!data || !total || data.client_id !== clientId || data.date !== snapshot.id ||
      data.generation !== generation) return null;
  const readings = new Map<string, ActivityReading>();
  for (const [id, value] of Object.entries(isObject(data.readings) ? data.readings : {})) {
    const reading = storedReading(value);
    if (reading) readings.set(id, reading);
  }
  return { ...total, readings, revision: Number.isSafeInteger(data.revision) ? data.revision as number : 0 };
}

function assertOwner(actor: AuthenticatedUser, clientId: string) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
}

async function assertActiveOwner(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, clientId: string) {
  const account = await transaction.get(db.doc(`users/${clientId}`));
  if (!accountMatchesActor(accountFrom(clientId, account.data()), actor)) throw new PermissionDeniedError();
}

const busyOnContention = (error: unknown): never => {
  if (isTransactionContention(error)) throw new ActivityDaysBusyError();
  throw error;
};

/**
 * Saves the signed-in client's own daily totals. It needs an active account
 * and the current privacy acceptance, but no sharing choice: storing the
 * history and showing it to the care team are separate decisions. The numbers
 * are what the client's app reports; the server cannot confirm their origin.
 */
export async function saveActivityDays(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string) {
  assertOwner(actor, clientId);
  const now = Date.now();
  const upload = parseActivityUpload(input, now);
  const today = nepalCalendarDate(now);
  return db.runTransaction(async transaction => {
    const [, accepted, head, ...saved] = await Promise.all([
      assertActiveOwner(db, transaction, actor, clientId),
      new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
      transaction.get(headRef(db, clientId)),
      ...upload.days.map(day => transaction.get(daysRef(db, clientId).doc(day.date))),
    ]);
    if (!accepted) throw new PermissionDeniedError();
    const { generation, deletedAt } = historyState(head.data());

    const days = upload.days.map(({ date, ...reading }, index) => {
      const current = storedDay(saved[index]!, clientId, generation);
      const { status, day } = isDeletedReading(date, reading.observedAt, deletedAt)
        ? { status: "ignored_deleted" as const, day: current }
        : applyActivityReading(current, upload.installationId, reading);
      if (status === "saved" && day) {
        transaction.set(saved[index]!.ref, {
          client_id: clientId, date, generation, steps: day.steps,
          observed_at: Timestamp.fromMillis(day.observedAt), source: "health_connect",
          readings: Object.fromEntries([...day.readings].map(([id, item]) =>
            [id, { steps: item.steps, observed_at: Timestamp.fromMillis(item.observedAt) }])),
          revision: day.revision, updated_at: Timestamp.fromMillis(now),
        });
      }
      return { ...activityDayView(date, day, today), status };
    });
    if (days.some(day => day.status === "saved")) {
      new FirestoreAuditWriter(db).appendInTransaction(transaction, {
        actor, action: "activity_days.updated", outcome: "succeeded", correlationId,
        targetType: "record_collection", targetId: `${clientId}/activity-days`, clientId,
      });
    }
    return { today, days };
  }).catch(busyOnContention);
}

/** Read only through an audited health read, which checks the account, assignment and consent. */
export async function readActivityDays(db: Firestore, transaction: Transaction, clientId: string,
  { from, to }: ActivityRange, now: number) {
  const [head, saved] = await Promise.all([
    transaction.get(headRef(db, clientId)),
    transaction.get(daysRef(db, clientId).where("date", ">=", from).where("date", "<=", to)),
  ]);
  const { generation } = historyState(head.data());
  const stored = new Map(saved.docs.map(doc => [doc.id, storedDay(doc, clientId, generation)]));
  const today = nepalCalendarDate(now);
  const days: ActivityDay[] = [];
  for (let date = from; date <= to; date = shiftDate(date, 1)) {
    days.push(activityDayView(date, stored.get(date) ?? null, today));
  }
  return { today, from, to, days };
}

/**
 * Permanently deletes the signed-in client's whole daily history. The first
 * commit starts a new generation, so every earlier day is gone for all readers
 * at once; the documents are then removed page by page. If that stops halfway,
 * deleting again removes the rest. The current privacy policy is not required,
 * here or in the hosted session check (http_app.ts). A hosted request still
 * needs an open session: a normal one, or a deletion-only one for a client who
 * has not accepted that policy.
 */
export async function deleteActivityHistory(db: Firestore, actor: AuthenticatedUser, clientId: string,
  correlationId: string): Promise<{ deleted: true; deleted_days: number }> {
  assertOwner(actor, clientId);
  try {
    await db.runTransaction(async transaction => {
      const [, head] = await Promise.all([
        assertActiveOwner(db, transaction, actor, clientId), transaction.get(headRef(db, clientId)),
      ]);
      transaction.set(head.ref, { client_id: clientId, generation: historyState(head.data()).generation + 1,
        deleted_at: Timestamp.fromMillis(Date.now()) });
      new FirestoreAuditWriter(db).appendInTransaction(transaction, {
        actor, action: "activity_days.deleted", outcome: "succeeded", correlationId,
        targetType: "record_collection", targetId: `${clientId}/activity-days`, clientId,
      });
    });
    let deleted_days = 0;
    let after: string | undefined;
    do {
      const page = await db.runTransaction(async transaction => {
        const query = daysRef(db, clientId).orderBy("__name__").limit(deletePageSize);
        const [head, found] = await Promise.all([
          transaction.get(headRef(db, clientId)), transaction.get(after === undefined ? query : query.startAfter(after)),
        ]);
        const { generation } = historyState(head.data());
        // A day saved again since the deletion belongs to the new history.
        const old = found.docs.filter(doc => doc.get("generation") !== generation);
        for (const doc of old) transaction.delete(doc.ref);
        return { removed: old.length, last: found.size === deletePageSize ? found.docs.at(-1)!.id : undefined };
      });
      deleted_days += page.removed;
      after = page.last;
    } while (after !== undefined);
    return { deleted: true, deleted_days };
  } catch (error) {
    return busyOnContention(error);
  }
}
