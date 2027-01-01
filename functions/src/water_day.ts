import { DocumentReference, Firestore, Transaction } from "firebase-admin/firestore";

import { nepalCalendarDate, storedTimeMillis } from "./nepal_time";

export type WaterIntakeEntry = {
  id: string;
  client_id: string;
  date: string;
  amount_ml: number;
  recorded_at: string;
};

export type WaterDay = {
  ref: DocumentReference;
  /** Entries that count, oldest first. */
  entries: WaterIntakeEntry[];
  total_ml: number;
  /** Every stored entry, undone ones included. */
  stored_count: number;
};

export const waterClientRef = (db: Firestore, clientId: string) =>
  db.doc(`client_water_intake/${clientId}`);

export const waterDayRef = (db: Firestore, clientId: string, date: string) =>
  waterClientRef(db, clientId).collection("days").doc(date);

/**
 * One day's water, added up from its entries and never from a stored counter.
 * An entry counts only when it was not undone and the server recorded it on
 * that same Nepal day: earlier app versions could choose the date themselves.
 */
export async function readWaterDay(db: Firestore, transaction: Transaction, clientId: string, date: string):
Promise<WaterDay> {
  const ref = waterDayRef(db, clientId, date);
  const stored = await transaction.get(ref.collection("entries"));
  const entries = stored.docs.flatMap(entry => {
    const data = entry.data();
    const recorded = storedTimeMillis(data.recorded_at);
    if (data.voided_at !== undefined || !Number.isSafeInteger(data.amount_ml) || data.amount_ml < 1 ||
        !Number.isFinite(recorded) || nepalCalendarDate(recorded) !== date) return [];
    return [{ order: typeof data.sequence === "number" ? data.sequence as number : 0, recorded,
      entry: { id: entry.id, client_id: clientId, date, amount_ml: data.amount_ml as number,
        recorded_at: new Date(recorded).toISOString() } }];
  }).sort((left, right) => left.recorded - right.recorded || left.order - right.order).map(({ entry }) => entry);
  return { ref, entries, total_ml: waterTotal(entries), stored_count: stored.size };
}

export const waterTotal = (entries: readonly WaterIntakeEntry[]) =>
  entries.reduce((total, entry) => total + entry.amount_ml, 0);

/** Water recorded up to and including an instant. */
export const waterTotalUntil = (entries: readonly WaterIntakeEntry[], instant: number) =>
  waterTotal(entries.filter(entry => Date.parse(entry.recorded_at) <= instant));
