import assert from "node:assert/strict";
import { it } from "node:test";
import { deriveClientOnboardingProgress } from "../src/client_onboarding_progress";

// Onboarding is finished when the client can really use a plan. A plan still in review is not one.
it("Given intake and consultation progress, when the plan step is evaluated, then only a published plan completes it", () => {
  const published = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: "reviewed",
    consultationStatus: "completed",
    planStatuses: ["published", "draft"],
  });
  assert.equal(published.steps[5]!.state, "completed");
  assert.equal(published.current_step, "plan");
  assert.equal(published.completed_count, 6);

  // A draft still in review never completes the plan stage.
  const draft = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: "reviewed",
    consultationStatus: "completed", planStatuses: ["draft"],
  });
  assert.equal(draft.steps[5]!.state, "in_progress");
  assert.equal(draft.completed_count, 5);
});
