import { FieldPath, Firestore } from "firebase-admin/firestore";
import { consultationState, ConsultationStatus } from "./consultation_scheduling";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePackageService, EffectiveMembershipStatus } from "./package_membership_service";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

export const onboardingStepKeys = [
  "registration", "package", "payment", "intake", "consultation", "plan",
] as const;
export type OnboardingStepKey = typeof onboardingStepKeys[number];
export type OnboardingStepState = "not_started" | "in_progress" | "completed";

export interface OnboardingStep {
  key: OnboardingStepKey;
  label: string;
  state: OnboardingStepState;
  /** True when a staff viewer may not see the underlying record. */
  redacted?: true;
}

export interface ClientOnboardingProgress {
  steps: OnboardingStep[];
  current_step: OnboardingStepKey;
  completed_count: number;
  total: number;
}

export interface OnboardingProgressSummary {
  current_step: OnboardingStepKey;
  current_step_label: string;
  completed_count: number;
  total: number;
}

const labels: Record<OnboardingStepKey, string> = {
  registration: "Registration",
  package: "Package Selected",
  payment: "Payment Verified",
  intake: "Intake Submitted",
  consultation: "Consultation Scheduled",
  plan: "Plan Published",
};

type PlanStatus = "draft" | "submitted" | "returned" | "approved" | "published";

export interface OnboardingFacts {
  /** The client account exists, is active and has the client role. */
  registered: boolean;
  membershipStatus: EffectiveMembershipStatus | "unavailable";
  intakeStatus?: "submitted" | "reviewed" | "information_requested" | null;
  intakeDraft?: boolean;
  planStatuses?: readonly (PlanStatus | "unavailable")[];
  /** False when assigned staff cannot see intake and plan records. */
  shared?: boolean;
  /** The latest scheduled or completed consultation, if one exists. */
  consultationStatus?: ConsultationStatus | null;
}

export function deriveClientOnboardingProgress(facts: OnboardingFacts): ClientOnboardingProgress {
  const shared = facts.shared !== false;
  const steps: OnboardingStep[] = [
    step("registration", facts.registered ? "completed" : "not_started"),
    step("package", membershipState(facts.membershipStatus, "package")),
    step("payment", membershipState(facts.membershipStatus, "payment")),
    step("intake", shared ? intakeState(facts.intakeStatus, facts.intakeDraft) : "not_started", !shared),
    step("consultation", consultationStateFor(facts.consultationStatus)),
    step(
      "plan",
      shared ? planState(facts.planStatuses ?? []) : "not_started",
      !shared,
    ),
  ];
  const current = steps.find(entry => entry.state !== "completed") ?? steps[steps.length - 1];
  return {
    steps,
    current_step: current?.key ?? "registration",
    completed_count: steps.filter(entry => entry.state === "completed").length,
    total: steps.length,
  };
}

export function onboardingProgressSummary(progress: ClientOnboardingProgress): OnboardingProgressSummary {
  return {
    current_step: progress.current_step,
    current_step_label: labels[progress.current_step],
    completed_count: progress.completed_count,
    total: progress.total,
  };
}

function step(
  key: OnboardingStepKey, state: OnboardingStepState, redacted = false,
): OnboardingStep {
  return {
    key, label: labels[key], state,
    ...(redacted ? { redacted: true as const } : {}),
  };
}

function consultationStateFor(status: ConsultationStatus | null | undefined): OnboardingStepState {
  if (status === "scheduled" || status === "completed") return "completed";
  return "not_started";
}

function membershipState(
  status: OnboardingFacts["membershipStatus"], stage: "package" | "payment",
): OnboardingStepState {
  switch (status) {
    case "active":
    case "scheduled":
    case "expired":
      return "completed";
    case "pending":
      return stage === "package" ? "completed" : "in_progress";
    default:
      return "not_started";
  }
}

function intakeState(
  status: OnboardingFacts["intakeStatus"], draft: boolean | undefined,
): OnboardingStepState {
  if (status === "submitted" || status === "reviewed") return "completed";
  if (status === "information_requested" || draft === true) return "in_progress";
  return "not_started";
}

function planState(statuses: readonly (PlanStatus | "unavailable")[]): OnboardingStepState {
  if (statuses.includes("published")) return "completed";
  return statuses.some(status => status !== "unavailable") ? "in_progress" : "not_started";
}

/**
 * Reads the sources for the six onboarding steps. Assigned staff only receive
 * intake and plan states when the client has accepted the privacy policy and
 * enabled nutrition-record sharing, matching the existing assigned-client list.
 */
export async function readClientOnboardingProgress(
  db: Firestore, clientId: string, { assignedStaff = false } = {},
): Promise<ClientOnboardingProgress> {
  const [account, membershipStatus, intake, planStatuses, shared, consultation] = await Promise.all([
    db.collection("users").doc(clientId).get(),
    new FirestorePackageService(db).membershipStatusForDisplay(clientId),
    readIntakeState(db, clientId),
    readPlanStatuses(db, clientId),
    assignedStaff ? sharingEnabled(db, clientId) : Promise.resolve(true),
    consultationState(db, clientId),
  ]);
  const registered = account.exists && account.get("role") === "client" &&
    account.get("account_status") === "active";
  return deriveClientOnboardingProgress({
    registered,
    membershipStatus,
    intakeStatus: intake.status,
    intakeDraft: intake.draft,
    planStatuses,
    shared,
    consultationStatus: consultation,
  });
}

async function readIntakeState(db: Firestore, clientId: string) {
  const [head, draft] = await Promise.all([
    db.collection("client_intakes").doc(clientId).get(),
    db.collection("client_intakes").doc(clientId).collection("private").doc("draft").get(),
  ]);
  const status = head.exists && head.get("client_id") !== undefined && head.get("client_id") !== clientId
    ? null : head.get("status");
  return {
    status: status === "submitted" || status === "reviewed" || status === "information_requested"
      ? status as "submitted" | "reviewed" | "information_requested" : null,
    draft: draft.exists && (draft.get("client_id") === undefined || draft.get("client_id") === clientId),
  };
}

async function readPlanStatuses(db: Firestore, clientId: string): Promise<PlanStatus[]> {
  const snapshot = await db.collection("diet_plans").where("client_id", "==", clientId)
    .orderBy(FieldPath.documentId(), "desc").get();
  const statuses: PlanStatus[] = [];
  for (const doc of snapshot.docs) {
    const status = doc.get("status");
    if (status === "draft" || status === "submitted" || status === "returned" ||
        status === "approved" || status === "published") {
      statuses.push(status);
    }
  }
  return statuses;
}

async function sharingEnabled(db: Firestore, clientId: string): Promise<boolean> {
  const [accepted, preferences] = await Promise.all([
    new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId),
    new FirestorePrivacyPreferencesRepository(db).getForClient(clientId),
  ]);
  return accepted && preferences.shareNutritionRecords;
}

/** Shared by the assigned-client list rows. */
export function onboardingFactsFromSummary(input: {
  membershipStatus: EffectiveMembershipStatus | "unavailable";
  intakeStatus?: "submitted" | "reviewed" | "information_requested" | null;
  planStatus?: PlanStatus | "unavailable" | null;
  consultationStatus?: ConsultationStatus | null;
  shared: boolean;
}): OnboardingFacts {
  return {
    registered: true,
    membershipStatus: input.membershipStatus,
    intakeStatus: input.intakeStatus ?? null,
    intakeDraft: false,
    planStatuses: input.planStatus ? [input.planStatus] : [],
    shared: input.shared,
    consultationStatus: input.consultationStatus ?? null,
  };
}
