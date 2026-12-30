import assert from "node:assert/strict";
import { it } from "node:test";

import { AccountInputError } from "../src/account_service";
import { healthSharingChoices } from "../src/audited_health_reads";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { nepalCalendarDate } from "../src/nepal_time";
import { parseStepGoalInput, stepGoalView } from "../src/step_goals";

it("accepts whole goals from 500 to 50,000 steps with a revision only", () => {
  for (const goal_steps of [500, 8_000, 50_000]) {
    assert.deepEqual(parseStepGoalInput({ goal_steps, revision: 0 }), { goal_steps, revision: 0 });
  }
  for (const goal_steps of [undefined, null, 0, -1, 499, 50_001, 8000.5, NaN, Infinity, "8000"]) {
    assert.throws(() => parseStepGoalInput({ goal_steps, revision: 0 }), AccountInputError);
  }
  for (const revision of [undefined, -1, 1.5, "0"]) {
    assert.throws(() => parseStepGoalInput({ goal_steps: 8_000, revision }), AccountInputError);
  }
  for (const extra of ["client_id", "effective_from", "steps"]) {
    assert.throws(() => parseStepGoalInput({ goal_steps: 8_000, revision: 0, [extra]: "x" }), AccountInputError);
  }
});

it("has no default goal and never shows a damaged one", () => {
  const none = { today: "2026-12-29", goal_steps: null, effective_from: null };
  assert.deepEqual(stepGoalView(undefined, "2026-12-29"), { ...none, revision: 0 });
  assert.deepEqual(stepGoalView({ goal_steps: 12, effective_from: "2026-12-28", revision: 3 }, "2026-12-29"),
    { ...none, revision: 3 });
});

it("starts the Nepal day at 18:15 UTC all year, with no daylight-saving change", () => {
  for (const [before, after] of [["2026-01-01", "2026-01-02"], ["2026-03-29", "2026-03-30"],
    ["2026-07-01", "2026-07-02"], ["2026-10-25", "2026-10-26"], ["2026-12-31", "2027-01-01"]]) {
    const midnight = Date.parse(`${before}T18:15:00.000Z`);
    assert.equal(nepalCalendarDate(midnight - 1), before);
    assert.equal(nepalCalendarDate(midnight), after);
  }
});

it("opens the goal routes to clients only", () => {
  for (const method of ["GET", "PUT"]) {
    const access = endpointAccess(method, "/clients/a/step-goal")!;
    assert.equal(access.recordId, "a");
    for (const role of userRoles) assert.equal(hasPermission(role, access.permission), role === "client");
  }
  assert.equal(endpointAccess("DELETE", "/clients/a/step-goal"), null);
  assert.equal(healthSharingChoices["step-goal"], "shareActivityData");
});
