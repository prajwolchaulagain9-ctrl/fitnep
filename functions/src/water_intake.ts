import { FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { nepalOffsetMinutes, storedTimeMillis } from "./nepal_time";

const dayMillis = 86_400_000;
const defaultDailyTargetMl = 2000;
const maxEntryMl = 10_000;

const nepalDate = (instant: number) =>
  new Date(instant + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);

export type WaterIntakeEntry = {
  id: string;
  client_id: string;
  date: string;
  amount_ml: number;
  recorded_at: string;
};

export class WaterIntakeError extends Error {
  constructor(readonly statusCode: number, message: string) {
    super(message);
    this.name = "WaterIntakeError";
  }
}

function isValidNepalDate(value: unknown): value is string {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;
}

export function parseWaterIntakeInput(input: Record<string, unknown>): {
  date: string; amount_ml: number;
} {
  if (Object.keys(input).some(key => !["date", "amount_ml"].includes(key))) {
    throw new AccountInputError("Only date and amount_ml may be supplied.");
  }
  if (!isValidNepalDate(input.date)) {
    throw new AccountInputError("Choose a valid date (YYYY-MM-DD).");
  }
  const amount = input.amount_ml;
  if (typeof amount !== "number" || !Number.isFinite(amount) || amount < 1 || amount > maxEntryMl) {
    throw new AccountInputError("Enter a water amount between 1 and 10,000 ml.");
  }
  return { date: input.date, amount_ml: amount };
}

export async function logWaterIntake(
  db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>,
): Promise<{ entry: WaterIntakeEntry; total_ml: number; target_ml: number }> {
  if (actor.role !== "client" || actor.uid !== clientId) {
    throw new PermissionDeniedError();
  }
  const { date, amount_ml } = parseWaterIntakeInput(input);
  const now = new Date().toISOString();
  const entryId = `${clientId}:${date}`;

  return db.runTransaction(async transaction => {
    const accountSnapshot = await transaction.get(db.doc(`users/${clientId}`));
    if (!accountSnapshot.exists) throw new PermissionDeniedError();
    const account = accountFrom(clientId, accountSnapshot.data());
    if (!accountMatchesActor(account, actor)) throw new PermissionDeniedError();

    const ref = db.doc(`client_water_intake/${clientId}/days/${date}/entries/${entryId}`);
    const snapshot = await transaction.get(ref);
    const existing = snapshot.exists ? snapshot.get("amount_ml") as number : 0;

    transaction.set(ref, {
      client_id: clientId,
      date,
      amount_ml,
      recorded_at: FieldValue.serverTimestamp(),
    }, { merge: true });

    // Compute daily total from all entries for this date.
    const dayRef = db.doc(`client_water_intake/${clientId}/days/${date}`);
    const daySnapshot = await transaction.get(dayRef);
    const dayData = daySnapshot.exists ? daySnapshot.data() : {};
    const existingTotal = typeof dayData.total_ml === "number" ? dayData.total_ml : 0;
    const newTotal = existingTotal - existing + amount_ml;

    transaction.set(dayRef, {
      client_id: clientId,
      date,
      total_ml: newTotal,
      updated_at: FieldValue.serverTimestamp(),
    }, { merge: true });

    return {
      entry: {
        id: entryId,
        client_id: clientId,
        date,
        amount_ml,
        recorded_at: now,
      },
      total_ml: newTotal,
      target_ml: defaultDailyTargetMl,
    };
  });
}

export async function readWaterIntake(
  db: Firestore, actor: AuthenticatedUser, clientId: string,
  date?: string,
): Promise<{ entries: WaterIntakeEntry[]; total_ml: number; target_ml: number; date: string }> {
  if (actor.role !== "client" || actor.uid !== clientId) {
    throw new PermissionDeniedError();
  }

  const requestedDate = date ?? nepalDate(Date.now());

  return db.runTransaction(async transaction => {
    const accountSnapshot = await transaction.get(db.doc(`users/${clientId}`));
    if (!accountSnapshot.exists) throw new PermissionDeniedError();
    const account = accountFrom(clientId, accountSnapshot.data());
    if (!accountMatchesActor(account, actor)) throw new PermissionDeniedError();

    const dayRef = db.doc(`client_water_intake/${clientId}/days/${requestedDate}`);
    const daySnapshot = await transaction.get(dayRef);
    const dayData = daySnapshot.exists ? daySnapshot.data() : {};
    const total_ml = typeof dayData.total_ml === "number" ? dayData.total_ml : 0;

    const entriesRef = dayRef.collection("entries");
    const entrySnapshot = await transaction.get(entriesRef);
    const entries: WaterIntakeEntry[] = entrySnapshot.docs
      .map(doc => {
        const data = doc.data();
        return {
          id: doc.id,
          client_id: data.client_id as string,
          date: data.date as string,
          amount_ml: data.amount_ml as number,
          recorded_at: dateString(data.recorded_at),
        };
      })
      .sort((left, right) => left.recorded_at.localeCompare(right.recorded_at));

    return {
      entries,
      total_ml,
      target_ml: defaultDailyTargetMl,
      date: requestedDate,
    };
  });
}

export async function readWaterIntakeHistory(
  db: Firestore, actor: AuthenticatedUser, clientId: string,
  fromDate: string, toDate: string,
): Promise<{ date: string; total_ml: number }[]> {
  if (actor.role !== "client" && actor.role !== "dietitian" && actor.role !== "staff") {
    throw new PermissionDeniedError();
  }
  if (actor.role !== "client" && actor.uid !== clientId) {
    // Dietitian/staff must be on the current care team.
    throw new PermissionDeniedError();
  }

  if (!isValidNepalDate(fromDate) || !isValidNepalDate(toDate)) {
    throw new AccountInputError("Choose valid dates (YYYY-MM-DD).");
  }
  if (Date.parse(fromDate) > Date.parse(toDate)) {
    throw new AccountInputError("The from date must be before the to date.");
  }

  const days: { date: string; total_ml: number }[] = [];
  let current = Date.parse(fromDate);
  const end = Date.parse(toDate);
  while (current <= end) {
    const date = new Date(current).toISOString().slice(0, 10);
    const dayRef = db.doc(`client_water_intake/${clientId}/days/${date}`);
    const snapshot = await db.get(dayRef);
    if (snapshot.exists) {
      const total = snapshot.get("total_ml");
      if (typeof total === "number") days.push({ date, total_ml: total });
    }
    current += dayMillis;
  }
  return days;
}

function dateString(value: unknown): string {
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (typeof value === "string" && !Number.isNaN(Date.parse(value))) {
    return new Date(value).toISOString();
  }
  throw new WaterIntakeError(500, "Water intake time is invalid.");
}

export function waterIntakeCollectionPath(clientId: string): string {
  return `client_water_intake/${clientId}/days`;
}
