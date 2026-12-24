import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";

// Checks shared by the shift schedule and attendance (US56). Kept apart from
// both modules so neither has to import the other.

/** Attendance IDs carry their source, so a shift and an exception can never share one. */
export const shiftAttendanceId = (shiftId: string) => `shift_${shiftId}`;
export const exceptionAttendanceId = (exceptionId: string) => `exception_${exceptionId}`;
export const attendanceRef = (db: Firestore, attendanceId: string) =>
  db.collection("staff_attendance").doc(attendanceId);

export interface TimeWindow { startsAt: number; endsAt: number; }
export const windowsOverlap = (a: TimeWindow, b: TimeWindow) => a.startsAt < b.endsAt && b.startsAt < a.endsAt;

/** The Nepal calendar date `days` after `date` (both YYYY-MM-DD). */
export const addCalendarDays = (date: string, days: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);

/**
 * Serializes schedule changes for one staff member. Shifts and exceptions are
 * checked against each other through a query, which a transaction cannot lock,
 * so every change that adds time to someone's schedule reads and writes this
 * document. Call the returned function after all reads.
 */
export async function lockStaffSchedule(db: Firestore, transaction: Transaction, staffId: string) {
  const ref = db.collection("staff_schedule_locks").doc(staffId);
  await transaction.get(ref);
  return () => transaction.set(ref, { revision: FieldValue.increment(1), updated_at: FieldValue.serverTimestamp() },
    { merge: true });
}

/** Exceptions that still hold time in someone's schedule: approved or already used. */
export async function heldExceptionWindows(
  db: Firestore, transaction: Transaction, staffId: string, ignoreId?: string,
): Promise<(TimeWindow & { id: string })[]> {
  const snapshot = await transaction.get(db.collection("staff_attendance_exceptions").where("staff_id", "==", staffId));
  return snapshot.docs.filter(row => row.id !== ignoreId && ["approved", "used"].includes(row.get("status")))
    .map(row => ({ id: row.id, startsAt: row.get("starts_at").toMillis(), endsAt: row.get("ends_at").toMillis() }));
}
