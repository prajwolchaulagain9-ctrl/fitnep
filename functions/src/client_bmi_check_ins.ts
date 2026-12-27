import { Timestamp, type DocumentSnapshot, type Firestore, type Transaction } from "firebase-admin/firestore";
import { FirestoreAuditWriter } from "./audit";
import { intakeAge, intakeBmi, IntakeAnswerError, isIntakeMeasurement } from "./client_intake_answers";
import { ClientIntakeError } from "./client_intake_service";
import { onboarding } from "./client_measurement_setup";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate, nepalOffsetMinutes } from "./nepal_time";
import { FirestorePackageService, hasVerifiedPackage } from "./package_membership_service";
import { hasValidPrivacyAcceptance } from "./privacy_policy_acceptance";
import { firstValidPublication } from "./support_chat_unlock";
import { completedWeightPeriod, weightReminderPreferences } from "./weight_reminders";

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

export const bmiCheckIns = (db: Firestore, clientId: string) =>
  db.collection(`client_intakes/${clientId}/bmi_check_ins`);

/** Called in the intake transaction after the submission version is verified. */
export async function prepareBmiCheckIn(db: Firestore, transaction: Transaction, clientId: string, recordedAt: Timestamp) {
  const schedule = await readBmiCheckInSchedule(db, clientId, transaction);
  if (!schedule) return null;
  const cycle = cycleStartDate(schedule, recordedAt);
  if (!cycle) return null;
  const ref = bmiCheckIns(db, clientId).doc(cycle);
  // A directly recorded check-in is already in measurement history.
  if ((await transaction.get(ref)).get("measured_at") instanceof Timestamp) return null;
  return (measurements: { intake_version: number; height_cm: number; weight_kg: number; bmi: number }) => {
    // A new submission replaces the cycle's reading. The intake receipt
    // handles retries of an already committed submission before this runs.
    transaction.set(ref, {
      client_id: clientId,
      plan_id: schedule.plan_id,
      cycle_start_date: cycle,
      recorded_at: recordedAt,
      ...measurements,
    });
  };
}

function checkInReading(snapshot: DocumentSnapshot, clientId: string) {
  const data = snapshot.data();
  const recordedAt = data?.measured_at ?? data?.recorded_at;
  if (!data || data.client_id !== clientId || data.cycle_start_date !== snapshot.id ||
      !(recordedAt instanceof Timestamp)) return null;
  return {
    cycle_start_date: snapshot.id,
    recorded_at: recordedAt.toDate().toISOString(),
    ...(data.intake_version === undefined ? {} : { intake_version: data.intake_version }),
    height_cm: data.height_cm,
    weight_kg: data.weight_kg,
    bmi: data.bmi,
  };
}

async function checkInProfile(db: Firestore, transaction: Transaction, clientId: string, now: Timestamp) {
  const [profile, intake] = await Promise.all([
    transaction.get(db.doc(`users/${clientId}`)), transaction.get(db.doc(`client_intakes/${clientId}`)),
  ]);
  const owner = intake.get("client_id");
  if (!intake.exists || intake.get("status") === "draft" || (owner !== undefined && owner !== clientId)) {
    throw new ClientIntakeError(409, "Submit your health intake before recording a BMI check-in.");
  }
  const birthDate = profile.get("date_of_birth") ?? intake.get("answers.date_of_birth") ??
    intake.get("health_information.date_of_birth");
  let age: number | undefined;
  if (typeof birthDate === "string") {
    try {
      age = intakeAge(birthDate, new Date(`${nepalCalendarDate(now.toMillis())}T00:00:00Z`));
    } catch (error) {
      if (!(error instanceof IntakeAnswerError)) throw error;
    }
  }
  return { profile, intake, age };
}

export async function readBmiCheckIn(db: Firestore, transaction: Transaction, clientId: string) {
  const now = Timestamp.now();
  const schedule = await readBmiCheckInSchedule(db, clientId, transaction);
  const cycle = schedule && cycleStartDate(schedule, now);
  const reading = cycle ? checkInReading(await transaction.get(bmiCheckIns(db, clientId).doc(cycle)), clientId) : null;
  const details = cycle && !reading ? await checkInProfile(db, transaction, clientId, now) : null;
  return {
    schedule, current_check_in: reading,
    ...(details ? { height_required: details.age !== undefined && details.age < 18 } : {}),
  };
}

export async function recordBmiCheckIn(
  db: Firestore, transaction: Transaction, actor: AuthenticatedUser, cycle: string,
  input: Record<string, unknown>, correlationId: string,
) {
  if (actor.role !== "client" || actor.emailVerified !== true) {
    throw new ClientIntakeError(403, "A verified client account is required.");
  }
  const { uid } = actor;
  const { weight_kg: weight, height_cm: height } = input;
  if (Object.keys(input).some(key => key !== "weight_kg" && key !== "height_cm") || !isIntakeMeasurement("weight_kg", weight)) {
    throw new ClientIntakeError(400, "Enter a weight from 1 to 500 kg.");
  }
  const now = Timestamp.now();
  const schedule = await readBmiCheckInSchedule(db, uid, transaction);
  const ref = bmiCheckIns(db, uid).doc(cycle);
  const [existing, acceptance, membership, details] = await Promise.all([
    transaction.get(ref),
    transaction.get(db.doc(`privacy_acceptances/${uid}`)),
    new FirestorePackageService(db).membershipStatusForDisplay(uid, transaction, true),
    checkInProfile(db, transaction, uid, now),
  ]);
  if (!hasValidPrivacyAcceptance(acceptance.data())) {
    throw new ClientIntakeError(403, "Accept the current privacy policy before saving a check-in.");
  }
  if (!hasVerifiedPackage(membership)) {
    throw new ClientIntakeError(409, "Your package payment must be verified before you save a check-in.");
  }
  if (details.age === undefined) {
    throw new ClientIntakeError(409, "Add your date of birth in Profile before saving a check-in.");
  }
  const isMinor = details.age < 18;
  if (isMinor && acceptance.get("guardian_consent_confirmed") !== true) {
    throw new ClientIntakeError(403, "Guardian consent is required before you save a check-in.");
  }
  if (existing.exists) {
    const saved = checkInReading(existing, uid);
    if (existing.get("measured_at") instanceof Timestamp && saved?.weight_kg === weight &&
        (existing.get("height_entered") === true ? saved.height_cm === height : height === undefined)) return;
    throw new ClientIntakeError(409, "A reading has already been recorded for this check-in.");
  }
  if (!schedule || cycle !== cycleStartDate(schedule, now)) {
    throw new ClientIntakeError(409, "This check-in is no longer available. Close and reopen it to refresh the schedule.");
  }
  let heightCm: number;
  if (isMinor) {
    if (!isIntakeMeasurement("height_cm", height)) {
      throw new ClientIntakeError(400, "Enter a height from 30 to 300 cm.");
    }
    heightCm = height;
  } else {
    if (height !== undefined) {
      throw new ClientIntakeError(409, "Close and reopen the check-in to refresh your measurement fields.");
    }
    heightCm = await savedHeight(db, transaction, uid, details);
  }
  const reminder = await transaction.get(weightReminderPreferences(db, uid));
  const period = completedWeightPeriod(reminder.get("weight_reminder_schedule"), now);
  transaction.create(ref, {
    client_id: uid, plan_id: schedule.plan_id, cycle_start_date: cycle, measured_at: now,
    height_cm: heightCm, weight_kg: weight, bmi: intakeBmi(heightCm, weight), height_entered: isMinor,
  });
  if (period) transaction.update(reminder.ref, { weight_reminder_completed_period: period });
  new FirestoreAuditWriter(db).appendInTransaction(transaction, {
    actor, action: "bmi_check_in.recorded", targetType: "health_record",
    targetId: `${uid}/bmi-check-ins/${cycle}`, clientId: uid, outcome: "succeeded", correlationId,
  });
}

async function savedHeight(db: Firestore, transaction: Transaction, clientId: string,
  { profile, intake }: { profile: DocumentSnapshot; intake: DocumentSnapshot },
) {
  const latest = (await transaction.get(bmiCheckIns(db, clientId).orderBy("measured_at", "desc").limit(1))).docs[0];
  const latestHeight = latest?.get("height_cm");
  const measuredAt = latest?.get("measured_at");
  const intakeHeight = intake.get("health_information.height_cm");
  const submittedAt = intake.get("submitted_at");
  if (latest?.get("client_id") === clientId && isIntakeMeasurement("height_cm", latestHeight) &&
      measuredAt instanceof Timestamp && (!(submittedAt instanceof Timestamp) ||
        !isIntakeMeasurement("height_cm", intakeHeight) || measuredAt.toMillis() > submittedAt.toMillis())) return latestHeight;
  if (isIntakeMeasurement("height_cm", intakeHeight)) return intakeHeight;
  const setupHeight = onboarding(profile.get("onboarding")).heightCm;
  if (setupHeight !== undefined) return setupHeight;
  throw new ClientIntakeError(409, "Save your height in Health intake before recording this check-in.");
}
