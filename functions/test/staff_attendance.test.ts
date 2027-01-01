import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { attendanceRules, attendanceTimes } from "../src/staff_attendance";
import { shiftWindow } from "../src/staff_shifts";

// Attendance rules (US56 Task 3A) as pure calculations. Times are Nepal time.
const { startsAt, endsAt } = shiftWindow("2027-02-01", "morning"); // 07:00 to 15:00
const start = startsAt.getTime(), end = endsAt.getTime();
const minute = 60_000, second = 1_000;

describe("Given a shift start time, when staff check in, then arrival time determines punctuality", () => {
  it("Given a scheduled start, when staff check in, then earlier arrivals are early and the first ten minutes count as on time", () => {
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
});
