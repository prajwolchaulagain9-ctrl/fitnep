import { FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import { hasExplicitUtcOffset, nepalOffsetMinutes } from "./nepal_time";

const dayMillis = 86_400_000;
const nepalOffsetMillis = nepalOffsetMinutes * 60_000;

export const weightReminderPreferences = (db: Firestore, uid: string) =>
  db.doc(`users/${uid}/preferences/notifications`);

export function readWeightReminderSchedule(input: Record<string, unknown>) {
  const { every_days, first_due_at } = input;
  const dueMillis = typeof first_due_at === "string" && hasExplicitUtcOffset(first_due_at)
    ? Date.parse(first_due_at) : NaN;
  if (Object.keys(input).length !== 2 || typeof every_days !== "number" || !validInterval(every_days) ||
      !Number.isFinite(dueMillis) || dueMillis <= Date.now() || dueMillis >= Date.UTC(2101, 0, 1)) {
    throw new AccountInputError("Choose a future weight reminder time and an interval of 1 to 365 days.");
  }
  return { every_days, first_due_at: Timestamp.fromMillis(dueMillis) };
}

function validInterval(days: number) {
  return Number.isInteger(days) && days >= 1 && days <= 365;
}

export function completedWeightPeriod(schedule: unknown, submittedAt: Timestamp): Timestamp | null {
  const { every_days, first_due_at } = (schedule ?? {}) as { every_days?: number; first_due_at?: Timestamp };
  if (!(first_due_at instanceof Timestamp) || every_days === undefined || !validInterval(every_days)) return null;
  const firstDay = Math.floor((first_due_at.toMillis() + nepalOffsetMillis) / dayMillis);
  const submittedDay = Math.floor((submittedAt.toMillis() + nepalOffsetMillis) / dayMillis);
  if (submittedDay < firstDay) return null;
  const periodDay = firstDay + Math.floor((submittedDay - firstDay) / every_days) * every_days;
  return Timestamp.fromMillis(periodDay * dayMillis - nepalOffsetMillis);
}

export async function saveWeightReminderSchedule(db: Firestore, transaction: Transaction, uid: string,
  schedule: ReturnType<typeof readWeightReminderSchedule>) {
  const intake = await transaction.get(db.doc(`client_intakes/${uid}`));
  const weight = intake.get("health_information.weight_kg");
  const submittedAt = intake.get("submitted_at");
  const completed = intake.get("client_id") === uid && intake.get("status") !== "draft" &&
    Number.isFinite(weight) && weight >= 1 && weight <= 500 && submittedAt instanceof Timestamp
    ? completedWeightPeriod(schedule, submittedAt) : null;
  transaction.set(weightReminderPreferences(db, uid), {
    weight_reminder_schedule: schedule,
    weight_reminder_completed_period: completed ?? FieldValue.delete(),
  }, { merge: true });
}
