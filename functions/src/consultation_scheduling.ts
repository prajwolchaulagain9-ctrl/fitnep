import { FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { intakeIsComplete, recordedIntakeStatus } from "./client_intake_service";
import { AuthenticatedUser } from "./domain";
import { hasExplicitUtcOffset, storedTimeMillis } from "./nepal_time";
import { FirestorePackageService, hasVerifiedPackage } from "./package_membership_service";

export const consultationModes = ["video", "phone", "in_person"] as const;
export type ConsultationMode = typeof consultationModes[number];

export const consultationStatuses = ["scheduled", "completed", "cancelled"] as const;
export type ConsultationStatus = typeof consultationStatuses[number];

/** Consultation scheduling is operational data, not a clinical record. */
export interface ConsultationRecord {
  id: string;
  client_id: string;
  /** Only populated for care-team agenda views. */
  client_name?: string | null;
  dietitian_id: string | null;
  dietitian_name: string | null;
  scheduled_at: string;
  duration_minutes: number;
  mode: ConsultationMode;
  location: string | null;
  notes: string | null;
  status: ConsultationStatus;
  created_by: string;
  created_at: string;
  updated_at: string;
  cancelled_at: string | null;
  completed_at: string | null;
  completed_by: string | null;
}

export class ConsultationError extends Error {
  constructor(readonly statusCode: number, message: string) {
    super(message);
    this.name = "ConsultationError";
  }
}

export interface ConsultationInput {
  scheduledAt: Date;
  durationMinutes: number;
  mode: ConsultationMode;
  location: string | null;
  notes: string | null;
}

const allowedFields = ["scheduled_at", "duration_minutes", "mode", "location", "notes"] as const;

/**
 * Validates the scheduling payload without touching storage so the rules stay
 * testable. `now` is injectable for a deterministic clock in tests.
 */
export function parseConsultationInput(
  input: Record<string, unknown>, now: Date = new Date(),
): ConsultationInput {
  if (Object.keys(input).some(key => !(allowedFields as readonly string[]).includes(key))) {
    throw new AccountInputError("Only the consultation time, duration, mode, location and notes may be supplied.");
  }
  if (typeof input.scheduled_at !== "string") {
    throw new AccountInputError("Choose a consultation date and time.");
  }
  // A naive date-time would be interpreted in the server's zone, shifting the
  // appointment. Require an explicit offset so the instant is unambiguous.
  if (!hasExplicitUtcOffset(input.scheduled_at)) {
    throw new AccountInputError("Choose a consultation date and time with a timezone offset.");
  }
  const scheduledAt = new Date(input.scheduled_at);
  if (Number.isNaN(scheduledAt.getTime())) {
    throw new AccountInputError("Choose a valid consultation date and time.");
  }
  if (scheduledAt.getTime() < now.getTime() - 60_000) {
    throw new AccountInputError("Choose a consultation date and time in the future.");
  }
  if (scheduledAt.getTime() > now.getTime() + 366 * 24 * 60 * 60 * 1000) {
    throw new AccountInputError("Choose a consultation within the next year.");
  }
  const durationMinutes = input.duration_minutes ?? 30;
  if (!Number.isSafeInteger(durationMinutes) || (durationMinutes as number) < 15 ||
      (durationMinutes as number) > 180) {
    throw new AccountInputError("Choose a consultation length between 15 and 180 minutes.");
  }
  const mode = input.mode ?? "video";
  if (typeof mode !== "string" || !consultationModes.includes(mode as ConsultationMode)) {
    throw new AccountInputError("Choose a video, phone or in-person consultation.");
  }
  const location = optionalText(input.location, 200, "location");
  if (mode === "in_person" && location === null) {
    throw new AccountInputError("Enter the in-person consultation location.");
  }
  const notes = optionalText(input.notes, 1000, "notes");
  return {
    scheduledAt,
    durationMinutes: durationMinutes as number,
    mode: mode as ConsultationMode,
    location,
    notes,
  };
}

function optionalText(value: unknown, maximum: number, field: string, multiline = false): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== "string") throw new AccountInputError(`Enter valid consultation ${field}.`);
  const trimmed = value.trim();
  if (trimmed.length === 0) return null;
  if (trimmed.length > maximum) {
    throw new AccountInputError(`Consultation ${field} is too long.`);
  }
  const invalidCharacters = multiline ? /[\u0000-\u0009\u000b\u000c\u000e-\u001f\u007f]/ : /[\u0000-\u001f\u007f]/;
  if (invalidCharacters.test(trimmed)) {
    throw new AccountInputError(`Consultation ${field} contains invalid characters.`);
  }
  return trimmed;
}

/**
 * Reads consultations for one client. Sorting happens in memory so the query
 * only needs the automatic single-field index (no composite index to deploy).
 */
export async function listConsultations(
  db: Firestore, clientId: string, transaction?: Transaction,
): Promise<ConsultationRecord[]> {
  const query = db.collection("consultations").where("client_id", "==", clientId).limit(50);
  const snapshot = transaction ? await transaction.get(query) : await query.get();
  const records = snapshot.docs
    .map(doc => consultationFrom(doc.id, doc.data()))
    .sort((left, right) => right.scheduled_at.localeCompare(left.scheduled_at));
  return attachDietitianNames(db, records, transaction);
}

/** Adds the assigned dietitian's display name without leaking account records. */
async function attachDietitianNames(
  db: Firestore, records: ConsultationRecord[], transaction?: Transaction,
): Promise<ConsultationRecord[]> {
  const ids = [...new Set(records.flatMap(record => record.dietitian_id ? [record.dietitian_id] : []))];
  const names = new Map<string, string>();
  await Promise.all(ids.map(async id => {
    const reference = db.collection("users").doc(id);
    const snapshot = transaction ? await transaction.get(reference) : await reference.get();
    const name = snapshot.get("full_name");
    if (typeof name === "string" && name.trim().length > 0) names.set(id, name.trim());
  }));
  return records.map(record => ({
    ...record,
    dietitian_name: record.dietitian_id ? names.get(record.dietitian_id) ?? null : null,
  }));
}

async function dietitianNameFor(
  db: Firestore, dietitianId: string | null, transaction?: Transaction,
): Promise<string | null> {
  if (!dietitianId) return null;
  const reference = db.collection("users").doc(dietitianId);
  const snapshot = transaction ? await transaction.get(reference) : await reference.get();
  const name = snapshot.get("full_name");
  return typeof name === "string" && name.trim().length > 0 ? name.trim() : null;
}

/**
 * Reads one consultation for the client who owns it, the assigned dietitian or
 * an admin. Clients can never read another client's appointment.
 */
/**
 * Every consultation for the clients currently assigned to the acting
 * dietitian. A previous dietitian or a dietitian who lost the assignment never
 * sees the client's agenda, matching the single-record scoping rules. Nothing
 * is left out: Home counts today's consultations from this list.
 */
export async function listDietitianConsultations(
  db: Firestore, actor: AuthenticatedUser,
): Promise<ConsultationRecord[]> {
  if (actor.role !== "dietitian") {
    throw new PermissionDeniedError("Only a dietitian can view a consultation agenda.");
  }
  const assignments = await db.collection("client_assignments")
    .where("active", "==", true).where("dietitian_id", "==", actor.uid).select().get();
  const clients = new Map<string, string | null>();
  for (let index = 0; index < assignments.docs.length; index += 20) {
    await Promise.all(assignments.docs.slice(index, index + 20).map(async doc => {
      const assignment = await getCurrentAssignment(db, doc.id);
      if (assignment?.team.dietitianId !== actor.uid) return;
      const name = assignment.client.full_name.trim();
      clients.set(doc.id, name.length > 0 ? name : null);
    }));
  }
  const clientIds = [...clients.keys()];
  const records: ConsultationRecord[] = [];
  // Firestore allows at most ten values in an `in` filter.
  for (let index = 0; index < clientIds.length; index += 10) {
    const snapshot = await db.collection("consultations")
      .where("client_id", "in", clientIds.slice(index, index + 10)).get();
    records.push(...snapshot.docs.map(doc => consultationFrom(doc.id, doc.data())));
  }
  const named = await attachDietitianNames(db, records);
  return named
    .map(record => ({ ...record, client_name: clients.get(record.client_id) ?? null }))
    .sort((left, right) => right.scheduled_at.localeCompare(left.scheduled_at));
}

export async function getConsultation(
  db: Firestore, actor: AuthenticatedUser, consultationId: string,
): Promise<ConsultationRecord> {
  return db.runTransaction(async transaction => {
    const reference = db.collection("consultations").doc(consultationId);
    const snapshot = await transaction.get(reference);
    if (!snapshot.exists) throw new ConsultationError(404, "Consultation not found.");
    const current = consultationFrom(snapshot.id, snapshot.data()!);
    if (actor.role === "client") {
      if (current.client_id !== actor.uid) {
        throw new PermissionDeniedError("The consultation is outside this account.");
      }
    } else if (actor.role === "dietitian") {
      const assignment = await getCurrentAssignment(db, current.client_id, transaction);
      if (assignment?.team.dietitianId !== actor.uid) {
        throw new PermissionDeniedError("The consultation is outside the current assignment.");
      }
    } else if (actor.role !== "admin") {
      throw new PermissionDeniedError("This account cannot view consultations.");
    }
    return {
      ...current,
      dietitian_name: await dietitianNameFor(db, current.dietitian_id, transaction),
    };
  });
}

export async function consultationProgress(
  db: Firestore, clientId: string, firstSubmittedAt: number, transaction: Transaction,
): Promise<{ status: ConsultationStatus | null; completedAt: number | null; completedStored: unknown }> {
  const records = db.collection("consultations").where("client_id", "==", clientId);
  const completed = records.where("status", "==", "completed")
    .select("completed_at", "completed_by", "scheduled_at");
  const snapshot = await transaction.get(completed);
  let completedAt = Infinity;
  // The stored value of that earliest completion, unrounded (Support Chat history compares it exactly).
  let completedStored: unknown = null;
  const now = Date.now();
  for (const doc of snapshot.docs) {
    const at = storedTimeMillis(doc.get("completed_at"));
    const by = doc.get("completed_by");
    if (typeof by === "string" && by.trim() && firstSubmittedAt <= at && at <= now &&
        storedTimeMillis(doc.get("scheduled_at")) <= at) {
      const stored = doc.get("completed_at");
      if (at < completedAt || (at === completedAt && stored instanceof Timestamp &&
          completedStored instanceof Timestamp && stored.valueOf() < completedStored.valueOf())) {
        completedStored = stored;
      }
      completedAt = Math.min(completedAt, at);
    }
  }
  if (Number.isFinite(completedAt)) return { status: "completed", completedAt, completedStored };
  const scheduled = records.where("status", "==", "scheduled").select().limit(1);
  const pending = await transaction.get(scheduled);
  return { status: pending.empty ? null : "scheduled", completedAt: null, completedStored: null };
}

export async function scheduleConsultation(
  db: Firestore, actor: AuthenticatedUser, clientId: string, input: Record<string, unknown>,
): Promise<ConsultationRecord> {
  const parsed = parseConsultationInput(input);
  const recordedAt = new Date().toISOString();
  if (actor.role !== "admin" && actor.role !== "dietitian") {
    throw new PermissionDeniedError("Only the care team can schedule a consultation.");
  }
  return db.runTransaction(async transaction => {
    const [clientSnapshot, actorSnapshot] = await Promise.all([
      transaction.get(db.collection("users").doc(clientId)),
      transaction.get(db.collection("users").doc(actor.uid)),
    ]);
    if (!accountMatchesActor(accountFrom(actor.uid, actorSnapshot.data()), actor)) throw new PermissionDeniedError();
    if (!clientSnapshot.exists) throw new ConsultationError(404, "Client account not found.");
    const client = accountFrom(clientId, clientSnapshot.data());
    if (client.role !== "client" || client.account_status !== "active") {
      throw new ConsultationError(404, "Active client account not found.");
    }
    const assignment = await getCurrentAssignment(db, clientId, transaction);
    if (actor.role === "dietitian" && assignment?.team.dietitianId !== actor.uid) {
      throw new PermissionDeniedError("The client is outside the current assignment.");
    }
    await requireSubmittedIntake(db, clientId, transaction);
    const existing = await listConsultations(db, clientId, transaction);
    const clash = existing.find(item => item.status === "scheduled" &&
      Math.abs(Date.parse(item.scheduled_at) - parsed.scheduledAt.getTime()) < 60_000);
    if (clash) throw new ConsultationError(409, "The client already has a consultation at that time.");
    const reference = db.collection("consultations").doc();
    const data = {
      client_id: clientId,
      dietitian_id: assignment?.team.dietitianId ?? null,
      scheduled_at: Timestamp.fromDate(parsed.scheduledAt),
      duration_minutes: parsed.durationMinutes,
      mode: parsed.mode,
      location: parsed.location,
      notes: parsed.notes,
      status: "scheduled" as const,
      created_by: actor.uid,
      created_at: FieldValue.serverTimestamp(),
      updated_at: FieldValue.serverTimestamp(),
    };
    const dietitianName = await dietitianNameFor(db, data.dietitian_id, transaction);
    transaction.create(reference, data);
    return {
      id: reference.id,
      client_id: clientId,
      dietitian_id: data.dietitian_id,
      dietitian_name: dietitianName,
      scheduled_at: parsed.scheduledAt.toISOString(),
      duration_minutes: parsed.durationMinutes,
      mode: parsed.mode,
      location: parsed.location,
      notes: parsed.notes,
      status: "scheduled",
      created_by: actor.uid,
      created_at: recordedAt,
      updated_at: recordedAt,
      cancelled_at: null,
      completed_at: null,
      completed_by: null,
    };
  });
}

/**
 * A consultation can only be scheduled once the client has submitted their
 * intake form. Drafts and clients without a submitted intake are rejected.
 * The check runs inside the scheduling transaction.
 */
async function requireSubmittedIntake(
  db: Firestore, clientId: string, transaction: Transaction,
): Promise<void> {
  const snapshot = await transaction.get(db.doc(`client_intakes/${clientId}`));
  if (!intakeIsComplete(recordedIntakeStatus(clientId, snapshot.data()))) {
    throw new ConsultationError(409, "The client has not submitted their intake.");
  }
  if (!hasVerifiedPackage(await new FirestorePackageService(db).membershipStatusForDisplay(clientId, transaction, true))) {
    throw new ConsultationError(409, "The client's package payment must be verified first.");
  }
}

/**
 * A consultation can only be completed once its start time has arrived. The
 * scheduling rules always create future appointments, so an early completion
 * would close a session that has not happened yet. `now` is injectable for a
 * deterministic clock in tests.
 */
export function consultationHasStarted(
  record: Pick<ConsultationRecord, "scheduled_at">, now: Date = new Date(),
): boolean {
  return Date.parse(record.scheduled_at) <= now.getTime();
}

export async function updateConsultation(
  db: Firestore, actor: AuthenticatedUser, consultationId: string,
  input: Record<string, unknown>,
): Promise<ConsultationRecord> {
  if (actor.role !== "admin" && actor.role !== "dietitian") {
    throw new PermissionDeniedError("Only the care team can change a consultation.");
  }
  const cancelling = input.status === "cancelled";
  const completing = input.status === "completed";
  if (cancelling && Object.keys(input).some(key => key !== "status")) {
    throw new AccountInputError("Cancel the consultation without other changes.");
  }
  if (completing && actor.role !== "dietitian") {
    throw new PermissionDeniedError("Only the assigned dietitian can complete a consultation.");
  }
  if (completing && Object.keys(input).some(key => key !== "status" && key !== "notes")) {
    throw new AccountInputError("Complete the consultation with only status and optional notes.");
  }
  const completionNotes = completing && Object.hasOwn(input, "notes")
    ? optionalText(input.notes, 1000, "notes", true)
    : undefined;
  return db.runTransaction(async transaction => {
    const reference = db.collection("consultations").doc(consultationId);
    const [snapshot, actorSnapshot] = await Promise.all([
      transaction.get(reference),
      transaction.get(db.collection("users").doc(actor.uid)),
    ]);
    if (!accountMatchesActor(accountFrom(actor.uid, actorSnapshot.data()), actor)) throw new PermissionDeniedError();
    if (!snapshot.exists) throw new ConsultationError(404, "Consultation not found.");
    const clientId = requiredId(snapshot.get("client_id"), "client_id");
    const assignment = await getCurrentAssignment(db, clientId, transaction);
    if (actor.role === "dietitian" && assignment?.team.dietitianId !== actor.uid) {
      throw new PermissionDeniedError("The client is outside the current assignment.");
    }
    if (snapshot.get("status") !== "scheduled") {
      throw new ConsultationError(409, "Only a scheduled consultation can be changed.");
    }
    const current = consultationFrom(snapshot.id, snapshot.data()!);
    if (completing) {
      if (!consultationHasStarted(current)) {
        throw new ConsultationError(409, "A future consultation cannot be completed.");
      }
      await requireSubmittedIntake(db, current.client_id, transaction);
      const recordedAt = new Date().toISOString();
      const notes = completionNotes === undefined ? current.notes : completionNotes;
      transaction.update(reference, {
        status: "completed",
        completed_at: FieldValue.serverTimestamp(),
        completed_by: actor.uid,
        notes,
        updated_at: FieldValue.serverTimestamp(),
      });
      return {
        ...current, status: "completed", completed_at: recordedAt, completed_by: actor.uid,
        notes, updated_at: recordedAt,
      };
    }
    if (cancelling) {
      transaction.update(reference, {
        status: "cancelled",
        cancelled_at: FieldValue.serverTimestamp(),
        updated_at: FieldValue.serverTimestamp(),
      });
      return { ...current, status: "cancelled", cancelled_at: new Date().toISOString() };
    }
    const parsed = parseConsultationInput(input);
    await requireSubmittedIntake(db, current.client_id, transaction);
    const clash = (await listConsultations(db, current.client_id, transaction)).find(item =>
      item.id !== current.id && item.status === "scheduled" &&
      Math.abs(Date.parse(item.scheduled_at) - parsed.scheduledAt.getTime()) < 60_000);
    if (clash) throw new ConsultationError(409, "The client already has a consultation at that time.");
    const dietitianId = assignment?.team.dietitianId ?? current.dietitian_id;
    const dietitianName = await dietitianNameFor(db, dietitianId, transaction);
    transaction.update(reference, {
      scheduled_at: Timestamp.fromDate(parsed.scheduledAt),
      duration_minutes: parsed.durationMinutes,
      mode: parsed.mode,
      location: parsed.location,
      notes: parsed.notes,
      dietitian_id: dietitianId,
      updated_at: FieldValue.serverTimestamp(),
    });
    return {
      ...current,
      dietitian_id: dietitianId,
      dietitian_name: dietitianName,
      scheduled_at: parsed.scheduledAt.toISOString(),
      duration_minutes: parsed.durationMinutes,
      mode: parsed.mode,
      location: parsed.location,
      notes: parsed.notes,
    };
  });
}

export function consultationFrom(id: string, data: Record<string, unknown>): ConsultationRecord {
  const scheduledAt = data.scheduled_at;
  const createdAt = data.created_at;
  const updatedAt = data.updated_at;
  const cancelledAt = data.cancelled_at;
  const completedAt = data.completed_at;
  return {
    id,
    client_id: requiredId(data.client_id, "client_id"),
    dietitian_id: typeof data.dietitian_id === "string" ? data.dietitian_id : null,
    dietitian_name: null,
    scheduled_at: dateString(scheduledAt),
    duration_minutes: typeof data.duration_minutes === "number" ? data.duration_minutes : 30,
    mode: consultationModes.includes(data.mode as ConsultationMode)
      ? data.mode as ConsultationMode : "video",
    location: typeof data.location === "string" ? data.location : null,
    notes: typeof data.notes === "string" ? data.notes : null,
    status: consultationStatuses.includes(data.status as ConsultationStatus)
      ? data.status as ConsultationStatus : "scheduled",
    created_by: requiredId(data.created_by, "created_by"),
    created_at: dateString(createdAt),
    updated_at: dateString(updatedAt),
    cancelled_at: cancelledAt === undefined || cancelledAt === null ? null : dateString(cancelledAt),
    completed_at: completedAt === undefined || completedAt === null ? null : dateString(completedAt),
    completed_by: typeof data.completed_by === "string" && data.completed_by.length > 0
      ? data.completed_by : null,
  };
}

function requiredId(value: unknown, field: string): string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new ConsultationError(500, `Consultation ${field} is invalid.`);
  }
  return value;
}

function dateString(value: unknown): string {
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (typeof value === "string" && !Number.isNaN(Date.parse(value))) {
    return new Date(value).toISOString();
  }
  if (value instanceof Date && !Number.isNaN(value.getTime())) return value.toISOString();
  throw new ConsultationError(500, "Consultation time is invalid.");
}
