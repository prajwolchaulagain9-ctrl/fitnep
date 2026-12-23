import { createHash } from "node:crypto";
import { DocumentData, DocumentReference, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, identifier } from "./account_service";
import { AuditAction, FirestoreAuditWriter } from "./audit";
import { hasPermission, Permission, PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { parseRequestId } from "./meal_library";
import { hasExplicitUtcOffset, nepalCalendarDate } from "./nepal_time";
import { addCalendarDays, attendanceRef, exceptionAttendanceId, heldExceptionWindows, lockStaffSchedule,
  shiftAttendanceId, windowsOverlap } from "./staff_schedule_guards";
import { parseShiftRange, staffNames, staffShiftWindowsOn } from "./staff_shifts";

// Staff attendance (US56 Task 3A). Staff check in and out of their own shifts,
// or of an exception an admin approved beforehand; admins settle missing
// checkouts and decide on extra hours. Every time is the database server's
// clock (the transaction's read time), never the device's or the request's.
//
// `staff_attendance/{shift_<shiftId> | exception_<exceptionId>}`: one record per
//   shift or exception. The prefix keeps the two sources apart, and a repeated
//   check-in finds the same record.
// `staff_attendance/{id}/history/{revision}`: every change, with the values it
//   replaced. Check-in times are never changed; an admin's finish time is kept
//   apart from a staff check-out (`check_out_source`).
// `staff_attendance_open/{staffId}`: the person's open attendance, so nobody is
//   ever checked in twice.
// `staff_attendance_exceptions/{id}`: admin-approved work without a scheduled shift.
//
// Two reasons (US56 Task 3B): `staff_reason` is shown to the staff member it
// concerns; `internal_note` never leaves the admin answers. Records written
// before this have one `reason`, which nobody told staff about, so it is only
// ever read as an internal note.
//
// Attendance grants no access to any client: client records still need the
// current care team and the client's consent.

export const attendanceRules = {
  /** Check-in opens this long before the scheduled start. */
  earlyCheckInSeconds: 30 * 60,
  /** Up to this long after the scheduled start is still on time. */
  graceSeconds: 10 * 60,
  /** Staff can check out themselves until this long after the scheduled end. */
  selfCheckOutSeconds: 4 * 60 * 60,
  maxExceptionSeconds: 12 * 60 * 60,
  maxExceptionLeadDays: 31,
  maxReasonLength: 500,
} as const;

export class StaffAttendanceError extends Error {
  constructor(readonly statusCode: 404 | 409, readonly code: string, message: string) {
    super(message);
    this.name = "StaffAttendanceError";
  }
}

const error = (statusCode: 404 | 409, code: string, message: string) => () =>
  new StaffAttendanceError(statusCode, code, message);
export const attendanceErrors = {
  notFound: error(404, "attendance-not-found", "Attendance record not found."),
  shiftNotFound: error(404, "shift-not-found", "Shift not found."),
  exceptionNotFound: error(404, "exception-not-found", "Attendance exception not found."),
  shiftCancelled: error(409, "shift-cancelled", "This shift was removed. Refresh the schedule."),
  exceptionUnavailable: error(409, "exception-unavailable", "This attendance exception is no longer available."),
  notOpenYet: error(409, "check-in-not-open", "Check-in opens 30 minutes before the start time."),
  checkInClosed: error(409, "check-in-closed", "This shift is over, so you can no longer check in."),
  alreadyOpen: error(409, "attendance-open",
    "Check out of your current attendance first. An admin can resolve it if you cannot."),
  closed: error(409, "attendance-closed", "This attendance is already closed."),
  checkOutClosed: error(409, "check-out-closed",
    "Self check-out closed four hours after the shift ended. An admin will review this attendance."),
  notMissing: error(409, "checkout-not-missing",
    "Only a missing checkout, or a finish time an admin entered, can be resolved."),
  stillOpenForStaff: error(409, "checkout-not-missing",
    "The staff member can still check out until four hours after the shift ends."),
  changed: error(409, "attendance-changed", "This attendance changed. Refresh before continuing."),
  noPendingExtra: error(409, "extra-hours-not-pending", "These extra hours are not waiting for a decision."),
  overlap: error(409, "attendance-exception-overlap",
    "This time overlaps a shift or another exception for this staff member."),
  exceptionUsed: error(409, "exception-used", "This exception has already been used, so it cannot be revoked."),
  exceptionChanged: error(409, "exception-changed", "This exception changed. Refresh before continuing."),
  requestConflict: error(409, "request-conflict",
    "This request already saved a different exception. Refresh before continuing."),
};

type Arrival = "early" | "on_time" | "late";
export interface AttendanceTimes {
  arrival: Arrival;
  scheduled_seconds: number;
  early_seconds: number;
  late_seconds: number;
  actual_seconds: number | null;
  within_shift_seconds: number | null;
  extra_seconds: number | null;
  left_early_seconds: number | null;
}

/**
 * Attendance figures in whole seconds, from the scheduled window and the
 * server's check-in and check-out times. Early time (before the start) and extra
 * time (after the end) are kept apart from time within the shift:
 * early + within + extra = actual. Check-in must come before the scheduled end.
 */
export function attendanceTimes(startMillis: number, endMillis: number, checkInMillis: number,
  checkOutMillis: number | null): AttendanceTimes {
  const seconds = (millis: number) => Math.floor(millis / 1000);
  const start = seconds(startMillis), end = seconds(endMillis), checkIn = seconds(checkInMillis);
  const late = Math.max(0, checkIn - start);
  const arrival: Arrival = checkIn < start ? "early" : late <= attendanceRules.graceSeconds ? "on_time" : "late";
  const common = { arrival, scheduled_seconds: end - start, late_seconds: late };
  if (checkOutMillis === null) {
    return { ...common, early_seconds: Math.max(0, start - checkIn), actual_seconds: null,
      within_shift_seconds: null, extra_seconds: null, left_early_seconds: null };
  }
  const checkOut = seconds(checkOutMillis);
  return { ...common,
    early_seconds: Math.max(0, Math.min(start, checkOut) - checkIn),
    actual_seconds: checkOut - checkIn,
    within_shift_seconds: Math.max(0, Math.min(checkOut, end) - Math.max(checkIn, start)),
    extra_seconds: Math.max(0, checkOut - Math.max(end, checkIn)),
    left_early_seconds: Math.max(0, end - Math.max(checkOut, start)),
  };
}

const noTimes = { actual_seconds: null, within_shift_seconds: null, extra_seconds: null, left_early_seconds: null };

const undecided = { decided_by_id: null, decided_by_name: null, decided_at: null, staff_reason: null,
  internal_note: null };

/** Every second after the scheduled end waits for an admin's decision; none is approved automatically. */
const extraHoursFor = (extraSeconds: number | null) => extraSeconds
  ? { status: "pending", seconds: extraSeconds, ...undecided }
  : { status: "none", seconds: 0, ...undecided };

// --- Input --------------------------------------------------------------------

function requireKeys(input: Record<string, unknown>, allowed: readonly string[]): void {
  if (Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError("The request includes an unsupported field.");
  }
}

export function parseAttendanceId(value: unknown): string {
  if (typeof value !== "string" || !/^(shift|exception)_[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new AccountInputError("Invalid attendance identifier.");
  }
  return value;
}

function parseRevision(value: unknown): number {
  if (!Number.isSafeInteger(value) || (value as number) < 1) {
    throw new AccountInputError("Refresh before changing this record.");
  }
  return value as number;
}

export function parseReason(value: unknown, required: boolean, label = "reason"): string | null {
  const missing = `Enter ${/^[aeiou]/.test(label) ? "an" : "a"} ${label}.`;
  if (value === undefined || value === null) {
    if (required) throw new AccountInputError(missing);
    return null;
  }
  if (typeof value !== "string") throw new AccountInputError(missing);
  const reason = value.trim();
  if (!reason) {
    if (required) throw new AccountInputError(missing);
    return null;
  }
  if (reason.length > attendanceRules.maxReasonLength) {
    throw new AccountInputError(`Keep the ${label} to ${attendanceRules.maxReasonLength} characters.`);
  }
  return reason;
}

interface Reasons { staff_reason: string | null; internal_note: string | null; }
const noReasons: Reasons = { staff_reason: null, internal_note: null };

/** The reason the staff member will see (required where a reason is), and an optional note for admins. */
function parseReasons(input: Record<string, unknown>, required: boolean): Reasons {
  return { staff_reason: parseReason(input.staff_reason, required, "reason for the staff member"),
    internal_note: parseReason(input.internal_note, false, "internal note") };
}

/** What the staff member may read. Never falls back to the older `reason`, which was written for admins only. */
const staffReason = (data: DocumentData | null | undefined): string | null => data?.staff_reason ?? null;

/** What admins may read. A `reason` from before the two were separated is an internal note. */
const adminReasons = (data: DocumentData | null | undefined): Reasons =>
  ({ staff_reason: staffReason(data), internal_note: data?.internal_note ?? data?.reason ?? null });

/** A date-time with an explicit offset, kept to the whole second. */
export function parseInstant(value: unknown, label: string): number {
  const millis = typeof value === "string" && hasExplicitUtcOffset(value) ? Date.parse(value) : NaN;
  if (!Number.isFinite(millis)) throw new AccountInputError(`Enter a valid ${label} with its time zone.`);
  return Math.floor(millis / 1000) * 1000;
}

// --- Shared helpers -----------------------------------------------------------

const openRef = (db: Firestore, staffId: string) => db.collection("staff_attendance_open").doc(staffId);
const exceptions = (db: Firestore) => db.collection("staff_attendance_exceptions");
const iso = (value: unknown) => value instanceof Timestamp ? value.toDate().toISOString() : null;
const plusSeconds = (timestamp: Timestamp, seconds: number) => timestamp.toMillis() + seconds * 1000;

/** Rereads the account, so a role change or deactivation applies at once. */
async function requireAccount(db: Firestore, actor: AuthenticatedUser, transaction: Transaction,
  permission: Permission) {
  const snapshot = await transaction.get(db.collection("users").doc(actor.uid));
  const account = accountFrom(actor.uid, snapshot.data());
  if (!accountMatchesActor(account, actor) || !hasPermission(account.role, permission)) {
    throw new PermissionDeniedError();
  }
  return { scopedActor: { ...actor, displayName: account.full_name || actor.displayName || actor.uid },
    actorName: nameOf(account) };
}

/** The person's name to keep with a decision, or null if their account has none; never an ID or e-mail address. */
const nameOf = (account: { full_name: string }) => account.full_name.trim() || null;

type AdminNames = ReadonlyMap<string, string | null>;

/**
 * Current names for decisions saved before names were kept with them. An
 * account that no longer exists has no name.
 */
async function missingNames(db: Firestore, entries: readonly { id: unknown; name: unknown }[]): Promise<AdminNames> {
  const ids = [...new Set(entries.filter(entry => typeof entry.id === "string" && entry.id && !entry.name)
    .map(entry => entry.id as string))];
  if (!ids.length) return new Map();
  const rows = await db.getAll(...ids.map(id => db.collection("users").doc(id)));
  return new Map(rows.map(row => {
    const name = row.get("full_name");
    return [row.id, typeof name === "string" && name.trim() ? name.trim() : null];
  }));
}
const attendanceNames = (db: Firestore, records: readonly DocumentData[]) => missingNames(db, records.flatMap(data => [
  { id: data.extra_hours?.decided_by_id, name: data.extra_hours?.decided_by_name },
  { id: data.resolution?.by_id, name: data.resolution?.by_name },
]));

function audit(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, correlationId: string,
  action: AuditAction, targetType: "staff_attendance" | "attendance_exception", targetId: string,
  revision: number, staffId: string, status?: string) {
  new FirestoreAuditWriter(db).appendInTransaction(transaction, {
    actor, action, targetType, targetId, revision, recordIds: [staffId], outcome: "succeeded", correlationId,
    ...(status ? { status } : {}),
  });
}

const changeFields = ["status", "check_out_at", "check_out_source", "finish_unverified", "actual_seconds",
  "within_shift_seconds", "extra_seconds", "left_early_seconds", "early_seconds", "extra_hours"] as const;

/** Writes one history entry: what changed, with the values it replaced. Reasons stay here, never in the audit log. */
function addHistory(transaction: Transaction, ref: DocumentReference, revision: number, actor: AuthenticatedUser,
  actorName: string | null, action: string, before: DocumentData | null, after: DocumentData,
  reasons: Reasons = noReasons) {
  const pick = (data: DocumentData | null) => data
    ? Object.fromEntries(changeFields.filter(key => key in data).map(key => [key, data[key] ?? null])) : null;
  transaction.create(ref.collection("history").doc(String(revision).padStart(6, "0")), {
    revision, action, actor_id: actor.uid, actor_name: actorName, actor_role: actor.role,
    at: FieldValue.serverTimestamp(), before: pick(before), after: pick(after), ...reasons,
  });
}

/** The current state of a record, by the server's clock. */
function attendanceState(data: DocumentData, now: number) {
  if (data.status === "open") {
    return now > plusSeconds(data.scheduled_ends_at, attendanceRules.selfCheckOutSeconds)
      ? "missing_checkout" : "checked_in";
  }
  return data.finish_unverified ? "finish_unverified" : "checked_out";
}

/**
 * The staff view of a record: their own times, decisions and the reasons written
 * for them. Never internal notes, older reasons or which admin decided.
 */
export function publicAttendance(id: string, data: DocumentData, now: number) {
  const state = attendanceState(data, now);
  return {
    id, kind: data.kind as "shift" | "exception", shift_id: data.shift_id ?? null,
    exception_id: data.exception_id ?? null, date: data.date as string, shift_type: data.shift_type ?? null,
    scheduled_starts_at: iso(data.scheduled_starts_at), scheduled_ends_at: iso(data.scheduled_ends_at),
    check_in_at: iso(data.check_in_at), check_out_at: iso(data.check_out_at),
    check_out_source: data.check_out_source ?? null, finish_unverified: data.finish_unverified === true,
    arrival: data.arrival as Arrival, scheduled_seconds: data.scheduled_seconds as number,
    early_seconds: data.early_seconds as number, late_seconds: data.late_seconds as number,
    actual_seconds: data.actual_seconds ?? null, within_shift_seconds: data.within_shift_seconds ?? null,
    extra_seconds: data.extra_seconds ?? null, left_early_seconds: data.left_early_seconds ?? null,
    extra_hours: { status: data.extra_hours?.status ?? "none", seconds: data.extra_hours?.seconds ?? 0,
      decided_at: iso(data.extra_hours?.decided_at), staff_reason: staffReason(data.extra_hours) },
    resolution: data.resolution ? { at: iso(data.resolution.at), staff_reason: staffReason(data.resolution) } : null,
    state, can_check_out: data.status === "open" && state === "checked_in",
    self_check_out_until: new Date(plusSeconds(data.scheduled_ends_at, attendanceRules.selfCheckOutSeconds))
      .toISOString(),
    revision: data.revision as number,
  };
}

/** The admin view adds who decided, by name, and the internal notes. */
function adminAttendance(id: string, data: DocumentData, now: number, names: AdminNames) {
  const own = publicAttendance(id, data, now);
  const decidedBy = data.extra_hours?.decided_by_id ?? null;
  return {
    ...own, staff_id: data.staff_id as string,
    extra_hours: { ...own.extra_hours, ...adminReasons(data.extra_hours), decided_by_id: decidedBy,
      decided_by_name: data.extra_hours?.decided_by_name ?? names.get(decidedBy) ?? null },
    resolution: own.resolution ? { ...own.resolution, ...adminReasons(data.resolution), by_id: data.resolution.by_id,
      by_name: data.resolution.by_name ?? names.get(data.resolution.by_id) ?? null } : null,
    can_resolve: attendanceState(data, now) === "missing_checkout" || data.check_out_source === "admin",
    can_decide_extra_hours: data.status === "closed" && data.extra_hours?.status === "pending",
  };
}

/** A shift or exception someone may check in to, with what can be done now. */
function plannedItem(kind: "shift" | "exception", sourceId: string, source: DocumentData,
  attendance: DocumentData | undefined, now: number, hasOtherOpen: boolean) {
  const start = source.starts_at as Timestamp, end = source.ends_at as Timestamp;
  const opensAt = plusSeconds(start, -attendanceRules.earlyCheckInSeconds);
  const id = kind === "shift" ? shiftAttendanceId(sourceId) : exceptionAttendanceId(sourceId);
  const current = attendance ? attendanceState(attendance, now)
    : now < opensAt ? "upcoming" : now < end.toMillis() ? "check_in_open" : "not_checked_in";
  return {
    attendance_id: id, kind, shift_id: kind === "shift" ? sourceId : null,
    exception_id: kind === "exception" ? sourceId : null, date: source.date as string,
    shift_type: kind === "shift" ? source.shift_type : null, starts_at: iso(start), ends_at: iso(end),
    // Why an exception was approved, as written for the staff member. A shift has none.
    staff_reason: kind === "exception" ? staffReason(source) : null,
    check_in_opens_at: new Date(opensAt).toISOString(), state: current,
    can_check_in: !attendance && current === "check_in_open" && !hasOtherOpen,
    attendance: attendance ? publicAttendance(id, attendance, now) : null,
  };
}

const byStart = (a: { starts_at: string | null }, b: { starts_at: string | null }) =>
  (a.starts_at ?? "").localeCompare(b.starts_at ?? "");

/** Scheduled shifts and held exceptions starting in the range, optionally for one person. */
async function plannedSources(db: Firestore, from: string, to: string, staffId?: string) {
  const [shiftRows, exceptionRows] = await Promise.all([
    db.collection("staff_shifts").where("date", ">=", from).where("date", "<=", to).get(),
    (staffId ? exceptions(db).where("staff_id", "==", staffId) : exceptions(db).where("date", ">=", from)
      .where("date", "<=", to)).get(),
  ]);
  const shifts = shiftRows.docs.filter(row => row.get("status") === "scheduled" &&
    (staffId === undefined || row.get("staff_id") === staffId));
  const held = exceptionRows.docs.filter(row => ["approved", "used"].includes(row.get("status")) &&
    row.get("date") >= from && row.get("date") <= to);
  const sources = [
    ...shifts.map(row => ({ kind: "shift" as const, id: row.id, data: row.data() })),
    ...held.map(row => ({ kind: "exception" as const, id: row.id, data: row.data() })),
  ];
  const records = sources.length ? await db.getAll(...sources.map(source => attendanceRef(db,
    source.kind === "shift" ? shiftAttendanceId(source.id) : exceptionAttendanceId(source.id)))) : [];
  return { sources, records, now: shiftRows.readTime.toMillis() };
}

// --- Staff --------------------------------------------------------------------

/** The signed-in staff member's own shifts, exceptions and attendance. Nobody else's. */
export async function listOwnAttendance(db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>) {
  requireKeys(query, ["from", "to"]);
  const { from, to } = parseShiftRange(query);
  const { sources, records, now } = await plannedSources(db, from, to, actor.uid);
  const open = await openRef(db, actor.uid).get();
  const openId = open.get("attendance_id") as string | undefined;
  const openRecord = openId ? await attendanceRef(db, openId).get() : undefined;
  const items = sources.map((source, index) => {
    const attendanceId = source.kind === "shift" ? shiftAttendanceId(source.id) : exceptionAttendanceId(source.id);
    return plannedItem(source.kind, source.id, source.data, records[index]!.data(), now,
      openId !== undefined && openId !== attendanceId);
  }).sort(byStart);
  return { from, to, now: new Date(now).toISOString(),
    open_attendance: openRecord?.exists ? publicAttendance(openRecord.id, openRecord.data()!, now) : null, items };
}

async function readOwnRecord(db: Firestore, attendanceId: string) {
  const snapshot = await attendanceRef(db, attendanceId).get();
  return publicAttendance(snapshot.id, snapshot.data()!, snapshot.readTime.toMillis());
}

/** Checks in to the person's own shift or approved exception, using the server's time. */
export async function checkIn(db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>,
  correlationId: string) {
  requireKeys(input, ["shift_id", "exception_id"]);
  if ((input.shift_id === undefined) === (input.exception_id === undefined)) {
    throw new AccountInputError("Choose a shift or an attendance exception.");
  }
  const kind = input.shift_id !== undefined ? "shift" as const : "exception" as const;
  const sourceId = identifier(kind === "shift" ? input.shift_id : input.exception_id);
  const attendanceId = kind === "shift" ? shiftAttendanceId(sourceId) : exceptionAttendanceId(sourceId);
  const ref = attendanceRef(db, attendanceId);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "record_own_attendance");
    const sourceRef = kind === "shift" ? db.collection("staff_shifts").doc(sourceId) : exceptions(db).doc(sourceId);
    const source = await transaction.get(sourceRef);
    const existing = await transaction.get(ref);
    const open = await transaction.get(openRef(db, actor.uid));
    // Someone else's shift or exception is reported as missing, never as theirs.
    if (!source.exists || source.get("staff_id") !== actor.uid) {
      throw kind === "shift" ? attendanceErrors.shiftNotFound() : attendanceErrors.exceptionNotFound();
    }
    if (existing.exists) {
      // A retry after a lost response returns the check-in already saved.
      if (existing.get("status") === "open") return;
      throw attendanceErrors.closed();
    }
    const data = source.data()!;
    if (kind === "shift" && data.status !== "scheduled") throw attendanceErrors.shiftCancelled();
    if (kind === "exception" && data.status !== "approved") throw attendanceErrors.exceptionUnavailable();
    const now = source.readTime;
    const start = data.starts_at as Timestamp, end = data.ends_at as Timestamp;
    if (now.toMillis() < plusSeconds(start, -attendanceRules.earlyCheckInSeconds)) throw attendanceErrors.notOpenYet();
    if (now.toMillis() >= end.toMillis()) throw attendanceErrors.checkInClosed();
    if (open.exists) throw attendanceErrors.alreadyOpen();
    const times = attendanceTimes(start.toMillis(), end.toMillis(), now.toMillis(), null);
    const record = {
      staff_id: actor.uid, kind, shift_id: kind === "shift" ? sourceId : null,
      exception_id: kind === "exception" ? sourceId : null, date: data.date,
      shift_type: kind === "shift" ? data.shift_type : null, scheduled_starts_at: start, scheduled_ends_at: end,
      check_in_at: now, check_out_at: null, check_out_source: null, finish_unverified: false, status: "open",
      ...times, extra_hours: extraHoursFor(null), resolution: null, revision: 1,
      created_at: FieldValue.serverTimestamp(), updated_at: FieldValue.serverTimestamp(),
    };
    transaction.create(ref, record);
    transaction.create(open.ref, { attendance_id: attendanceId, checked_in_at: now });
    if (kind === "exception") {
      transaction.update(sourceRef, { status: "used", attendance_id: attendanceId, revision: data.revision + 1,
        updated_at: FieldValue.serverTimestamp() });
    }
    addHistory(transaction, ref, 1, scopedActor, actorName, "checked_in", null, record);
    audit(db, transaction, scopedActor, correlationId, "attendance.checked_in", "staff_attendance", attendanceId, 1,
      actor.uid, times.arrival);
  });
  return readOwnRecord(db, attendanceId);
}

/** Closes the person's own open attendance, until four hours after the scheduled end. */
export async function checkOut(db: Firestore, actor: AuthenticatedUser, attendanceId: string,
  input: Record<string, unknown>, correlationId: string) {
  requireKeys(input, []);
  const id = parseAttendanceId(attendanceId);
  const ref = attendanceRef(db, id);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "record_own_attendance");
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists || snapshot.get("staff_id") !== actor.uid) throw attendanceErrors.notFound();
    const open = await transaction.get(openRef(db, actor.uid));
    const data = snapshot.data()!;
    if (data.status === "closed") {
      // A retry of the same check-out succeeds; an admin's resolution is not theirs to repeat.
      if (data.check_out_source === "staff") return;
      throw attendanceErrors.closed();
    }
    const now = snapshot.readTime;
    if (now.toMillis() > plusSeconds(data.scheduled_ends_at, attendanceRules.selfCheckOutSeconds)) {
      throw attendanceErrors.checkOutClosed();
    }
    const times = attendanceTimes(data.scheduled_starts_at.toMillis(), data.scheduled_ends_at.toMillis(),
      data.check_in_at.toMillis(), now.toMillis());
    const revision = data.revision + 1;
    const change = { check_out_at: now, check_out_source: "staff", status: "closed", ...times,
      extra_hours: extraHoursFor(times.extra_seconds), revision, updated_at: FieldValue.serverTimestamp() };
    transaction.update(ref, change);
    if (open.get("attendance_id") === id) transaction.delete(open.ref);
    addHistory(transaction, ref, revision, scopedActor, actorName, "checked_out", data, change);
    audit(db, transaction, scopedActor, correlationId, "attendance.checked_out", "staff_attendance", id, revision,
      actor.uid, times.extra_seconds ? "extra_hours_pending" : undefined);
  });
  return readOwnRecord(db, id);
}

// --- Admin --------------------------------------------------------------------

async function readAdminRecord(db: Firestore, attendanceId: string) {
  const snapshot = await attendanceRef(db, attendanceId).get();
  const data = snapshot.data()!;
  return withStaff(db, snapshot.id, data, snapshot.readTime.toMillis());
}

async function withStaff(db: Firestore, id: string, data: DocumentData, now: number) {
  const [staff, names] = await Promise.all([staffNames(db, [data.staff_id]), attendanceNames(db, [data])]);
  const { name, active } = staff.get(data.staff_id)!;
  return { ...adminAttendance(id, data, now, names), staff_name: name, staff_active: active };
}

/** One side of a history entry. Who decided and why belongs to the entry itself, not to the values. */
function historyValues(data: DocumentData | null | undefined) {
  if (!data) return null;
  return Object.fromEntries(changeFields.filter(key => key in data).map(key => [key,
    key === "check_out_at" ? iso(data[key])
      : key === "extra_hours" ? { status: data[key]?.status ?? "none", seconds: data[key]?.seconds ?? 0 }
        : data[key] ?? null]));
}

/** One attendance record with every change made to it, oldest first. Read-only, for admins. */
export async function readAttendanceHistory(db: Firestore, attendanceId: string, query: Record<string, unknown>) {
  requireKeys(query, []);
  const ref = attendanceRef(db, parseAttendanceId(attendanceId));
  // One consistent read, so the record always matches its last history entry.
  const { snapshot, entries } = await db.runTransaction(async transaction => {
    const [record, history] = await Promise.all([transaction.get(ref),
      transaction.get(ref.collection("history").orderBy("revision"))]);
    return { snapshot: record, entries: history.docs.map(row => row.data()) };
  }, { readOnly: true });
  if (!snapshot.exists) throw attendanceErrors.notFound();
  const [attendance, names] = await Promise.all([
    withStaff(db, snapshot.id, snapshot.data()!, snapshot.readTime.toMillis()),
    missingNames(db, entries.map(entry => ({ id: entry.actor_id, name: entry.actor_name }))),
  ]);
  return { attendance, history: entries.map(entry => ({
    revision: entry.revision as number, action: entry.action as string, at: iso(entry.at),
    actor_id: entry.actor_id as string, actor_name: entry.actor_name ?? names.get(entry.actor_id) ?? null,
    actor_role: entry.actor_role as string, ...adminReasons(entry),
    before: historyValues(entry.before), after: historyValues(entry.after),
  })) };
}

const overviewStates = ["upcoming", "check_in_open", "not_checked_in", "checked_in", "missing_checkout",
  "checked_out", "finish_unverified"] as const;

/** Every scheduled shift and held exception in the range, with its attendance. */
export async function listStaffAttendance(db: Firestore, query: Record<string, unknown>) {
  requireKeys(query, ["from", "to", "staff_id", "state"]);
  const { from, to } = parseShiftRange(query);
  const staffId = query.staff_id === undefined ? undefined : identifier(query.staff_id);
  if (query.state !== undefined && !overviewStates.includes(query.state as typeof overviewStates[number])) {
    throw new AccountInputError("Choose a valid attendance state.");
  }
  const { sources, records, now } = await plannedSources(db, from, to, staffId);
  const [names, admins] = await Promise.all([staffNames(db, sources.map(source => source.data.staff_id)),
    attendanceNames(db, records.flatMap(record => record.data() ?? []))]);
  const rows = sources.map((source, index) => {
    const record = records[index]!;
    const staff = names.get(source.data.staff_id)!;
    // Admins never check in, so the staff-only `can_check_in` is left out.
    const { can_check_in: _, ...item } = plannedItem(source.kind, source.id, source.data, record.data(), now, false);
    return { ...item, staff_id: source.data.staff_id as string, staff_name: staff.name, staff_active: staff.active,
      internal_note: source.kind === "exception" ? adminReasons(source.data).internal_note : null,
      attendance: record.exists ? adminAttendance(record.id, record.data()!, now, admins) : null };
  }).filter(row => query.state === undefined || row.state === query.state).sort(byStart);
  return { from, to, now: new Date(now).toISOString(), items: rows };
}

/** What needs an admin now, at any date: missing checkouts and extra hours awaiting a decision. */
export async function listAttendanceReview(db: Firestore, query: Record<string, unknown>) {
  requireKeys(query, []);
  const [open, pending] = await Promise.all([
    db.collection("staff_attendance").where("status", "==", "open").get(),
    db.collection("staff_attendance").where("extra_hours.status", "==", "pending").get(),
  ]);
  const now = open.readTime.toMillis();
  const missing = open.docs.filter(row => attendanceState(row.data(), now) === "missing_checkout");
  const rows = [...missing, ...pending.docs];
  const [names, admins] = await Promise.all([staffNames(db, rows.map(row => row.get("staff_id"))),
    attendanceNames(db, rows.map(row => row.data()))]);
  const view = (row: FirebaseFirestore.QueryDocumentSnapshot) => {
    const staff = names.get(row.get("staff_id"))!;
    return { ...adminAttendance(row.id, row.data(), now, admins), staff_name: staff.name, staff_active: staff.active };
  };
  const byScheduledStart = (a: { scheduled_starts_at: string | null }, b: { scheduled_starts_at: string | null }) =>
    (a.scheduled_starts_at ?? "").localeCompare(b.scheduled_starts_at ?? "");
  return { now: new Date(now).toISOString(), missing_checkouts: missing.map(view).sort(byScheduledStart),
    extra_hours_pending: pending.docs.map(view).sort(byScheduledStart) };
}

/**
 * Settles a missing checkout, or corrects a finish time an admin entered: either
 * a verified finish time, or "could not be verified" with no time at all. A
 * reason for the staff member is required. Extra hours always wait for a separate decision.
 */
export async function resolveCheckout(db: Firestore, actor: AuthenticatedUser, attendanceId: string,
  input: Record<string, unknown>, correlationId: string) {
  requireKeys(input, ["revision", "finish_time", "finish_unverified", "staff_reason", "internal_note"]);
  const id = parseAttendanceId(attendanceId);
  const revision = parseRevision(input.revision);
  const unverified = input.finish_unverified === true;
  if (input.finish_unverified !== undefined && typeof input.finish_unverified !== "boolean") {
    throw new AccountInputError("Mark the finish time as unverified with true or false.");
  }
  if (unverified === (input.finish_time !== undefined)) {
    throw new AccountInputError("Enter the verified finish time, or mark it as not verifiable.");
  }
  const finish = unverified ? null : parseInstant(input.finish_time, "finish time");
  const reasons = parseReasons(input, true);
  const ref = attendanceRef(db, id);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "review_staff_attendance");
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw attendanceErrors.notFound();
    const data = snapshot.data()!;
    const open = await transaction.get(openRef(db, data.staff_id));
    if (data.revision !== revision) throw attendanceErrors.changed();
    const now = snapshot.readTime.toMillis();
    const deadline = plusSeconds(data.scheduled_ends_at, attendanceRules.selfCheckOutSeconds);
    if (data.status === "open") {
      if (now <= deadline) throw attendanceErrors.stillOpenForStaff();
    } else if (data.check_out_source !== "admin") {
      throw attendanceErrors.notMissing();
    }
    if (finish !== null) {
      if (finish <= data.check_in_at.toMillis()) {
        throw new AccountInputError("The finish time must be after the check-in time.");
      }
      if (finish > Math.min(deadline, now)) {
        throw new AccountInputError("The finish time cannot be in the future or more than four hours after the shift ended.");
      }
    }
    const times = finish === null ? null : attendanceTimes(data.scheduled_starts_at.toMillis(),
      data.scheduled_ends_at.toMillis(), data.check_in_at.toMillis(), finish);
    const next = revision + 1;
    const change = {
      status: "closed", check_out_source: "admin", finish_unverified: finish === null,
      check_out_at: finish === null ? null : Timestamp.fromMillis(finish),
      ...(times ?? { ...noTimes, early_seconds: data.early_seconds }),
      // A correction cancels any earlier decision: the new extra time waits again.
      extra_hours: extraHoursFor(times?.extra_seconds ?? null),
      resolution: { by_id: actor.uid, by_name: actorName, at: FieldValue.serverTimestamp(), ...reasons },
      revision: next, updated_at: FieldValue.serverTimestamp(),
    };
    transaction.update(ref, change);
    if (open.get("attendance_id") === id) transaction.delete(open.ref);
    addHistory(transaction, ref, next, scopedActor, actorName,
      data.status === "open" ? "checkout_resolved" : "checkout_corrected", data, change, reasons);
    audit(db, transaction, scopedActor, correlationId, "attendance.checkout_resolved", "staff_attendance", id, next,
      data.staff_id, finish === null ? "finish_unverified" : "finish_verified");
  });
  return readAdminRecord(db, id);
}

/** Approves or rejects the whole extra-hours amount. A rejection needs a reason for the staff member. */
export async function decideExtraHours(db: Firestore, actor: AuthenticatedUser, attendanceId: string,
  input: Record<string, unknown>, correlationId: string) {
  requireKeys(input, ["revision", "decision", "staff_reason", "internal_note"]);
  const id = parseAttendanceId(attendanceId);
  const revision = parseRevision(input.revision);
  if (input.decision !== "approve" && input.decision !== "reject") {
    throw new AccountInputError("Choose approve or reject.");
  }
  const approve = input.decision === "approve";
  const reasons = parseReasons(input, !approve);
  const ref = attendanceRef(db, id);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "review_staff_attendance");
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw attendanceErrors.notFound();
    const data = snapshot.data()!;
    if (data.revision !== revision) throw attendanceErrors.changed();
    if (data.status !== "closed" || data.extra_hours?.status !== "pending") throw attendanceErrors.noPendingExtra();
    const next = revision + 1;
    const change = {
      extra_hours: { status: approve ? "approved" : "rejected", seconds: data.extra_hours.seconds,
        decided_by_id: actor.uid, decided_by_name: actorName, decided_at: FieldValue.serverTimestamp(), ...reasons },
      revision: next, updated_at: FieldValue.serverTimestamp(),
    };
    transaction.update(ref, change);
    addHistory(transaction, ref, next, scopedActor, actorName,
      approve ? "extra_hours_approved" : "extra_hours_rejected", data, change, reasons);
    audit(db, transaction, scopedActor, correlationId,
      approve ? "attendance.extra_hours_approved" : "attendance.extra_hours_rejected", "staff_attendance", id, next,
      data.staff_id);
  });
  return readAdminRecord(db, id);
}

// --- Exceptions ---------------------------------------------------------------

const exceptionNames = (db: Firestore, records: readonly DocumentData[]) => missingNames(db, records.flatMap(data => [
  { id: data.created_by_id, name: data.created_by_name },
  ...(data.status === "revoked" ? [{ id: data.updated_by_id, name: data.updated_by_name }] : []),
]));

/** Admins only: staff see just their own exceptions, with `staff_reason`, in their attendance list. */
function publicException(id: string, data: DocumentData, staff: { name: string; active: boolean }, names: AdminNames) {
  const revoked = data.status === "revoked";
  return {
    id, staff_id: data.staff_id as string, staff_name: staff.name, staff_active: staff.active,
    date: data.date as string, starts_at: iso(data.starts_at), ends_at: iso(data.ends_at),
    ...adminReasons(data), status: data.status as "approved" | "used" | "revoked",
    attendance_id: data.attendance_id ?? null, created_by_id: data.created_by_id as string,
    created_by_name: data.created_by_name ?? names.get(data.created_by_id) ?? null,
    revoked_by_id: revoked ? data.updated_by_id as string : null,
    revoked_by_name: revoked ? data.updated_by_name ?? names.get(data.updated_by_id) ?? null : null,
    revision: data.revision as number, can_revoke: data.status === "approved",
    created_at: iso(data.created_at), updated_at: iso(data.updated_at),
  };
}

async function readException(db: Firestore, id: string) {
  const snapshot = await exceptions(db).doc(id).get();
  const data = snapshot.data()!;
  const [names, admins] = await Promise.all([staffNames(db, [data.staff_id]), exceptionNames(db, [data])]);
  return publicException(id, data, names.get(data.staff_id)!, admins);
}

export async function listAttendanceExceptions(db: Firestore, query: Record<string, unknown>) {
  requireKeys(query, ["from", "to", "staff_id"]);
  const { from, to } = parseShiftRange(query);
  const staffId = query.staff_id === undefined ? undefined : identifier(query.staff_id);
  const snapshot = await exceptions(db).where("date", ">=", from).where("date", "<=", to).get();
  const rows = snapshot.docs.filter(row => staffId === undefined || row.get("staff_id") === staffId);
  const [names, admins] = await Promise.all([staffNames(db, rows.map(row => row.get("staff_id"))),
    exceptionNames(db, rows.map(row => row.data()))]);
  return { from, to, exceptions: rows.map(row =>
    publicException(row.id, row.data(), names.get(row.get("staff_id"))!, admins))
    .sort((a, b) => (a.starts_at ?? "").localeCompare(b.starts_at ?? "") || a.id.localeCompare(b.id)) };
}

/**
 * Approves, in advance, one period of work without a scheduled shift. It cannot
 * overlap the person's shifts or other exceptions, and allows one check-in.
 */
export async function createAttendanceException(db: Firestore, actor: AuthenticatedUser,
  input: Record<string, unknown>, correlationId: string) {
  requireKeys(input, ["staff_id", "starts_at", "ends_at", "staff_reason", "internal_note", "request_id"]);
  if (typeof input.staff_id !== "string" || !input.staff_id) throw new AccountInputError("Choose a staff member.");
  const staffId = identifier(input.staff_id);
  const startsAt = parseInstant(input.starts_at, "start time");
  const endsAt = parseInstant(input.ends_at, "end time");
  if (endsAt <= startsAt) throw new AccountInputError("The end time must be after the start time.");
  if (endsAt - startsAt > attendanceRules.maxExceptionSeconds * 1000) {
    throw new AccountInputError("An exception can cover at most 12 hours.");
  }
  const reasons = parseReasons(input, true);
  const requestId = parseRequestId(input.request_id);
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "attendance_exception", requestId])).digest("hex");
  const fingerprint = createHash("sha256").update(JSON.stringify([staffId, startsAt, endsAt,
    reasons.staff_reason, reasons.internal_note])).digest("hex");
  const ref = exceptions(db).doc(id);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "review_staff_attendance");
    const existing = await transaction.get(ref);
    if (existing.exists) {
      if (existing.get("request_fingerprint") !== fingerprint) throw attendanceErrors.requestConflict();
      return;
    }
    const staff = (await transaction.get(db.collection("users").doc(staffId))).data();
    if (staff?.role !== "staff" || staff.account_status !== "active") {
      throw new AccountInputError("Choose an active staff account.");
    }
    const now = existing.readTime.toMillis();
    if (endsAt <= now) throw new AccountInputError("This time is already over. Choose a later time.");
    if (startsAt > now + attendanceRules.maxExceptionLeadDays * 86_400_000) {
      throw new AccountInputError("Choose a start time within the next 31 days.");
    }
    const commitLock = await lockStaffSchedule(db, transaction, staffId);
    const firstDate = nepalCalendarDate(startsAt), lastDate = nepalCalendarDate(endsAt);
    const dates = [addCalendarDays(firstDate, -1)];
    for (let date = firstDate; date <= lastDate; date = addCalendarDays(date, 1)) dates.push(date);
    const window = { startsAt, endsAt };
    const shifts = await staffShiftWindowsOn(db, transaction, staffId, dates);
    const held = await heldExceptionWindows(db, transaction, staffId);
    if ([...shifts, ...held].some(other => windowsOverlap(other, window))) throw attendanceErrors.overlap();
    commitLock();
    transaction.create(ref, {
      staff_id: staffId, date: firstDate, starts_at: Timestamp.fromMillis(startsAt),
      ends_at: Timestamp.fromMillis(endsAt), ...reasons, status: "approved", attendance_id: null, revision: 1,
      request_fingerprint: fingerprint, created_by_id: actor.uid, created_by_name: actorName,
      updated_by_id: actor.uid, updated_by_name: actorName,
      created_at: FieldValue.serverTimestamp(), updated_at: FieldValue.serverTimestamp(),
    });
    audit(db, transaction, scopedActor, correlationId, "attendance_exception.created", "attendance_exception", id, 1,
      staffId);
  });
  return readException(db, id);
}

/** Withdraws an exception nobody has checked in to yet. */
export async function revokeAttendanceException(db: Firestore, actor: AuthenticatedUser, exceptionId: string,
  input: Record<string, unknown>, correlationId: string) {
  requireKeys(input, ["revision"]);
  const id = identifier(exceptionId);
  const revision = parseRevision(input.revision);
  const ref = exceptions(db).doc(id);
  await db.runTransaction(async transaction => {
    const { scopedActor, actorName } = await requireAccount(db, actor, transaction, "review_staff_attendance");
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw attendanceErrors.exceptionNotFound();
    const data = snapshot.data()!;
    // A retry of the same revocation succeeds without a second audit event.
    if (data.status === "revoked" && data.revision === revision + 1) return;
    if (data.status === "used") throw attendanceErrors.exceptionUsed();
    if (data.status !== "approved" || data.revision !== revision) throw attendanceErrors.exceptionChanged();
    transaction.update(ref, { status: "revoked", revision: revision + 1, updated_by_id: actor.uid,
      updated_by_name: actorName, updated_at: FieldValue.serverTimestamp() });
    audit(db, transaction, scopedActor, correlationId, "attendance_exception.revoked", "attendance_exception", id,
      revision + 1, data.staff_id);
  });
  return readException(db, id);
}
