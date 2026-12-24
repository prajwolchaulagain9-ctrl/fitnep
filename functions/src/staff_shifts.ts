import { createHash } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, identifier } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { hasPermission, PermissionDeniedError } from "./authorization_policy";
import { isScheduledMealDate as isCalendarDate } from "./client_daily_meals";
import { AuthenticatedUser } from "./domain";
import { parseRequestId } from "./meal_library";
import { addCalendarDays, attendanceRef, heldExceptionWindows, lockStaffSchedule, shiftAttendanceId, TimeWindow,
  windowsOverlap } from "./staff_schedule_guards";

// Staff shift schedule (US56 Phase 1). Admins create, edit and cancel shifts;
// staff can only read the team's names and times, and nobody else sees it. A shift grants no access to any client:
// client records still need the current care team and the client's consent.
//
// `staff_shifts/{shiftId}` is one person's shift. `date` is the Nepal calendar
// date on which it starts, so a night shift belongs to the evening it begins.
// `staff_shift_slots/{date}_{type}_{staffId}` points at the scheduled shift that
// holds that slot, so the same person can never have the same shift twice.
// Cancelled shifts keep their document and give up their slot.
//
// Attendance (US56 Task 3A) builds on this: shifts never overlap each other or an
// attendance exception, a second shift on the same date needs the admin's explicit
// confirmation, and a shift someone has checked in to can no longer change.

/** Official shift times (Nepal time). Nepal has no daylight-saving changes. */
export const shiftSchedule = {
  morning: { start: "07:00", hours: 8 },
  evening: { start: "15:00", hours: 7 },
  night: { start: "22:00", hours: 8 },
} as const;
export type ShiftType = keyof typeof shiftSchedule;

export const maxShiftRangeDays = 31;
const dayMillis = 86_400_000;

export class StaffShiftError extends Error {
  constructor(readonly statusCode: 404 | 409, readonly code: string, message: string) {
    super(message);
    this.name = "StaffShiftError";
  }
}

export const staffShiftErrors = {
  notFound: () => new StaffShiftError(404, "shift-not-found", "Shift not found."),
  duplicate: () => new StaffShiftError(409, "shift-duplicate",
    "This staff member already has this shift on that date."),
  changed: () => new StaffShiftError(409, "shift-changed", "This shift changed. Refresh before continuing."),
  cancelled: () => new StaffShiftError(409, "shift-cancelled", "This shift was removed. Refresh the schedule."),
  started: () => new StaffShiftError(409, "shift-started",
    "This shift has already started, so it can no longer be changed or removed."),
  ended: () => new StaffShiftError(409, "shift-ended", "This shift is already over. Choose a later shift."),
  requestConflict: () => new StaffShiftError(409, "request-conflict",
    "This request already saved a different shift. Refresh the schedule."),
  secondShift: () => new StaffShiftError(409, "second-shift-confirmation",
    "This staff member already has a shift on that date. Confirm the second shift to continue."),
  overlap: () => new StaffShiftError(409, "shift-overlap",
    "This shift overlaps another shift or attendance exception for this staff member."),
  attendanceStarted: () => new StaffShiftError(409, "attendance-started",
    "This staff member has checked in to this shift, so it can no longer be changed or removed."),
};

export interface ShiftInput { staffId: string; date: string; shiftType: ShiftType; }

const shifts = (db: Firestore) => db.collection("staff_shifts");
const shiftTypes = Object.keys(shiftSchedule) as ShiftType[];
const slotRef = (db: Firestore, shift: ShiftInput) =>
  db.collection("staff_shift_slots").doc(`${shift.date}_${shift.shiftType}_${shift.staffId}`);

/** The exact start and end of a shift that starts on a Nepal calendar date. */
export function shiftWindow(date: string, shiftType: ShiftType): { startsAt: Date; endsAt: Date } {
  const { start, hours } = shiftSchedule[shiftType];
  const startsAt = new Date(`${date}T${start}:00+05:45`);
  return { startsAt, endsAt: new Date(startsAt.getTime() + hours * 3_600_000) };
}

function requireKeys(input: Record<string, unknown>, allowed: readonly string[]): void {
  if (Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError("The shift includes an unsupported field.");
  }
}

function parseShiftDate(value: unknown): string {
  if (!isCalendarDate(value)) throw new AccountInputError("Choose a valid shift date.");
  return value;
}

export function parseShiftInput(input: Record<string, unknown>): ShiftInput {
  const { staff_id: staffId, shift_type: shiftType } = input;
  if (typeof staffId !== "string" || !staffId) throw new AccountInputError("Choose a staff member.");
  if (typeof shiftType !== "string" || !Object.hasOwn(shiftSchedule, shiftType)) {
    throw new AccountInputError("Choose the morning, evening or night shift.");
  }
  return { staffId: identifier(staffId), date: parseShiftDate(input.date), shiftType: shiftType as ShiftType };
}

function parseShiftRevision(value: unknown): number {
  if (!Number.isSafeInteger(value) || (value as number) < 1) {
    throw new AccountInputError("Refresh the schedule before changing this shift.");
  }
  return value as number;
}

export function parseShiftRange(query: Record<string, unknown>): { from: string; to: string } {
  const from = parseShiftDate(query.from);
  const to = parseShiftDate(query.to);
  const days = (Date.parse(to) - Date.parse(from)) / dayMillis + 1;
  if (days < 1) throw new AccountInputError("The start date must come before or equal the end date.");
  if (days > maxShiftRangeDays) throw new AccountInputError(`Choose at most ${maxShiftRangeDays} days.`);
  return { from, to };
}

/**
 * The API shape. `can_change` uses the server's clock, never the device's, and
 * is false once the staff member has checked in (`attendanceStarted`).
 */
export function publicShift(
  id: string, data: DocumentData, now: Timestamp, staff: { name: string; active: boolean }, attendanceStarted = false,
) {
  const time = (value: unknown) => value instanceof Timestamp ? value.toDate().toISOString() : null;
  return {
    id, staff_id: data.staff_id as string, staff_name: staff.name, staff_active: staff.active,
    date: data.date as string, shift_type: data.shift_type as ShiftType,
    starts_at: time(data.starts_at), ends_at: time(data.ends_at),
    status: data.status as "scheduled" | "cancelled", revision: data.revision as number,
    can_change: data.status === "scheduled" && data.starts_at.toMillis() > now.toMillis() && !attendanceStarted,
    created_at: time(data.created_at), updated_at: time(data.updated_at),
  };
}

/** Rereads the admin's account, so a role change or deactivation applies at once. */
async function requireShiftManager(db: Firestore, actor: AuthenticatedUser, transaction: Transaction) {
  const snapshot = await transaction.get(db.collection("users").doc(actor.uid));
  const account = accountFrom(actor.uid, snapshot.data());
  if (!accountMatchesActor(account, actor) || !hasPermission(account.role, "manage_staff_shifts")) {
    throw new PermissionDeniedError();
  }
  return { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
}

async function requireActiveStaff(db: Firestore, staffId: string, transaction: Transaction): Promise<void> {
  const data = (await transaction.get(db.collection("users").doc(staffId))).data();
  if (data?.role !== "staff" || data.account_status !== "active") {
    throw new AccountInputError("Choose an active staff account.");
  }
}

function auditShift(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, correlationId: string,
  action: "staff_shift.created" | "staff_shift.updated" | "staff_shift.cancelled",
  shiftId: string, revision: number, staffIds: readonly string[], secondShift = false) {
  new FirestoreAuditWriter(db).appendInTransaction(transaction, {
    actor, action, targetType: "staff_shift", targetId: shiftId, revision, recordIds: [...new Set(staffIds)],
    outcome: "succeeded", correlationId, ...(secondShift ? { status: "second_shift_confirmed" } : {}),
  });
}

function shiftFields(shift: ShiftInput) {
  const { startsAt, endsAt } = shiftWindow(shift.date, shift.shiftType);
  return { staff_id: shift.staffId, date: shift.date, shift_type: shift.shiftType,
    starts_at: Timestamp.fromDate(startsAt), ends_at: Timestamp.fromDate(endsAt) };
}

export async function staffNames(db: Firestore, staffIds: readonly string[]) {
  const ids = [...new Set(staffIds)];
  const names = new Map<string, { name: string; active: boolean }>();
  if (!ids.length) return names;
  for (const row of await db.getAll(...ids.map(id => db.collection("users").doc(id)))) {
    const name = row.get("full_name");
    names.set(row.id, { name: typeof name === "string" && name.trim() ? name.trim() : "FitNep staff",
      active: row.get("role") === "staff" && row.get("account_status") === "active" });
  }
  return names;
}

async function savedShift(db: Firestore, id: string) {
  const [snapshot, attendance] = await db.getAll(shifts(db).doc(id), attendanceRef(db, shiftAttendanceId(id)));
  const data = snapshot!.data()!;
  const names = await staffNames(db, [data.staff_id]);
  return publicShift(id, data, snapshot!.readTime, names.get(data.staff_id)!, attendance!.exists);
}

/** IDs of the given shifts that someone has checked in to. */
async function shiftsWithAttendance(db: Firestore, shiftIds: readonly string[]): Promise<Set<string>> {
  if (!shiftIds.length) return new Set();
  const rows = await db.getAll(...shiftIds.map(id => attendanceRef(db, shiftAttendanceId(id))));
  return new Set(shiftIds.filter((_, index) => rows[index]!.exists));
}

/**
 * The scheduled shift windows one staff member holds on the given dates, read
 * from their slots inside the transaction. `ignore` lists slot paths to skip.
 */
export async function staffShiftWindowsOn(
  db: Firestore, transaction: Transaction, staffId: string, dates: readonly string[], ignore: readonly string[] = [],
): Promise<(TimeWindow & { date: string; path: string })[]> {
  const slots = dates.flatMap(date => shiftTypes.map(shiftType => ({ date, shiftType,
    ref: slotRef(db, { staffId, date, shiftType }) }))).filter(slot => !ignore.includes(slot.ref.path));
  if (!slots.length) return [];
  const rows = await transaction.getAll(...slots.map(slot => slot.ref));
  return slots.filter((_, index) => rows[index]!.exists).map(slot => {
    const { startsAt, endsAt } = shiftWindow(slot.date, slot.shiftType);
    return { date: slot.date, path: slot.ref.path, startsAt: startsAt.getTime(), endsAt: endsAt.getTime() };
  });
}

/**
 * Checks that a shift fits the person's schedule: it overlaps no other shift or
 * held exception, and a second shift on the same date was confirmed. Returns
 * whether it is a second shift, and the lock to write once all reads are done.
 */
async function requireScheduleFit(db: Firestore, transaction: Transaction, shift: ShiftInput, confirmed: boolean,
  ignoreSlot?: string) {
  const commitLock = await lockStaffSchedule(db, transaction, shift.staffId);
  const own = slotRef(db, shift).path;
  const others = await staffShiftWindowsOn(db, transaction, shift.staffId,
    [-1, 0, 1].map(days => addCalendarDays(shift.date, days)), [own, ...(ignoreSlot ? [ignoreSlot] : [])]);
  const exceptions = await heldExceptionWindows(db, transaction, shift.staffId);
  const { startsAt, endsAt } = shiftWindow(shift.date, shift.shiftType);
  const window = { startsAt: startsAt.getTime(), endsAt: endsAt.getTime() };
  if ([...others, ...exceptions].some(other => windowsOverlap(other, window))) throw staffShiftErrors.overlap();
  const secondShift = others.some(other => other.date === shift.date);
  if (secondShift && !confirmed) throw staffShiftErrors.secondShift();
  return { secondShift, commitLock };
}

function parseConfirmation(value: unknown): boolean {
  if (value !== undefined && typeof value !== "boolean") {
    throw new AccountInputError("Confirm the second shift with true or false.");
  }
  return value === true;
}

/** From the first check-in, a shift is the basis for attendance and must not change. */
async function requireNoAttendance(db: Firestore, transaction: Transaction, shiftId: string): Promise<void> {
  if ((await transaction.get(attendanceRef(db, shiftAttendanceId(shiftId)))).exists) {
    throw staffShiftErrors.attendanceStarted();
  }
}

/** Scheduled shifts that start from `from` to `to`, in start order, with their staff. */
async function scheduledShifts(db: Firestore, from: string, to: string, staffId?: string) {
  const snapshot = await shifts(db).where("date", ">=", from).where("date", "<=", to).get();
  const rows = snapshot.docs.filter(row => row.get("status") === "scheduled" &&
    (staffId === undefined || row.get("staff_id") === staffId));
  const names = await staffNames(db, rows.map(row => row.get("staff_id")));
  return rows.map(row => {
    const staff = names.get(row.get("staff_id"))!;
    return { shift: publicShift(row.id, row.data(), snapshot.readTime, staff), staff };
  }).sort((a, b) => a.shift.starts_at!.localeCompare(b.shift.starts_at!) ||
    a.staff.name.localeCompare(b.staff.name, "en", { sensitivity: "base" }) || a.shift.id.localeCompare(b.shift.id));
}

/** The admin schedule, with the details needed to change it. */
export async function listStaffShifts(db: Firestore, query: Record<string, unknown>) {
  requireKeys(query, ["from", "to", "staff_id"]);
  const { from, to } = parseShiftRange(query);
  const staffId = query.staff_id === undefined ? undefined : identifier(query.staff_id);
  const rows = await scheduledShifts(db, from, to, staffId);
  const started = await shiftsWithAttendance(db, rows.map(row => row.shift.id));
  return { from, to, shifts: rows.map(row => started.has(row.shift.id)
    ? { ...row.shift, can_change: false } : row.shift) };
}

/**
 * The read-only team schedule for staff: names and shift times only. It names no
 * other account's ID, and leaves out anyone who can no longer work a shift.
 */
export async function listTeamSchedule(db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>) {
  requireKeys(query, ["from", "to"]);
  const { from, to } = parseShiftRange(query);
  const rows = (await scheduledShifts(db, from, to)).filter(row => row.staff.active);
  return { from, to, shifts: rows.map(({ shift }) => ({
    id: shift.id, staff_name: shift.staff_name, is_own: shift.staff_id === actor.uid,
    date: shift.date, shift_type: shift.shift_type, starts_at: shift.starts_at, ends_at: shift.ends_at,
  })) };
}

export async function createStaffShift(
  db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>, correlationId: string,
) {
  requireKeys(input, ["staff_id", "date", "shift_type", "request_id", "confirm_second_shift"]);
  const shift = parseShiftInput(input);
  const confirmed = parseConfirmation(input.confirm_second_shift);
  const requestId = parseRequestId(input.request_id);
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "staff_shift", requestId])).digest("hex");
  const fingerprint = createHash("sha256").update(JSON.stringify(shift)).digest("hex");
  const ref = shifts(db).doc(id);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireShiftManager(db, actor, transaction);
    const existing = await transaction.get(ref);
    if (existing.exists) {
      // A retry after a lost response returns the shift that was already saved.
      if (existing.get("request_fingerprint") !== fingerprint) throw staffShiftErrors.requestConflict();
      return;
    }
    await requireActiveStaff(db, shift.staffId, transaction);
    const slot = await transaction.get(slotRef(db, shift));
    const fields = shiftFields(shift);
    // A running shift can still be added, so a replacement can be scheduled.
    if (fields.ends_at.toMillis() <= slot.readTime.toMillis()) throw staffShiftErrors.ended();
    if (slot.exists) throw staffShiftErrors.duplicate();
    const { secondShift, commitLock } = await requireScheduleFit(db, transaction, shift, confirmed);
    const now = FieldValue.serverTimestamp();
    commitLock();
    transaction.create(slot.ref, { shift_id: id });
    transaction.create(ref, { ...fields, status: "scheduled", revision: 1, request_fingerprint: fingerprint,
      second_shift: secondShift, created_by_id: actor.uid, updated_by_id: actor.uid, created_at: now, updated_at: now });
    auditShift(db, transaction, scopedActor, correlationId, "staff_shift.created", id, 1, [shift.staffId],
      secondShift);
  });
  return savedShift(db, id);
}

/** Loads a shift an admin may still change: scheduled, current and not started. */
function requireChangeable(data: DocumentData, revision: number, now: Timestamp): void {
  if (data.status !== "scheduled") throw staffShiftErrors.cancelled();
  if (data.revision !== revision) throw staffShiftErrors.changed();
  // From its start, a shift is the basis for attendance and must not move.
  if (data.starts_at.toMillis() <= now.toMillis()) throw staffShiftErrors.started();
}

const storedShift = (data: DocumentData): ShiftInput =>
  ({ staffId: data.staff_id, date: data.date, shiftType: data.shift_type });

export async function updateStaffShift(
  db: Firestore, actor: AuthenticatedUser, shiftId: string, input: Record<string, unknown>, correlationId: string,
) {
  requireKeys(input, ["staff_id", "date", "shift_type", "revision", "confirm_second_shift"]);
  const shift = parseShiftInput(input);
  const confirmed = parseConfirmation(input.confirm_second_shift);
  const revision = parseShiftRevision(input.revision);
  const ref = shifts(db).doc(shiftId);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireShiftManager(db, actor, transaction);
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw staffShiftErrors.notFound();
    const data = snapshot.data()!;
    requireChangeable(data, revision, snapshot.readTime);
    await requireNoAttendance(db, transaction, shiftId);
    const previous = storedShift(data);
    const previousSlot = slotRef(db, previous);
    const nextSlot = slotRef(db, shift);
    if (previousSlot.path === nextSlot.path) return; // Nothing changed.
    await requireActiveStaff(db, shift.staffId, transaction);
    const slot = await transaction.get(nextSlot);
    const fields = shiftFields(shift);
    if (fields.ends_at.toMillis() <= slot.readTime.toMillis()) throw staffShiftErrors.ended();
    if (slot.exists) throw staffShiftErrors.duplicate();
    // The shift's current slot is ignored: it is moving away from there.
    const { secondShift, commitLock } = await requireScheduleFit(db, transaction, shift, confirmed, previousSlot.path);
    commitLock();
    transaction.delete(previousSlot);
    transaction.create(nextSlot, { shift_id: shiftId });
    transaction.update(ref, { ...fields, second_shift: secondShift, revision: revision + 1, updated_by_id: actor.uid,
      updated_at: FieldValue.serverTimestamp() });
    auditShift(db, transaction, scopedActor, correlationId, "staff_shift.updated", shiftId, revision + 1,
      [previous.staffId, shift.staffId], secondShift);
  });
  return savedShift(db, shiftId);
}

/** Removes a shift from the schedule. The record is kept, marked cancelled. */
export async function cancelStaffShift(
  db: Firestore, actor: AuthenticatedUser, shiftId: string, input: Record<string, unknown>, correlationId: string,
) {
  requireKeys(input, ["revision"]);
  const revision = parseShiftRevision(input.revision);
  const ref = shifts(db).doc(shiftId);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireShiftManager(db, actor, transaction);
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw staffShiftErrors.notFound();
    const data = snapshot.data()!;
    // A retry of the same removal succeeds without a second audit event.
    if (data.status === "cancelled" && data.revision === revision + 1) return;
    requireChangeable(data, revision, snapshot.readTime);
    await requireNoAttendance(db, transaction, shiftId);
    transaction.delete(slotRef(db, storedShift(data)));
    transaction.update(ref, { status: "cancelled", revision: revision + 1, updated_by_id: actor.uid,
      updated_at: FieldValue.serverTimestamp() });
    auditShift(db, transaction, scopedActor, correlationId, "staff_shift.cancelled", shiftId, revision + 1,
      [data.staff_id]);
  });
  return savedShift(db, shiftId);
}
