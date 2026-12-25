import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { it } from "node:test";
import { hasPermission, PermissionDeniedError } from "../src/authorization_policy";
import { countFinished, dietitianTaskSummary, nepalPeriodStarts } from "../src/dietitian_task_summary";
import { endpointAccess } from "../src/endpoint_access";

it("starts days and months at Nepal midnight", () => {
  // 18:14:59 UTC is still 31 December in Nepal; one second later it is 1 January 2027.
  const before = nepalPeriodStarts(Date.parse("2026-12-31T18:14:59.000Z"));
  assert.deepEqual(before, { date: "2026-12-31", day: Date.parse("2026-12-30T18:15:00Z"), month: Date.parse("2026-11-30T18:15:00Z") });
  const after = nepalPeriodStarts(Date.parse("2026-12-31T18:15:00.000Z"));
  assert.deepEqual(after, { date: "2027-01-01", day: Date.parse("2026-12-31T18:15:00Z"), month: Date.parse("2026-12-31T18:15:00Z") });
});

it("counts each finished thing once, from the start of the period until now", () => {
  const finished = [{ key: "a", at: 10 }, { key: "a", at: 12 }, { key: "b", at: 9 }, { key: "c", at: 21 }, { key: "d", at: NaN }];
  assert.equal(countFinished(finished, 10, 20), 1);
  assert.equal(countFinished(finished, 9, 20), 2);
  assert.equal(countFinished(finished, 9, 21), 3);
  assert.equal(countFinished([], 0, 20), 0);
});

it("is for dietitians only, and refuses others before reading anything", async () => {
  assert.equal(endpointAccess("GET", "/dietitian/task-summary")?.permission, "view_dietitian_dashboard");
  assert.equal(endpointAccess("POST", "/dietitian/task-summary"), null);
  const db = new Proxy({}, { get() { throw new Error("Firestore must not be read"); } }) as never;
  const audit = { append: async () => { throw new Error("No audit event for a refused role"); } };
  for (const role of ["client", "staff", "admin"] as const) {
    assert.equal(hasPermission(role, "view_dietitian_dashboard", true, true, true), false, role);
    await assert.rejects(dietitianTaskSummary(db, { uid: role, role }, "request-1", 0, audit), PermissionDeniedError);
  }
});

it("declares the composite index each query needs, which the emulator does not check", () => {
  const { indexes } = JSON.parse(readFileSync("../firestore.indexes.json", "utf8")) as {
    indexes: { collectionGroup: string; queryScope: string; fields: { fieldPath: string; order: string }[] }[] };
  for (const [collection, ...fields] of [["audit_events", "actor_id", "action", "occurred_at"],
    ["consultations", "completed_by", "completed_at"], ["tasks", "completed_by", "completed_at"]]) {
    assert(indexes.some(index => index.collectionGroup === collection && index.queryScope === "COLLECTION" &&
      JSON.stringify(index.fields) === JSON.stringify(fields.map(fieldPath => ({ fieldPath, order: "ASCENDING" })))), collection);
  }
});
