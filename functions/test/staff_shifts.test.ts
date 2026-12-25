import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { maxShiftRangeDays, parseShiftInput, parseShiftRange, publicShift, shiftWindow } from "../src/staff_shifts";

const input = (overrides: Record<string, unknown> = {}) =>
  ({ staff_id: "staff-a", date: "2027-01-31", shift_type: "morning", ...overrides });

describe("staff shift schedule", () => {
  it("uses the official Nepal times, and ends the night shift the next day", () => {
    const window = (type: "morning" | "evening" | "night") => {
      const { startsAt, endsAt } = shiftWindow("2027-01-31", type);
      return [startsAt.toISOString(), endsAt.toISOString()];
    };
    // Nepal is UTC+05:45: 7:00 AM is 01:15 UTC.
    assert.deepEqual(window("morning"), ["2027-01-31T01:15:00.000Z", "2027-01-31T09:15:00.000Z"]);
    assert.deepEqual(window("evening"), ["2027-01-31T09:15:00.000Z", "2027-01-31T16:15:00.000Z"]);
    assert.deepEqual(window("night"), ["2027-01-31T16:15:00.000Z", "2027-02-01T00:15:00.000Z"]);
  });

  it("accepts only a staff ID, a real calendar date and an official shift", () => {
    assert.deepEqual(parseShiftInput(input()), { staffId: "staff-a", date: "2027-01-31", shiftType: "morning" });
    assert.equal(parseShiftInput(input({ date: "2028-02-29" })).date, "2028-02-29");
    for (const overrides of [
      { staff_id: undefined }, { staff_id: "" }, { staff_id: "a/b" }, { staff_id: 4 },
      { date: undefined }, { date: "2027-02-29" }, { date: "2027-13-01" }, { date: "31-01-2027" },
      { date: "2027-01-31T00:00:00Z" }, { date: 20270131 },
      { shift_type: undefined }, { shift_type: "afternoon" }, { shift_type: "Morning" }, { shift_type: "toString" },
    ]) {
      assert.throws(() => parseShiftInput(input(overrides)), AccountInputError, JSON.stringify(overrides));
    }
  });

  it("limits the listed period", () => {
    assert.deepEqual(parseShiftRange({ from: "2027-01-01", to: "2027-01-01" }),
      { from: "2027-01-01", to: "2027-01-01" });
    assert.equal(maxShiftRangeDays, 31);
    assert.equal(parseShiftRange({ from: "2027-01-01", to: "2027-01-31" }).to, "2027-01-31");
    for (const query of [{}, { from: "2027-01-01" }, { from: "2027-01-02", to: "2027-01-01" },
      { from: "2027-01-01", to: "2027-02-01" }, { from: ["2027-01-01"], to: "2027-01-02" }]) {
      assert.throws(() => parseShiftRange(query), AccountInputError, JSON.stringify(query));
    }
  });

  it("allows changes only until the exact start of a scheduled shift", () => {
    const { startsAt, endsAt } = shiftWindow("2027-01-31", "morning");
    const canChange = (now: number, status = "scheduled") => publicShift("s1", { staff_id: "staff-a", date: "2027-01-31",
      shift_type: "morning", starts_at: Timestamp.fromDate(startsAt), ends_at: Timestamp.fromDate(endsAt), status,
      revision: 1, request_fingerprint: "private" }, Timestamp.fromMillis(now), { name: "Staff A", active: true });
    assert.equal(canChange(startsAt.getTime() - 1).can_change, true);
    assert.equal(canChange(startsAt.getTime()).can_change, false);
    assert.equal(canChange(startsAt.getTime() - 1, "cancelled").can_change, false);
    assert(!JSON.stringify(canChange(0)).includes("private"));
  });

  it("gives the schedule to admins only and audits each change", () => {
    for (const role of userRoles) assert.equal(hasPermission(role, "manage_staff_shifts"), role === "admin");
    // No staff grant adds it.
    assert.equal(hasPermission("staff", "manage_staff_shifts", true, true, true), false);
    for (const [method, path] of [["GET", "/admin/staff-shifts"], ["POST", "/admin/staff-shifts"],
      ["PATCH", "/admin/staff-shifts/s1"], ["POST", "/admin/staff-shifts/s1/cancel"]]) {
      assert.equal(endpointAccess(method!, path!)?.permission, "manage_staff_shifts", `${method} ${path}`);
    }
    assert.equal(endpointAccess("DELETE", "/admin/staff-shifts/s1"), null);
    // Staff read the team schedule through their own workspace permission, and only read it.
    for (const role of userRoles) assert.equal(hasPermission(role, "view_staff_dashboard"), role === "staff");
    assert.equal(endpointAccess("GET", "/staff/shifts")?.permission, "view_staff_dashboard");
    for (const [method, path] of [["POST", "/staff/shifts"], ["PATCH", "/staff/shifts/s1"],
      ["DELETE", "/staff/shifts/s1"], ["POST", "/staff/shifts/s1/cancel"], ["GET", "/staff/shifts/s1"]]) {
      assert.equal(endpointAccess(method!, path!), null, `${method} ${path}`);
    }
    for (const action of ["staff_shift.created", "staff_shift.updated", "staff_shift.cancelled"]) {
      assert((auditActions as readonly string[]).includes(action), action);
    }
  });
});
