import assert from "node:assert/strict";
import { test } from "node:test";
import { canComplete, parseFollowUp } from "../src/follow_ups";

const input = { source: "client", description: " Call back ", due_at: "2026-12-21T12:00:00.000Z" };
test("requires one destination and a real due date, ignores forged completion fields", () => {
  const direct = { ...input, assignee_id: "one" };
  for (const invalid of [input, { ...direct, queue: "staff" }, { ...direct, description: " " },
    { ...direct, due_at: "2026-02-30T12:00:00.000Z" }]) assert.throws(() => parseFollowUp(invalid));
  assert.deepEqual(parseFollowUp({ ...direct, completed_by: "other" }),
    { ...direct, description: "Call back", queue: null });
});

test("only queued work passes to another authorized staff member", () => {
  const next = { uid: "two", role: "staff" } as const;
  const queue = parseFollowUp({ ...input, queue: "staff" });
  assert.equal(canComplete(next, queue), true);
  assert.equal(canComplete({ ...next, role: "dietitian" }, queue), false);
  assert.equal(canComplete(next, parseFollowUp({ ...input, assignee_id: "one" })), false);
});
