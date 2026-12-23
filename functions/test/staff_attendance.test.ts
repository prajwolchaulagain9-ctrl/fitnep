import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { attendanceRules, attendanceTimes, parseAttendanceId, parseInstant, parseReason,
  publicAttendance } from "../src/staff_attendance";
import { addCalendarDays, exceptionAttendanceId, shiftAttendanceId, windowsOverlap } from "../src/staff_schedule_guards";
import { shiftWindow } from "../src/staff_shifts";

// Attendance rules (US56 Task 3A) as pure calculations. Times are Nepal time.
const { startsAt, endsAt } = shiftWindow("2027-02-01", "morning"); // 07:00 to 15:00
const start = startsAt.getTime(), end = endsAt.getTime();
const minute = 60_000, second = 1_000;

describe("staff attendance times", () => {
  it("is early before the start, on time through 10:00 after it, and late from then on", () => {
    const arrival = (offset: number) => attendanceTimes(start, end, start + offset, null).arrival;
    assert.equal(arrival(-30 * minute), "early");
    assert.equal(arrival(-1 * second), "early");
    assert.equal(arrival(0), "on_time");
    assert.equal(arrival(10 * minute), "on_time");
    assert.equal(arrival(10 * minute + 1 * second), "late");
    assert.equal(attendanceTimes(start, end, start + 25 * minute, null).late_seconds, 25 * 60);
    assert.equal(attendanceRules.graceSeconds, 600);
    assert.equal(attendanceRules.earlyCheckInSeconds, 1800);
    assert.equal(attendanceRules.selfCheckOutSeconds, 4 * 3600);
  });

  it("keeps early time and extra time apart from time within the shift", () => {
    // In 20 minutes early, out 45 minutes late.
    const times = attendanceTimes(start, end, start - 20 * minute, end + 45 * minute);
    assert.deepEqual(times, {
      arrival: "early", scheduled_seconds: 8 * 3600, late_seconds: 0,
      early_seconds: 20 * 60, within_shift_seconds: 8 * 3600, extra_seconds: 45 * 60,
      actual_seconds: 8 * 3600 + 65 * 60, left_early_seconds: 0,
    });
    // Early time is never extra time.
    assert.equal(attendanceTimes(start, end, start - 30 * minute, end).extra_seconds, 0);
  });

  it("counts every second after the end as extra, with no minimum", () => {
    assert.equal(attendanceTimes(start, end, start, end + 1 * second).extra_seconds, 1);
    assert.equal(attendanceTimes(start, end, start, end).extra_seconds, 0);
    // Exact to the second for every amount; a fraction of a second is dropped.
    for (let extra = 0; extra <= 200; extra++) {
      const times = attendanceTimes(start, end, start + 7 * second, end + extra * second + 999);
      assert.equal(times.extra_seconds, extra);
      assert.equal(times.actual_seconds, 8 * 3600 - 7 + extra);
    }
  });

  it("records a late arrival and an early departure", () => {
    const times = attendanceTimes(start, end, start + 15 * minute, end - 60 * minute);
    assert.equal(times.arrival, "late");
    assert.equal(times.within_shift_seconds, 8 * 3600 - 75 * 60);
    assert.equal(times.left_early_seconds, 3600);
    assert.equal(times.extra_seconds, 0);
    assert.equal(times.early_seconds, 0);
  });

  it("adds up in every case: early + within + extra = actual", () => {
    const offsets = [-30, -10, 0, 5, 11, 120, 479, 480, 481, 700].map(value => value * minute + 7 * second);
    for (const checkIn of offsets.filter(value => start + value < end)) {
      for (const checkOut of offsets.filter(value => value > checkIn)) {
        const times = attendanceTimes(start, end, start + checkIn, start + checkOut);
        assert.equal(times.early_seconds + times.within_shift_seconds! + times.extra_seconds!, times.actual_seconds,
          `${checkIn} ${checkOut}`);
        assert(times.left_early_seconds! >= 0 && times.left_early_seconds! <= times.scheduled_seconds);
      }
    }
    // Leaving before the shift began: all of it is early time, and the whole shift was missed.
    const gone = attendanceTimes(start, end, start - 30 * minute, start - 10 * minute);
    assert.equal(gone.early_seconds, 20 * 60);
    assert.equal(gone.within_shift_seconds, 0);
    assert.equal(gone.left_early_seconds, 8 * 3600);
  });

  it("calculates a night shift across midnight", () => {
    const night = shiftWindow("2027-01-31", "night");
    assert.equal(night.endsAt.toISOString(), "2027-02-01T00:15:00.000Z");
    const times = attendanceTimes(night.startsAt.getTime(), night.endsAt.getTime(), night.startsAt.getTime(),
      night.endsAt.getTime() + 30 * minute);
    assert.equal(times.within_shift_seconds, 8 * 3600);
    assert.equal(times.extra_seconds, 30 * 60);
  });

  it("leaves durations empty while attendance is open", () => {
    const open = attendanceTimes(start, end, start - 5 * minute, null);
    assert.equal(open.early_seconds, 5 * 60);
    for (const key of ["actual_seconds", "within_shift_seconds", "extra_seconds", "left_early_seconds"] as const) {
      assert.equal(open[key], null, key);
    }
  });
});

describe("staff attendance input", () => {
  it("keeps shift and exception attendance IDs apart", () => {
    assert.equal(shiftAttendanceId("abc"), "shift_abc");
    assert.equal(exceptionAttendanceId("abc"), "exception_abc");
    assert.notEqual(shiftAttendanceId("abc"), exceptionAttendanceId("abc"));
    assert.equal(parseAttendanceId("shift_abc"), "shift_abc");
    for (const value of ["abc", "shift_", "other_abc", "shift_a/b", 5, undefined]) {
      assert.throws(() => parseAttendanceId(value), AccountInputError, String(value));
    }
  });

  it("requires a reason where needed, and limits it", () => {
    assert.equal(parseReason("  Phone log checked ", true), "Phone log checked");
    assert.equal(parseReason(undefined, false), null);
    assert.equal(parseReason("   ", false), null);
    for (const value of [undefined, "", "   ", 5]) assert.throws(() => parseReason(value, true), AccountInputError);
    assert.equal(parseReason("x".repeat(500), true)!.length, 500);
    assert.throws(() => parseReason("x".repeat(501), true), AccountInputError);
    // The two texts name themselves, so an admin knows which one to correct.
    assert.throws(() => parseReason("", true, "reason for the staff member"), /Enter a reason for the staff member\./);
    assert.throws(() => parseReason("x".repeat(501), false, "internal note"), /Keep the internal note to 500/);
    assert.throws(() => parseReason(5, false, "internal note"), /Enter an internal note\./);
  });

  it("gives staff only what was written for them", () => {
    const at = (value: string) => Timestamp.fromDate(new Date(value));
    const record = { kind: "shift", shift_id: "s", exception_id: null, date: "2027-02-01", shift_type: "morning",
      scheduled_starts_at: at("2027-02-01T01:15:00Z"), scheduled_ends_at: at("2027-02-01T09:15:00Z"),
      check_in_at: at("2027-02-01T01:15:00Z"), check_out_at: at("2027-02-01T09:16:00Z"), check_out_source: "admin",
      finish_unverified: false, status: "closed", staff_id: "staff-a", revision: 3,
      ...attendanceTimes(start, end, start, end + minute) };
    // As stored before the reasons were separated, and as stored now.
    const older = publicAttendance("shift_s", { ...record, resolution: { by_id: "a", at: at("2027-02-02T00:00:00Z"),
      reason: "HIDDEN" }, extra_hours: { status: "rejected", seconds: 60, decided_by_id: "a", decided_at: null,
      reason: "HIDDEN" } }, end);
    assert.equal(older.resolution!.staff_reason, null);
    assert.equal(older.extra_hours.staff_reason, null);
    const newer = publicAttendance("shift_s", { ...record, resolution: { by_id: "HIDDEN", by_name: "HIDDEN",
      at: at("2027-02-02T00:00:00Z"), staff_reason: "Desk log", internal_note: "HIDDEN" }, extra_hours: {
      status: "rejected", seconds: 60, decided_by_id: "HIDDEN", decided_by_name: "HIDDEN", decided_at: null,
      staff_reason: "Not agreed", internal_note: "HIDDEN" } }, end);
    assert.equal(newer.resolution!.staff_reason, "Desk log");
    assert.equal(newer.extra_hours.staff_reason, "Not agreed");
    assert(!JSON.stringify([older, newer]).includes("HIDDEN"));
  });

  it("accepts only times with a time zone, to the whole second", () => {
    assert.equal(parseInstant("2027-02-01T15:30:45.900+05:45", "finish time"),
      Date.parse("2027-02-01T09:45:45Z"));
    for (const value of ["2027-02-01T15:30:00", "tomorrow", "", 5, null]) {
      assert.throws(() => parseInstant(value, "finish time"), AccountInputError, String(value));
    }
  });

  it("finds overlaps and calendar days", () => {
    assert.equal(windowsOverlap({ startsAt: 0, endsAt: 10 }, { startsAt: 10, endsAt: 20 }), false);
    assert.equal(windowsOverlap({ startsAt: 0, endsAt: 11 }, { startsAt: 10, endsAt: 20 }), true);
    assert.equal(addCalendarDays("2027-02-28", 1), "2027-03-01");
    assert.equal(addCalendarDays("2027-01-01", -1), "2026-12-31");
    // The three official shifts never overlap, even back to back.
    const [morning, evening, night] = (["morning", "evening", "night"] as const).map(type => {
      const window = shiftWindow("2027-02-01", type);
      return { startsAt: window.startsAt.getTime(), endsAt: window.endsAt.getTime() };
    });
    const nextMorning = shiftWindow("2027-02-02", "morning");
    assert.equal(windowsOverlap(morning!, evening!), false);
    assert.equal(windowsOverlap(evening!, night!), false);
    assert.equal(windowsOverlap(night!, { startsAt: nextMorning.startsAt.getTime(),
      endsAt: nextMorning.endsAt.getTime() }), false);
  });
});

describe("staff attendance permissions", () => {
  it("lets staff record only their own attendance and admins review it", () => {
    for (const role of userRoles) {
      assert.equal(hasPermission(role, "record_own_attendance"), role === "staff", role);
      assert.equal(hasPermission(role, "review_staff_attendance"), role === "admin", role);
    }
    // No optional staff grant adds the admin permission.
    assert.equal(hasPermission("staff", "review_staff_attendance", true, true, true), false);
    assert.equal(hasPermission("admin", "record_own_attendance"), false);
    // The schedule permission stays separate from attendance review.
    assert.equal(hasPermission("staff", "manage_staff_shifts", true, true, true), false);
  });

  it("puts every attendance route behind its own permission", () => {
    for (const [method, path] of [["GET", "/staff/attendance"], ["POST", "/staff/attendance/check-in"],
      ["POST", "/staff/attendance/shift_s1/check-out"]]) {
      assert.equal(endpointAccess(method!, path!)?.permission, "record_own_attendance", `${method} ${path}`);
    }
    for (const [method, path] of [["GET", "/admin/staff-attendance"], ["GET", "/admin/staff-attendance/review"],
      ["GET", "/admin/staff-attendance/shift_s1/history"],
      ["POST", "/admin/staff-attendance/shift_s1/resolve-checkout"],
      ["POST", "/admin/staff-attendance/shift_s1/extra-hours"], ["GET", "/admin/attendance-exceptions"],
      ["POST", "/admin/attendance-exceptions"], ["POST", "/admin/attendance-exceptions/e1/revoke"]]) {
      assert.equal(endpointAccess(method!, path!)?.permission, "review_staff_attendance", `${method} ${path}`);
    }
    for (const [method, path] of [["PATCH", "/staff/attendance/shift_s1"], ["DELETE", "/staff/attendance/shift_s1"],
      ["POST", "/staff/attendance/shift_s1/resolve-checkout"], ["POST", "/staff/attendance/shift_s1/extra-hours"],
      ["GET", "/staff/attendance/shift_s1"],
      ["GET", "/staff/attendance/shift_s1/history"], ["POST", "/staff/attendance-exceptions"]]) {
      assert.equal(endpointAccess(method!, path!), null, `${method} ${path}`);
    }
    // Unlisted admin paths still fall back to an admin-only permission, never to staff.
    for (const [method, path] of [["PATCH", "/admin/staff-attendance/shift_s1"],
      ["DELETE", "/admin/attendance-exceptions/e1"]]) {
      const permission = endpointAccess(method!, path!)?.permission;
      assert(permission === undefined || !hasPermission("staff", permission, true, true, true), `${method} ${path}`);
    }
  });

  it("audits each change by identifier", () => {
    for (const action of ["attendance.checked_in", "attendance.checked_out", "attendance.checkout_resolved",
      "attendance.extra_hours_approved", "attendance.extra_hours_rejected", "attendance_exception.created",
      "attendance_exception.revoked"]) {
      assert((auditActions as readonly string[]).includes(action), action);
    }
  });
});
