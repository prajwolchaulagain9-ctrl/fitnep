import { DocumentData, FieldPath, Firestore, Transaction } from "firebase-admin/firestore";
import { ClientIntakeStatus, intakeIsComplete, recordedIntakeStatus } from "./client_intake_service";
import { consultationProgress, ConsultationStatus } from "./consultation_scheduling";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { storedTimeMillis } from "./nepal_time";
import { FirestorePackageService, EffectiveMembershipStatus, hasVerifiedPackage } from "./package_membership_service";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

export const onboardingStepKeys = [
  "registration", "package", "payment", "intake", "consultation", "plan",
] as const;
export type OnboardingStepKey = typeof onboardingStepKeys[number];
export type OnboardingStepState = "not_started" | "in_progress" | "completed" | "locked";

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
  package: "Package Selection",
  payment: "Payment",
  intake: "Intake Submission",
  consultation: "Consultation",
  plan: "Diet Plan",
};

export type PlanStatus = "draft" | "submitted" | "returned" | "approved" | "published" | "locked" | "unavailable";

export interface OnboardingFacts {
  /** The client account exists, is active and has the client role. */
  registered: boolean;
  membershipStatus: EffectiveMembershipStatus | "unavailable";
  intakeStatus?: ClientIntakeStatus | null;
  intakeDraft?: boolean;
  planStatuses?: readonly PlanStatus[];
  /** False when assigned staff cannot see intake and plan records. */
  shared?: boolean;
  /** A completed consultation, or a scheduled one if none has been completed. */
  consultationStatus?: ConsultationStatus | null;
}

export function deriveClientOnboardingProgress(facts: OnboardingFacts): ClientOnboardingProgress {
  const shared = facts.shared !== false;
  const paid = facts.registered && hasVerifiedPackage(facts.membershipStatus);
  const intakeDone = paid && intakeIsComplete(facts.intakeStatus);
  const intakeStep = shared && paid ? intakeState(facts.intakeStatus, facts.intakeDraft) : "not_started";
  const consultationStep = paid && (!shared || intakeDone)
    ? consultationStateFor(facts.consultationStatus) : "not_started";
  const planUnlocked = intakeDone && consultationStep === "completed";
  const planStep: OnboardingStepState = !shared ? "not_started"
    : !planUnlocked ? "locked"
    : planState(facts.planStatuses ?? []);
  const steps: OnboardingStep[] = [
    step("registration", facts.registered ? "completed" : "not_started"),
    step("package", membershipState(facts.registered ? facts.membershipStatus : "none", "package")),
    step("payment", membershipState(facts.registered ? facts.membershipStatus : "none", "payment")),
    step("intake", intakeStep, !shared),
    step("consultation", consultationStep),
    step("plan", planStep, !shared),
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
  // A scheduled consultation is not an attended one.
  if (status === "completed") return "completed";
  if (status === "scheduled") return "in_progress";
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

function planState(statuses: readonly PlanStatus[]): OnboardingStepState {
  if (statuses.includes("published")) return "completed";
  return statuses.some(status => status !== "unavailable" && status !== "locked") ? "in_progress" : "not_started";
}

/**
 * Reads the sources for the six onboarding steps. Assigned staff only receive
 * intake and plan states when the client has accepted the privacy policy and
 * enabled nutrition-record sharing, matching the existing assigned-client list.
 */
export async function readClientOnboardingProgress(
  db: Firestore, clientId: string, options: {
    respectSharing?: boolean; transaction?: Transaction;
  } = {},
): Promise<ClientOnboardingProgress> {
  return (await readClientOnboardingOverview(db, clientId, options)).progress;
}

/**
 * Onboarding progress plus the number of diet plans read for it: null when
 * sharing is respected and the client does not share nutrition records.
 */
export async function readClientOnboardingOverview(
  db: Firestore, clientId: string, { respectSharing = false, transaction }: {
    respectSharing?: boolean; transaction?: Transaction;
  } = {},
): Promise<{ progress: ClientOnboardingProgress; planCount: number | null }> {
  if (!transaction) {
    return db.runTransaction(tx => readClientOnboardingOverview(db, clientId, {
      respectSharing, transaction: tx,
    }), { readOnly: true });
  }
  const [account, shared] = await Promise.all([
    transaction.get(db.collection("users").doc(clientId)),
    respectSharing ? onboardingSharingEnabled(db, clientId, transaction) : true,
  ]);
  const [records, plans] = await Promise.all([
    readOnboardingRecords(db, clientId, transaction, shared),
    shared ? readOnboardingPlans(db, clientId, transaction) : [],
  ]);
  const progress = deriveClientOnboardingProgress({
    ...records.facts,
    registered: account.exists && account.get("role") === "client" && account.get("account_status") === "active",
    planStatuses: plans.map(plan => onboardingPlanStatus(plan, records.publicationAfter)),
    shared,
  });
  return { progress, planCount: shared ? plans.length : null };
}

export async function readOnboardingRecords(
  db: Firestore, clientId: string, transaction: Transaction, shared = true, includeDraft = true,
) {
  const intake = db.doc(`client_intakes/${clientId}`);
  const [[head], [draft], membershipStatus] = await Promise.all([
    transaction.getAll(intake, {
      fieldMask: ["client_id", "status", "version", "submitted_at", "updated_at", "review_action", "review_updated_at"],
    }),
    shared && includeDraft ? transaction.getAll(intake.collection("private").doc("draft"), {
      fieldMask: ["client_id"],
    }) : [],
    new FirestorePackageService(db).membershipStatusForDisplay(clientId, transaction, true),
  ]);
  const submission = recordedIntakeStatus(clientId, head?.data());
  const intakeStatus = shared ? submission : null;
  let firstSubmittedAt = submission ? storedTimeMillis(head?.get("submitted_at")) : Infinity;
  const version = head?.get("version");
  if (submission && typeof version === "number" && version > 1) {
    // A later intake revision does not invalidate a consultation after the original submission.
    const prior = await transaction.get(intake.collection("versions").where("version", "<", version)
      .select("client_id", "status", "version", "submitted_at"));
    for (const entry of prior.docs) {
      if (entry.get("client_id") === clientId && entry.id === String(entry.get("version")) &&
          recordedIntakeStatus(clientId, entry.data())) {
        firstSubmittedAt = Math.min(firstSubmittedAt, storedTimeMillis(entry.get("submitted_at")));
      }
    }
  }
  const consultation = await consultationProgress(db, clientId, firstSubmittedAt, transaction);
  const intakeDraft = (draft?.exists === true && draft.get("client_id") === clientId) ||
    (shared && head?.get("status") === "draft" && (head.get("client_id") ?? clientId) === clientId);
  const intakeUpdatedAt = intakeStatus ? Math.max(...["updated_at", "submitted_at", "review_updated_at"]
    .map(field => storedTimeMillis(head?.get(field))).filter(Number.isFinite)) : -Infinity;
  return {
    facts: { membershipStatus, intakeStatus, intakeDraft, consultationStatus: consultation.status },
    intakeUpdatedAt,
    publicationAfter: hasVerifiedPackage(membershipStatus) && intakeIsComplete(intakeStatus)
      ? consultation.completedAt : null,
    /**
     * The completed consultation's stored time (Timestamp or ISO string, unrounded), whatever the
     * current package or intake state (Support Chat history).
     */
    consultationCompleted: consultation.completedStored,
  };
}

export async function readOnboardingPlans(db: Firestore, clientId: string, transaction: Transaction) {
  const query = db.collection("diet_plans").where("client_id", "==", clientId)
    .select("status", "revision", "published.status", "published.created_at", "published.title",
      "published_at", "created_at", "updated_at").orderBy(FieldPath.documentId(), "desc");
  return (await transaction.get(query)).docs;
}

export function publishedDietPlanFields(data: DocumentData, consultationCompletedAt: number | null): DocumentData | null {
  if (consultationCompletedAt === null) return null;
  const publishedHead = data.status === "published" || (data.status === undefined && data.revision === undefined);
  const fields = publishedHead ? data : data.published;
  if (!fields || (!publishedHead && fields.status !== "published")) return null;
  // Old plans without a publication timestamp used the saved snapshot's date.
  const publishedAt = storedTimeMillis(data.published_at ?? fields.created_at ?? data.created_at);
  return publishedAt >= consultationCompletedAt && publishedAt <= Date.now() ? fields : null;
}

export function onboardingPlanStatus(
  plan: { data(): DocumentData }, consultationCompletedAt: number | null,
): PlanStatus {
  const data = plan.data();
  if (publishedDietPlanFields(data, consultationCompletedAt)) return "published";
  return latestPlanStatus(data);
}

export function latestPlanStatus(data: DocumentData): PlanStatus {
  const status = data.status;
  if (status === "draft" || status === "submitted" || status === "returned" || status === "approved") return status;
  return status === "published" || (status === undefined && data.revision === undefined) ? "locked" : "unavailable";
}

export async function onboardingSharingEnabled(db: Firestore, clientId: string, transaction: Transaction): Promise<boolean> {
  const [accepted, preferences] = await Promise.all([
    new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
    new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
  ]);
  return accepted && preferences.shareNutritionRecords;
}
