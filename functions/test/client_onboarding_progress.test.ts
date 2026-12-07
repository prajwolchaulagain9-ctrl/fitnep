import assert from "node:assert/strict";
import { it } from "node:test";
import { deriveClientOnboardingProgress } from "../src/client_onboarding_progress";

it("starts a new client at package selection", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "none",
  });
  assert.deepEqual(progress.steps.map(step => step.state), [
    "completed", "not_started", "not_started", "not_started", "not_started", "locked",
  ]);
  assert.equal(progress.current_step, "package");
  assert.equal(progress.completed_count, 1);
  assert.equal(progress.total, 6);
});

it("separates package selection from payment verification while pending", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "pending",
  });
  assert.equal(progress.steps[1]!.state, "completed");
  assert.equal(progress.steps[2]!.state, "in_progress");
  assert.equal(progress.current_step, "payment");
});

it("treats an active membership as package and payment completed", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "active",
    intakeStatus: "submitted",
    planStatuses: ["approved"],
  });
  assert.equal(progress.steps[1]!.state, "completed");
  assert.equal(progress.steps[2]!.state, "completed");
  assert.equal(progress.steps[3]!.state, "completed");
  // A plan cannot progress before the consultation is completed.
  assert.equal(progress.steps[5]!.state, "locked");
  assert.equal(progress.current_step, "consultation");
  assert.equal(progress.completed_count, 4);
});

it("marks a saved draft as intake in progress and a resubmission request too", () => {
  const draft = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeDraft: true,
  });
  assert.equal(draft.steps[3]!.state, "in_progress");
  const requested = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: "information_requested",
  });
  assert.equal(requested.steps[3]!.state, "in_progress");
});

it("completes the plan step only for a published plan after intake and consultation", () => {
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

it("locks the plan when the intake was never submitted", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: null,
    consultationStatus: "completed", planStatuses: ["published"],
  });
  assert.equal(progress.steps[3]!.state, "not_started");
  assert.equal(progress.steps[5]!.state, "locked");
  assert.equal(progress.current_step, "intake");
  assert.notEqual(progress.completed_count, progress.total);
});

it("locks the plan when the consultation was never completed", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: "submitted",
    consultationStatus: null, planStatuses: ["published"],
  });
  assert.equal(progress.steps[4]!.state, "not_started");
  assert.equal(progress.steps[5]!.state, "locked");
  assert.equal(progress.current_step, "consultation");
});

it("redacts intake and plan for assigned staff without sharing consent", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "active",
    intakeStatus: "submitted",
    planStatuses: ["published"],
    shared: false,
  });
  assert.equal(progress.steps[3]!.redacted, true);
  assert.equal(progress.steps[3]!.state, "not_started");
  assert.equal(progress.steps[5]!.redacted, true);
  assert.equal(progress.steps[5]!.state, "not_started");
  assert.equal(progress.current_step, "intake");
});

it("keeps consultation in progress until it is actually completed", () => {
  const scheduled = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "active",
    intakeStatus: "submitted",
    planStatuses: ["published"],
    consultationStatus: "scheduled",
  });
  assert.equal(scheduled.steps[4]!.state, "in_progress");
  assert.equal(scheduled.steps[5]!.state, "locked");
  assert.equal(scheduled.current_step, "consultation");
  assert.equal(scheduled.completed_count, 4);

  const completed = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "active",
    intakeStatus: "submitted",
    planStatuses: ["published"],
    consultationStatus: "completed",
  });
  assert.equal(completed.steps[4]!.state, "completed");
  assert.equal(completed.steps[5]!.state, "completed");
  assert.equal(completed.completed_count, 6);

  const cancelled = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", consultationStatus: null,
  });
  assert.equal(cancelled.steps[4]!.state, "not_started");
});
