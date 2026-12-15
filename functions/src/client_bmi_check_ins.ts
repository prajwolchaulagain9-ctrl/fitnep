import { Timestamp, type Firestore, type Transaction } from "firebase-admin/firestore";
import { nepalOffsetMinutes } from "./nepal_time";
import { firstValidPublication } from "./support_chat_unlock";

const checkInIntervalDays = 15;
const dayMillis = 86_400_000;
const nepalOffsetMillis = nepalOffsetMinutes * 60_000;

/** The client's first verified publication anchors every 15-day BMI cycle. */
export async function readBmiCheckInSchedule(db: Firestore, clientId: string, transaction: Transaction) {
  const publication = await firstValidPublication(db, clientId, transaction, { requireRecordedTime: true });
  if (!publication) return null;

  // Shift into Nepal calendar time before counting days. The time of day of
  // the publication does not affect when the follow-up date begins.
  const planStart = new Date(publication.publishedAt.toMillis() + nepalOffsetMillis);
  const firstDue = new Date(planStart);
  firstDue.setUTCDate(firstDue.getUTCDate() + checkInIntervalDays);
  return {
    plan_id: publication.planId,
    plan_start_date: planStart.toISOString().slice(0, 10),
    first_due_date: firstDue.toISOString().slice(0, 10),
    every_days: checkInIntervalDays,
  };
}

type BmiCheckInSchedule = NonNullable<Awaited<ReturnType<typeof readBmiCheckInSchedule>>>;

function cycleStartDate(schedule: BmiCheckInSchedule, at: Timestamp): string | null {
  const firstDue = Date.parse(schedule.first_due_date);
  const interval = schedule.every_days * dayMillis;
  const cycles = Math.floor((at.toMillis() + nepalOffsetMillis - firstDue) / interval);
  return cycles < 0 ? null : new Date(firstDue + cycles * interval).toISOString().slice(0, 10);
}

const checkInRef = (db: Firestore, clientId: string, cycle: string) =>
  db.doc(`client_intakes/${clientId}/bmi_check_ins/${cycle}`);

/** Called in the intake transaction after the submission version is verified. */
export async function prepareBmiCheckIn(db: Firestore, transaction: Transaction, clientId: string, recordedAt: Timestamp) {
  const schedule = await readBmiCheckInSchedule(db, clientId, transaction);
  if (!schedule) return null;
  const cycle = cycleStartDate(schedule, recordedAt);
  if (!cycle) return null;
  return (measurements: { intake_version: number; height_cm: number; weight_kg: number; bmi: number }) => {
    // A new submission replaces the cycle's reading. The intake receipt
    // handles retries of an already committed submission before this runs.
    transaction.set(checkInRef(db, clientId, cycle), {
      client_id: clientId,
      plan_id: schedule.plan_id,
      cycle_start_date: cycle,
      recorded_at: recordedAt,
      ...measurements,
    });
  };
}

export async function readCurrentBmiCheckIn(
  db: Firestore, transaction: Transaction, clientId: string, schedule: BmiCheckInSchedule,
) {
  const cycle = cycleStartDate(schedule, Timestamp.now());
  if (!cycle) return null;
  const data = (await transaction.get(checkInRef(db, clientId, cycle))).data();
  if (!data || data.client_id !== clientId || data.cycle_start_date !== cycle ||
      !(data.recorded_at instanceof Timestamp)) return null;
  return {
    cycle_start_date: cycle,
    recorded_at: data.recorded_at.toDate().toISOString(),
    intake_version: data.intake_version,
    height_cm: data.height_cm,
    weight_kg: data.weight_kg,
    bmi: data.bmi,
  };
}
