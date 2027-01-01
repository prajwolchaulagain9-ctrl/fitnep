import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { shiftWindow } from "../src/staff_shifts";

describe("Given a Nepal shift schedule, when shift times are calculated, then overnight work ends the next day", () => {
  // Attendance and lateness are measured from these times. The night shift belongs to the date it starts on.
  it("Given official Nepal shift times, when a night shift is scheduled, then it ends the next day", () => {
    const window = (type: "morning" | "evening" | "night") => {
      const { startsAt, endsAt } = shiftWindow("2027-01-31", type);
      return [startsAt.toISOString(), endsAt.toISOString()];
    };
    // Nepal is UTC+05:45: 7:00 AM is 01:15 UTC.
    assert.deepEqual(window("morning"), ["2027-01-31T01:15:00.000Z", "2027-01-31T09:15:00.000Z"]);
    assert.deepEqual(window("evening"), ["2027-01-31T09:15:00.000Z", "2027-01-31T16:15:00.000Z"]);
    assert.deepEqual(window("night"), ["2027-01-31T16:15:00.000Z", "2027-02-01T00:15:00.000Z"]);
  });
});
