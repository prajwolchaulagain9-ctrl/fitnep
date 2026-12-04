import assert from "node:assert/strict";
import { it } from "node:test";
import { deriveClientOnboardingProgress } from "../src/client_onboarding_progress";

it("starts a new client at package selection", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "none",
  });
  assert.deepEqual(progress.steps.map(step => step.state), [
    "completed", "not_started", "not_started", "not_started", "not_started", "not_started",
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
  assert.equal(progress.steps[5]!.state, "in_progress");
  // Consultation scheduling comes before plan publication in the journey.
  assert.equal(progress.current_step, "consultation");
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

it("completes the plan step only for a published plan", () => {
  const draft = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", intakeStatus: "reviewed",
    planStatuses: ["published", "draft"],
  });
  assert.equal(draft.steps[5]!.state, "completed");
  assert.equal(draft.current_step, "consultation");
  assert.equal(draft.completed_count, 5);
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

it("makes consultation the current step until it is scheduled", () => {
  const progress = deriveClientOnboardingProgress({
    registered: true,
    membershipStatus: "active",
    intakeStatus: "submitted",
    planStatuses: ["published"],
  });
  const consultation = progress.steps[4]!;
  assert.equal(consultation.key, "consultation");
  assert.equal(consultation.state, "not_started");
  assert.equal(progress.current_step, "consultation");
  assert.equal(progress.completed_count, 5);
});

it("completes the consultation step once it is scheduled or completed", () => {
  for (const status of ["scheduled", "completed"] as const) {
    const progress = deriveClientOnboardingProgress({
      registered: true,
      membershipStatus: "active",
      intakeStatus: "submitted",
      planStatuses: ["published"],
      consultationStatus: status,
    });
    assert.equal(progress.steps[4]!.state, "completed");
    assert.equal(progress.completed_count, 6);
    assert.equal(progress.current_step, "plan");
  }
  const cancelled = deriveClientOnboardingProgress({
    registered: true, membershipStatus: "active", consultationStatus: null,
  });
  assert.equal(cancelled.steps[4]!.state, "not_started");
});
