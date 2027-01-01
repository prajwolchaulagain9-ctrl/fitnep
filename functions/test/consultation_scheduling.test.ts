import assert from "node:assert/strict";
import { it } from "node:test";
import { parseConsultationInput } from "../src/consultation_scheduling";

const now = new Date("2026-12-01T09:00:00.000Z");

// Appointments are chosen in Nepal time (UTC+05:45). A wrong conversion moves them by hours, here even into
// another year.
it("Given a Nepal offset, when a consultation is scheduled, then the UTC instant is correct", () => {
  // 2027-01-01 00:15 in Nepal is 2026-12-31 18:30 UTC.
  const parsed = parseConsultationInput({
    scheduled_at: "2027-01-01T00:15:00+05:45",
  }, now);
  assert.equal(parsed.scheduledAt.toISOString(), "2026-12-31T18:30:00.000Z");
});
