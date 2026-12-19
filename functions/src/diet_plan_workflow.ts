import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { DocumentData, DocumentReference, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, assignmentIncludesActor,
  getCurrentAssignment, identifier } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { dietPlanAllergenKey, dietPlanChecks, dietPlanConflictMatches, DietaryTag, dietaryTags,
  PlanFood as DayFood } from "./diet_plan_conflicts";
import { AuthenticatedUser } from "./domain";
import { parseIntake } from "./firestore_client_intake_repository";
import { ClientIntakeError, intakeIsComplete } from "./client_intake_service";
import { publishedDietPlanFields, readOnboardingRecords } from "./client_onboarding_progress";
import { parsePlanFoodSelections, PlanFoodItem, planFoodAllergenTags, planFoodDietaryTag,
  resolvePlanFoodItems } from "./food_catalogue";
import { isCataloguePlanDays, parsePlanDays, planDayFoodItems, planDaySelections,
  PlanDay as CataloguePlanDay, resolvePlanDays } from "./diet_plan_days";
import { customFoodsForPlan } from "./custom_foods";
import { checkedPlanFoods, PlanFood, planFoodAcknowledgements, planFoodIds } from "./meal_plan_foods";
import { advanceMealReminderRevision } from "./meal_reminder_revision";
import { prepareSupportChatUnlock } from "./support_chat_unlock";
import { hasStaffReviewer } from "./plan_review_notifications";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { hasVerifiedPackage } from "./package_membership_service";
import { foodsMatchingReportedAllergies, typedAllergenMentions, typedTextMatchesReportedAllergies } from "./plan_food_allergies";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { storedTimeMillis } from "./nepal_time";

// Assigned staff can return submitted plans or publish them directly.
// Plans approved under the earlier workflow can still be published.
const transitions = {
  submit: { from: ["draft"], to: "submitted", role: "dietitian", event: "plan.submitted" },
  return: { from: ["submitted"], to: "returned", role: "staff", event: "plan.returned" },
  publish: { from: ["submitted", "approved"], to: "published", role: "staff", event: "plan.published" },
} as const;
const missingReviewer = "This client has no staff member to review the plan. " +
  "Ask an admin to add one to the care team, then submit again.";

function assertTransitionRole(role: AuthenticatedUser["role"],
  transition: typeof transitions[keyof typeof transitions] | undefined) {
  if (role !== (transition?.role ?? "dietitian")) throw new PermissionDeniedError();
}

export function planSubmissionTime(plan: DocumentData): Timestamp | undefined {
  const value = plan.submitted_at ?? (plan.status === "submitted" ? plan.updated_at ?? plan.created_at : undefined);
  if (value instanceof Timestamp) return value;
  if (typeof value === "string" && Number.isFinite(Date.parse(value))) {
    return Timestamp.fromMillis(Date.parse(value));
  }
  return undefined;
}

function reviewMetadata(status: string, actor: AuthenticatedUser, version: number, at: FieldValue) {
  if (status === "approved") return { reviewed_by_id: actor.uid, reviewed_by_name: actor.displayName,
    reviewed_at: at, reviewed_version: version };
  if (status === "returned") return { returned_by_id: actor.uid, returned_by_name: actor.displayName,
    returned_at: at, returned_version: version };
  return {};
}

export function planReviewDecisionRef(plan: DocumentReference, version: number) {
  return plan.collection("review_decisions").doc(String(version));
}

function recordPlanReview(transaction: Transaction, plan: DocumentReference, clientId: string, version: number,
  status: string, reason: string | null, reviewer: ReturnType<typeof reviewMetadata>) {
  if (status !== "approved" && status !== "returned") return;
  transaction.create(planReviewDecisionRef(plan, version), {
    plan_id: plan.id, client_id: clientId, version, status, return_reason: reason, ...reviewer,
  });
}

export async function readPlanVersionDecisions(transaction: Transaction, plan: DocumentReference, clientId: string,
  snapshots: DocumentData[]) {
  if (snapshots.length === 0) return [];
  const versions = snapshots.map(snapshot => snapshot.version ?? 1);
  const decisions = await transaction.getAll(...versions.map(version => planReviewDecisionRef(plan, version)));
  return decisions.map((doc, index) => {
    const decision = doc.data();
    if (!decision || decision.plan_id !== plan.id || decision.client_id !== clientId ||
        decision.version !== versions[index] || (decision.status !== "approved" && decision.status !== "returned")) {
      return undefined;
    }
    const returned = decision.status === "returned";
    const at = returned ? decision.returned_at : decision.reviewed_at;
    const name = returned ? decision.returned_by_name : decision.reviewed_by_name;
    const id = returned ? decision.returned_by_id : decision.reviewed_by_id;
    const comment = typeof decision.return_reason === "string" ? decision.return_reason : null;
    return {
      status: decision.status,
      decided_at: at instanceof Timestamp ? at.toDate().toISOString() : null,
      decided_by_id: typeof id === "string" ? id : null,
      decided_by_name: typeof name === "string" ? name : null,
      comments: comment,
      ...(returned && comment !== null ? { reason: comment } : {}),
    };
  });
}

const planDayCount = 15;
type PlanDay = { meals: { food_ids: string[] }[] };

/**
 * A published plan is the final onboarding stage. It may only be published
 * once the client has actually submitted the health intake and completed a
 * consultation; earlier stages are never advanced by publishing.
 */
export async function planPublishBlocker(
  db: Firestore, transaction: Transaction, clientId: string,
): Promise<string | null> {
  const { facts, publicationAfter } = await readOnboardingRecords(db, clientId, transaction, true, false);
  if (publicationAfter !== null) return null;
  if (!hasVerifiedPackage(facts.membershipStatus)) {
    return "Verify the client's package payment before publishing their plan.";
  }
  const intakeDone = intakeIsComplete(facts.intakeStatus);
  const consultationDone = facts.consultationStatus === "completed";
  if (!intakeDone && !consultationDone) {
    return "This client cannot receive a published plan yet. The health intake must be submitted and the consultation completed first.";
  }
  if (!intakeDone) {
    return "This client cannot receive a published plan yet. Their health intake has not been submitted.";
  }
  return "This client cannot receive a published plan yet. Their consultation has not been completed.";
}

export class PlanAlreadySubmittedError extends Error {
  constructor() { super("This diet plan has already been submitted for review."); }
}

// Two plan documents are supported: catalogue plans (food ids scheduled across
// meal days, with revisions, version history and restore) and structured
// 15-day plans (free-text foods with portions and written acknowledgements).
// The stored document decides which workflow owns an existing plan.
export async function writeDietPlan(
  db: Firestore, actor: AuthenticatedUser, clientId: string, planId: string | undefined,
  input: Record<string, unknown>, correlationId: string, restoreVersion?: number,
) {
  let structured = input.days !== undefined || input.food_items !== undefined;
  if (!structured && restoreVersion === undefined && planId !== undefined) {
    const stored = (await db.collection("diet_plans").doc(planId).get()).data();
    structured = stored !== undefined && (stored.days !== undefined || stored.food_items !== undefined);
  }
  if (structured && restoreVersion === undefined) {
    return writeStructuredDietPlan(db, actor, clientId, planId, input, correlationId);
  }
  return writeCatalogueDietPlan(db, actor, clientId, planId, input, correlationId, restoreVersion);
}

export function publicDietPlan(
  id: string, data: DocumentData, owner: boolean, publicationAfter?: number | null,
) {
  const published = publishedDietPlanFields(data, publicationAfter ?? null);
  const fields = owner ? published : data;
  if (!fields) return null;
  const snapshot = dietPlanSnapshot(id, fields, owner, data.created_at);
  const publishedAt = storedTimeMillis(data.published_at);
  if (owner) {
    const savedAt = storedTimeMillis(fields.created_at ?? data.created_at);
    return { ...snapshot,
      created_at: Number.isFinite(savedAt) ? new Date(savedAt).toISOString() : null,
      ...(Number.isFinite(publishedAt) ? { published_at: new Date(publishedAt).toISOString() } : {}) };
  }
  return { ...snapshot,
    revision: data.revision ?? data.version ?? 1,
    ...(Number.isFinite(publishedAt) ? { published_at: new Date(publishedAt).toISOString() } : {}),
    ...(publicationAfter !== undefined && snapshot.status === "published" && !published
      ? { publication_locked: true } : {}),
    ...(data.status !== "draft" ? { submitted_at: planSubmissionTime(data)?.toDate().toISOString() ?? null } : {}) };
}

function structuredSnapshot(fields: DocumentData, owner: boolean) {
  return {
    ...(fields.days === undefined ? {} : { days: owner ? clientVisibleDays(fields.days) : fields.days }),
    ...(fields.food_items === undefined ? {} : {
      food_items: owner ? clientVisibleFoodItems(fields.food_items) : fields.food_items,
    }),
  };
}

export function dietPlanSnapshot(id: string, data: DocumentData, owner = false, createdAt = data.created_at) {
  return { id, title: data.title, description: data.description, dietitian_name: data.dietitian_name,
    foods: ((data.foods ?? []) as PlanFood[]).map(food => owner ? { id: food.id, name: food.name } : food),
    ...(data.meal_days === undefined ? {} : { meal_days: data.meal_days }),
    ...structuredSnapshot(data, owner),
    status: data.status ?? "published", version: isSavedPlanVersion(data) ? data.version ?? 1 : null,
    ...(Number.isSafeInteger(data.previous_version) ? { previous_version: data.previous_version as number } : {}),
    ...(!owner && data.updated_at instanceof Timestamp
      ? { updated_at: data.updated_at.toDate().toISOString() } : {}),
    ...(owner ? {} : { return_reason: data.return_reason ?? null }),
    ...(owner || data.revision_reason === undefined ? {} : { revision_reason: data.revision_reason }),
    ...(!owner && data.reviewed_by_name && (data.reviewed_version ?? data.version) === data.version ? {
      reviewed_by_name: data.reviewed_by_name,
      reviewed_at: data.reviewed_at instanceof Timestamp ? data.reviewed_at.toDate().toISOString() : null } : {}),
    ...(!owner && data.returned_by_name && (data.returned_version ?? data.version) === data.version ? {
      returned_by_name: data.returned_by_name,
      returned_at: data.returned_at instanceof Timestamp ? data.returned_at.toDate().toISOString() : null } : {}),
    created_at: createdAt instanceof Timestamp ? createdAt.toDate().toISOString() : null };
}

export function isSavedPlanVersion(data: DocumentData) {
  return data.status !== "draft" || Number.isSafeInteger(data.previous_version) ||
    Number.isSafeInteger(data.restored_from_version) ||
    data.days !== undefined || data.food_items !== undefined;
}

export function dietPlanSubmission(data: DocumentData | undefined, actor: AuthenticatedUser, planId: string, clientId: string) {
  if (data?.status !== "submitted" || data.plan_id !== planId || data.client_id !== clientId ||
      typeof data.submission_id !== "string" || !(data.created_at instanceof Timestamp)) return {};
  if (actor.role !== "staff" && actor.role !== "admin" &&
      (actor.role !== "dietitian" || data.saved_by_id !== actor.uid)) return {};
  return { submission: {
    submission_id: data.submission_id, plan_id: planId, client_id: clientId, client_name: data.client_name,
    dietitian_id: data.saved_by_id, dietitian_name: data.saved_by_name, previous_status: data.previous_status,
    new_status: data.status, submitted_at: data.created_at.toDate().toISOString(),
  } };
}

/** Audit metadata for a saved version, independent of its current review status. */
export function planVersionSubmission(planId: string, clientId: string, data: DocumentData) {
  if (typeof data.submission_id !== "string" || !data.submission_id) return {};
  const submittedAt = data.submitted_at instanceof Timestamp ? data.submitted_at
    : data.created_at instanceof Timestamp ? data.created_at : undefined;
  return { submission: {
    submission_id: data.submission_id,
    plan_id: planId,
    client_id: clientId,
    client_name: typeof data.client_name === "string" ? data.client_name : null,
    dietitian_id: typeof data.saved_by_id === "string" ? data.saved_by_id
      : typeof data.dietitian_id === "string" ? data.dietitian_id : null,
    dietitian_name: typeof data.saved_by_name === "string" ? data.saved_by_name
      : typeof data.dietitian_name === "string" ? data.dietitian_name : null,
    previous_status: typeof data.previous_status === "string" ? data.previous_status : null,
    new_status: "submitted",
    submitted_at: submittedAt?.toDate().toISOString() ?? null,
  } };
}

export function legacyPublishedSnapshot(data: DocumentData) {
  if (data.revision !== undefined) return undefined;
  const published = data.published ?? (data.status === undefined || data.status === "published" ? data : undefined);
  if (!published) return undefined;
  return { title: published.title ?? "", description: published.description ?? "",
    dietitian_name: published.dietitian_name ?? "", foods: published.foods ?? [],
    ...(published.meal_days === undefined ? {} : { meal_days: published.meal_days }),
    ...structuredSnapshot(published, false),
    status: "published", version: (published.version ?? 1) as number,
    created_at: data.published_at ?? data.created_at ?? null };
}

export async function readPlanVersionAttribution(
  transaction: Transaction, plan: DocumentReference, clientId: string, snapshots: DocumentData[],
) {
  const missing = new Map<number, string>();
  for (const snapshot of snapshots) {
    if (!snapshot.saved_by_name || !snapshot.saved_by_id || !(snapshot.created_at instanceof Timestamp)) {
      missing.set(snapshot.version ?? 1, (snapshot.status ?? "published") === "published" ? "plan.published" : "plan.submitted");
    }
  }
  const audited = new Map<number, { id: string | null; name: string; at: Timestamp }>();
  const versions = [...missing.keys()];
  for (let offset = 0; offset < versions.length; offset += 30) {
    const events = await transaction.get(plan.firestore.collection("audit_events")
      .where("target_id", "==", plan.id).where("version", "in", versions.slice(offset, offset + 30))
      .select("version", "client_id", "target_type", "outcome", "action", "actor_role", "actor_id", "actor_name", "occurred_at"));
    for (const event of events.docs) {
      const data = event.data();
      if (data.client_id !== clientId || data.target_type !== "plan" || data.outcome !== "succeeded" ||
          data.action !== missing.get(data.version) ||
          (data.actor_role !== "dietitian" &&
            !(["staff", "admin"].includes(data.actor_role) && data.action === "plan.published")) ||
          typeof data.actor_name !== "string" || !(data.occurred_at instanceof Timestamp)) continue;
      const prior = audited.get(data.version);
      if (!prior || data.occurred_at.toMillis() > prior.at.toMillis()) {
        audited.set(data.version, {
          id: typeof data.actor_id === "string" ? data.actor_id : null,
          name: data.actor_name,
          at: data.occurred_at,
        });
      }
    }
  }
  return snapshots.map(snapshot => {
    const event = audited.get(snapshot.version ?? 1);
    const savedAt = event?.at ?? snapshot.created_at;
    const savedById = typeof snapshot.saved_by_id === "string" ? snapshot.saved_by_id : event?.id ?? null;
    const savedByName = snapshot.saved_by_name || event?.name || snapshot.dietitian_name || null;
    // Attribute the version to the person who actually saved/submitted it.
    // snapshot.dietitian_id is the assigned care scope and can differ between
    // legacy snapshots and their preserved copies.
    const dietitianId = savedById;
    const dietitianName = savedByName;
    return {
      saved_by_id: savedById,
      saved_by_name: savedByName,
      dietitian_id: dietitianId,
      dietitian_name: dietitianName,
      saved_at: savedAt instanceof Timestamp ? savedAt.toDate().toISOString() : null,
      ...(Number.isSafeInteger(snapshot.restored_from_version) ? {
        restored_from_version: snapshot.restored_from_version as number,
      } : {}),
    };
  });
}

async function writeCatalogueDietPlan(
  db: Firestore, actor: AuthenticatedUser, clientId: string, planId: string | undefined,
  input: Record<string, unknown>, correlationId: string, restoreVersion?: number,
) {
  const restoring = restoreVersion !== undefined;
  const action = input.action;
  if (action !== undefined && (typeof action !== "string" || !Object.hasOwn(transitions, action) || !planId)) {
    throw new AccountInputError("Choose a valid plan action.");
  }
  const transition = action === undefined ? undefined : transitions[action as keyof typeof transitions];
  assertTransitionRole(actor.role, transition);
  const allowed = restoring ? ["revision"] : transition ? ["action", "revision", "reason"] : ["title", "description", "draft", "revision", "request_id", "revision_reason", "food_ids", "food_acknowledgements", "meal_days"];
  if (Object.keys(input).some(key => !allowed.includes(key)) ||
      (input.draft !== undefined && typeof input.draft !== "boolean") ||
      (input.food_acknowledgements !== undefined && input.draft !== true)) {
    throw new AccountInputError("The plan includes an unsupported field.");
  }
  const title = typeof input.title === "string" ? input.title.trim() : "";
  const description = typeof input.description === "string" ? input.description.trim() : "";
  const requestedFoods = input.food_ids === undefined ? undefined : planFoodIds(input.food_ids);
  const requestedDays = input.meal_days === undefined ? undefined : readPlanDays(input.meal_days);
  const requestedAcknowledgements = planFoodAcknowledgements(input.food_acknowledgements);
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  const requestedRevisionReason = input.revision_reason === undefined ? undefined
    : planText(input.revision_reason, "Reason for revision", 500);
  if ((!restoring && !transition && !completePlan(title, description)) ||
      (action === "return" ? !reason || reason.length > 500 : input.reason !== undefined)) {
    throw new AccountInputError(action === "return" ? "Enter a reason up to 500 characters." : "Supply a title and a diet plan description.");
  }
  if ((planId !== undefined || input.revision !== undefined) &&
      (!Number.isSafeInteger(input.revision) || Number(input.revision) < 1)) {
    throw new AccountInputError("Reload the plan before making changes.");
  }
  const requestId = input.request_id === undefined ? undefined : identifier(input.request_id);
  const scopedId = requestId ? createHash("sha256").update(JSON.stringify([actor.uid, clientId, requestId])).digest("hex") : undefined;
  const plans = db.collection("diet_plans");
  const ref = planId || scopedId ? plans.doc(planId ?? scopedId!) : plans.doc();
  const audit = new FirestoreAuditWriter(db);
  const restoredVersion = await db.runTransaction(async transaction => {
    const [accountDoc, assignment, current] = await Promise.all([
      transaction.get(db.doc(`users/${actor.uid}`)), getCurrentAssignment(db, clientId, transaction), transaction.get(ref),
    ]);
    const account = accountFrom(actor.uid, accountDoc.data());
    if (!accountMatchesActor(account, actor) || !assignment || !assignmentIncludesActor(actor, assignment) ||
        (current.exists && current.get("client_id") !== clientId) || (planId && !current.exists)) {
      throw new PermissionDeniedError();
    }
    assertTransitionRole(account.role, transition);
    const previous = current.data();
    const priorStatus = (previous?.status ?? "published") as string;
    // Restoring an older published snapshot is its own audited workflow, so it
    // keeps working without the revision-reason prompt used by Revise Plan.
    const revisionReason = restoring ? undefined
      : revisionReasonFor(requestedRevisionReason, previous, priorStatus, transition !== undefined);
    // Keep the revision reason on the published snapshot as well; the working
    // head clears it below once readers only need the client-visible plan.
    const snapshotRevisionReason = revisionReason ?? (typeof previous?.revision_reason === "string" &&
      previous.revision_reason.trim() ? previous.revision_reason : undefined);
    const previousFoods: PlanFood[] = previous?.foods ?? [];
    const priorDays = restoring || previous?.meal_days === undefined ? undefined : readPlanDays(previous.meal_days);
    const mealDays = requestedDays ?? priorDays;
    const priorIngredients = new Set(ingredientIds(priorDays));
    const unscheduledFoods = requestedFoods ?? previousFoods.map(food => food.id).filter(id => !priorIngredients.has(id));
    const foodIds = restoring ? [] : planFoodIds([...new Set([...unscheduledFoods, ...ingredientIds(mealDays)])]);
    // Plan writes require the same current consent as opening the plan.
    const [accepted, sharing] = await Promise.all([
      new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
      new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
    ]);
    if (!accepted || !sharing.shareNutritionRecords) throw new PermissionDeniedError();
    const priorVersion = (previous ? previous.version ?? 1 : 0) as number;
    const priorRevision = (previous?.revision ?? priorVersion) as number;
    if (action === "submit" && priorStatus === "submitted") {
      throw new PlanAlreadySubmittedError();
    }
    if (!transition && priorStatus === "submitted") {
      throw new AccountInputError("This diet plan is submitted for review and is read-only.");
    }
    if (!restoring && !transition && input.draft !== true) {
      throw new AccountInputError("Save the plan as a draft and submit it for review.");
    }
    if (!planId && current.exists) return undefined; // Retry of the same scoped creation.
    if (input.revision !== undefined && input.revision !== priorRevision) {
      throw new AccountInputError("This plan changed. Refresh before continuing.");
    }
    if (transition && !(transition.from as readonly string[]).includes(priorStatus)) {
      throw new AccountInputError("This plan status changed. Refresh before continuing.");
    }
    const publishingSubmission = action === "publish" && priorStatus === "submitted";
    const revisedPublication = action === "publish" && (!neverPublished(previous) || snapshotRevisionReason !== undefined);
    if (publishingSubmission && (previous?.saved_by_id ?? previous?.assigned_by_id) === actor.uid) {
      throw new AccountInputError("You cannot approve a plan you authored.");
    }
    if (action === "submit" && !await hasStaffReviewer(db, transaction, assignment)) {
      throw new AccountInputError(missingReviewer);
    }
    if (action === "publish") {
      const blocker = await planPublishBlocker(db, transaction, clientId);
      if (blocker) throw new AccountInputError(blocker);
    }
    // Read before any write; records the first Support Chat unlock with the publication.
    const recordChatUnlock = action === "publish" ? await prepareSupportChatUnlock(db, transaction, clientId) : undefined;
    if (action === "submit" && !completePlan(previous?.title, previous?.description)) {
      throw new AccountInputError("Add a valid title and description before submitting this plan.");
    }
    if (action === "submit") {
      const revisionIssues = revisionSubmissionIssues(previous);
      if (revisionIssues.length) throw new AccountInputError(revisionIssues.join("\n"));
    }
    const versions = ref.collection("versions");
    const legacy = previous && legacyPublishedSnapshot(previous);
    let restored: DocumentData | undefined;
    if (restoring) {
      if (previous?.days !== undefined || previous?.food_items !== undefined) {
        throw new AccountInputError("Open the current plan to revise its saved portions or meals.");
      }
      if (restoreVersion >= priorVersion) throw new AccountInputError("Choose a previous plan version to restore.");
      const stored = (await transaction.get(versions.doc(String(restoreVersion)))).data();
      restored = stored && isSavedPlanVersion(stored) ? stored : legacy?.version === restoreVersion ? legacy : undefined;
      if (!restored || restored.version !== restoreVersion ||
          (restored.client_id !== undefined && restored.client_id !== clientId) ||
          (restored.plan_id !== undefined && restored.plan_id !== ref.id)) {
        throw new AccountInputError("The requested plan version is unavailable.");
      }
      if (restored.days !== undefined || restored.food_items !== undefined) {
        throw new AccountInputError("The requested plan version uses a different editor.");
      }
    }
    const dayIssues = action === "submit" ? submissionDayIssues(mealDays ?? []) : [];
    const checked = restored
      ? { foods: ((restored.foods ?? []) as PlanFood[]).map(({ id, name }) => ({ id, name })), acknowledged: [] }
      : !transition || action === "submit" || action === "publish"
      ? await checkedPlanFoods(db, transaction, clientId, foodIds, assignment.team.dietitianId,
        previousFoods, requestedAcknowledgements)
        .catch(error => {
          if (dayIssues.length && (error instanceof AccountInputError || error instanceof ClientIntakeError)) {
            throw new AccountInputError([...dayIssues, error.message].join("\n"));
          }
          throw error;
        })
      : { foods: previousFoods, acknowledged: [] };
    if (dayIssues.length) throw new AccountInputError(dayIssues.join("\n"));
    const status = transition?.to ?? "draft";
    const snapshot = status === "submitted" || status === "published";
    // A published catalogue plan opens as its own draft version. Saving that
    // draft again updates the same version; submitting or publishing keeps the
    // existing catalogue workflow's next-version behaviour.
    const versionedDraft = !restoring && status === "draft" && previous !== undefined &&
      (priorStatus === "published" || priorStatus === "approved" ||
        (priorStatus === "draft" && Number.isSafeInteger(previous.previous_version)));
    const version = snapshot || restoring || (versionedDraft && priorStatus !== "draft")
      ? priorVersion + 1 : priorVersion;
    const revision = priorRevision + 1;
    const versionRef = versions.doc(String(version));
    const versionSnapshot = versionedDraft ? await transaction.get(versionRef) : undefined;
    // Only an already-versioned draft keeps its original link while it is
    // edited. Once that draft moves through review, a later revision must link
    // to the immediately preceding version rather than a stale draft link.
    const previousVersion = versionedDraft && priorStatus === "draft"
      ? previous!.previous_version as number : priorVersion;
    const legacyRef = legacy ? versions.doc(String(legacy.version)) : undefined;
    const preserveLegacy = legacyRef && !(await transaction.get(legacyRef)).exists;
    const reviewRef = publishingSubmission || action === "return" ? versions.doc(String(priorVersion)) : undefined;
    const reviewSnapshot = reviewRef ? await transaction.get(reviewRef) : undefined;
    const scopedActor = { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
    const auditNumber = status === "draft" && !restoring ? { revision } : { version };
    const auditPlan = (event: Parameters<FirestoreAuditWriter["appendInTransaction"]>[1]["action"]) =>
      audit.appendInTransaction(transaction, { actor: scopedActor, action: event, targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, ...auditNumber, status,
        outcome: "succeeded", correlationId });
    // Publishing a submitted plan is also the approval of the reviewed version.
    if (publishingSubmission) {
      audit.appendInTransaction(transaction, { actor: scopedActor, action: "plan.approved", targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, version: priorVersion,
        status: "approved", outcome: "succeeded", correlationId });
    }
    const savedDays = restored ? restored.meal_days : mealDays;
    const content = {
      title: restored ? restored.title : transition ? previous!.title : title,
      description: restored ? restored.description : transition ? previous!.description : description,
      dietitian_name: transition ? previous!.dietitian_name ?? "" : account.full_name,
      foods: checked.foods,
      ...(savedDays === undefined ? {} : { meal_days: savedDays }),
      ...(snapshotRevisionReason === undefined ? {} : { revision_reason: snapshotRevisionReason }),
      status, version,
    };
    const updatedAt = FieldValue.serverTimestamp();
    const published = status === "published"
      ? { ...content, ...(revisedPublication ? { published_revision: true } : {}) }
      : previous?.published ?? legacy;
    const reviewStatus = publishingSubmission ? "approved" : status;
    const reviewer = reviewMetadata(reviewStatus, scopedActor, version, updatedAt);
    const submittedAt = action === "submit" ? updatedAt : reviewRef ? planSubmissionTime(previous!) : undefined;
    const update = {
      ...content, revision, client_id: clientId, assigned_by_id: assignment.team.dietitianId, assigned_by_role: "dietitian",
      saved_by_id: transition ? previous?.saved_by_id ?? previous?.assigned_by_id ?? actor.uid : actor.uid,
      saved_by_name: transition ? previous?.saved_by_name ?? previous?.dietitian_name ?? scopedActor.displayName
        : scopedActor.displayName,
      updated_at: updatedAt,
      return_reason: keptReturnReason(action, reason, previous),
      ...reviewer,
      ...(submittedAt === undefined ? {} : { submitted_at: submittedAt }),
      ...(restoring && savedDays === undefined ? { meal_days: FieldValue.delete() } : {}),
      ...(restoring ? { restored_from_version: restoreVersion } : {}),
      ...(published ? { published } : {}),
      ...(versionedDraft ? { previous_version: previousVersion } : {}),
      // Version snapshots carry their own link. The working head must not keep
      // the previous draft's link after a submission or publication.
      ...(current.exists && snapshot ? { previous_version: FieldValue.delete() } : {}),
      ...(status === "published" ? { published_at: updatedAt, restored_from_version: FieldValue.delete() } : {}),
      ...(status === "published" && neverPublished(previous) ? { first_published_at: updatedAt } : {}),
      ...(status === "submitted" ? { latest_submission_version: version } : {}),
    };
    if (current.exists) transaction.update(ref,
      status === "published"
        ? { ...update, revision_reason: FieldValue.delete(),
          published_revision: revisedPublication ? true : FieldValue.delete() }
        : { ...update, published_revision: FieldValue.delete() });
    else transaction.create(ref, { ...update, created_at: updatedAt });
    const snapshotScope = { client_id: clientId, plan_id: ref.id, dietitian_id: assignment.team.dietitianId };
    if (reviewRef && !reviewSnapshot?.exists && reviewRef.id !== legacyRef?.id) {
      transaction.create(reviewRef, {
        ...content, ...snapshotScope, foods: previousFoods, version: priorVersion, status: "submitted",
        saved_by_id: update.saved_by_id, saved_by_name: update.saved_by_name, created_at: submittedAt ?? updatedAt,
      });
    }
    recordPlanReview(transaction, ref, clientId, priorVersion, reviewStatus, update.return_reason, reviewer);
    if (preserveLegacy) transaction.create(legacyRef!, { ...legacy, ...snapshotScope });
    if (versionedDraft) {
      const draftVersion = {
        ...content, ...snapshotScope, previous_version: previousVersion,
        saved_by_id: update.saved_by_id, saved_by_name: update.saved_by_name,
      };
      if (versionSnapshot?.exists) {
        transaction.update(versionRef, { ...draftVersion, updated_at: updatedAt });
      } else {
        transaction.create(versionRef, { ...draftVersion, created_at: updatedAt });
      }
    }
    if (restoring) {
      transaction.create(versions.doc(String(version)), {
        ...content, ...snapshotScope, restored_from_version: restoreVersion,
        restored_from_version_id: String(restoreVersion),
        foods: restored!.foods ?? [], dietitian_name: restored!.dietitian_name ?? "",
        saved_by_id: actor.uid, saved_by_name: scopedActor.displayName, created_at: updatedAt,
      });
      auditPlan("plan.restored");
      return version;
    }
    if (!transition) auditPlan(current.exists ? "plan.revised" : "plan.created");
    else if (action === "return") {
      audit.appendWithEvent(transaction, {
        actor: scopedActor, action: "plan.returned", targetType: "plan", targetId: ref.id, clientId,
        dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
        operationId: `returned-v${version}`,
      }, "plan.returned");
    }
    for (const { includesRestriction, ...foodAcknowledgement } of checked.acknowledged) {
      audit.appendInTransaction(transaction, { actor: scopedActor,
        action: includesRestriction ? "plan.food_conflict_acknowledged" : "plan.allergy_acknowledged",
        targetType: "plan", targetId: ref.id, clientId, dietitianId: actor.uid, ...auditNumber, status,
        outcome: "succeeded", correlationId, foodAcknowledgement });
    }
    if (snapshot) {
      if (status === "published") {
        advanceMealReminderRevision(db, transaction, clientId);
        recordChatUnlock?.({ planId: ref.id, publishedAt: updatedAt, actor: scopedActor, correlationId, audit });
      }
      const event = status === "submitted" ? "plan.submitted" : "plan.published";
      const eventId = audit.appendWithEvent(transaction, {
        actor: scopedActor, action: event, targetType: "plan", targetId: ref.id, clientId,
        dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
        operationId: `${status}-v${version}`,
      }, event);
      transaction.create(versions.doc(String(version)), {
        ...content, ...snapshotScope,
        ...(previous ? { previous_version: priorVersion } : {}),
        saved_by_id: actor.uid, saved_by_name: scopedActor.displayName, created_at: updatedAt,
        ...(status === "submitted" ? {
          submission_id: eventId, client_name: assignment.client.full_name, previous_status: priorStatus,
        } : {}),
      });
    }
    return undefined;
  });
  if (restoredVersion !== undefined) return { version: restoredVersion };
  return publicDietPlan(ref.id, (await ref.get()).data()!, false);
}

/**
 * True only for a plan with no sign of an earlier publication, so
 * `first_published_at` is set once and never given a later or invented time.
 * Plans published before this field existed (including legacy plans with no
 * status) never get it; their history comes from the version records.
 */
function neverPublished(previous: DocumentData | undefined): boolean {
  return !previous || (previous.status !== undefined && previous.status !== "published" &&
    previous.first_published_at === undefined && previous.published_at === undefined &&
    previous.published === undefined);
}

/** Staff feedback stays on the working plan until it is published or replaced. */
function keptReturnReason(action: unknown, reason: string | undefined, previous: DocumentData | undefined) {
  if (action === "return") return reason;
  return action === "publish" ? null : previous?.return_reason ?? null;
}

const revisionReasonStatuses = new Set(["returned", "approved", "published"]);

function isRevisedPlan(plan: DocumentData | undefined) {
  return plan !== undefined && (plan.published !== undefined ||
    (plan.return_reason !== undefined && plan.return_reason !== null) ||
    plan.latest_submission_version !== undefined ||
    (typeof plan.revision_reason === "string" && plan.revision_reason.trim().length > 0));
}

/** A revision keeps its reason on the working draft until it is reviewed. */
function revisionSubmissionIssues(plan: DocumentData | undefined) {
  if (Number.isSafeInteger(plan?.restored_from_version)) return [];
  if (!isRevisedPlan(plan)) return [];
  const reason = typeof plan?.revision_reason === "string" ? plan.revision_reason.trim() : "";
  return reason ? [] : ["Enter a reason for revising this plan before submitting it for review."];
}

function revisionReasonFor(requested: string | undefined, previous: DocumentData | undefined,
  status: string, transition: boolean) {
  // A draft keeps the reason supplied when this revision started. Returned,
  // approved, and published plans start a new revision and need a fresh one.
  const saved = requested ?? (status === "draft" && typeof previous?.revision_reason === "string"
    ? previous.revision_reason : undefined);
  if (!transition && previous && revisionReasonStatuses.has(status) && !saved) {
    throw new AccountInputError("Enter a reason for revising this plan.");
  }
  return saved;
}

function completePlan(title: unknown, description: unknown) {
  return typeof title === "string" && !!title.trim() && title.length <= 120 &&
    typeof description === "string" && !!description.trim() && description.length <= 10000;
}

function readPlanDays(value: unknown): PlanDay[] {
  if (!Array.isArray(value) || value.length > planDayCount) {
    throw new AccountInputError(`A diet plan must contain exactly ${planDayCount} days.`);
  }
  return value.map((day, index) => {
    if (!Array.isArray(day?.meals)) {
      throw new AccountInputError(`Day ${index + 1} must contain a list of meals.`);
    }
    const meals = day.meals.map((meal: { food_ids?: unknown } | null, mealIndex: number) => {
      if (!Array.isArray(meal?.food_ids) || !meal.food_ids.length) {
        throw new AccountInputError(`Day ${index + 1}, meal ${mealIndex + 1} needs at least one catalog ingredient.`);
      }
      return { food_ids: planFoodIds(meal.food_ids) };
    });
    return { meals };
  });
}

function ingredientIds(days: PlanDay[] | undefined) {
  return days?.flatMap(day => day.meals.flatMap(meal => meal.food_ids)) ?? [];
}

function submissionDayIssues(days: PlanDay[]) {
  const empty = Array.from({ length: planDayCount }, (_, index) => index + 1)
    .filter(day => !days[day - 1]?.meals.length);
  return [
    ...(days.length === planDayCount ? [] : [`A diet plan must contain exactly ${planDayCount} days (found ${days.length}).`]),
    ...(empty.length ? [`Add at least one meal to ${empty.length === 1 ? "day" : "days"} ${empty.join(", ")}.`] : []),
  ];
}

type StructuredSubmissionDay = { meals: { foods?: readonly unknown[]; items?: readonly unknown[] }[] };

/** Day-wise plans may be saved before every meal is ready, but not submitted. */
function structuredSubmissionIssues(days: readonly StructuredSubmissionDay[] | undefined) {
  if (!days) return [];
  const emptyDays: number[] = [];
  const emptyMeals: string[] = [];
  for (const [dayIndex, day] of days.entries()) {
    if (!day.meals.length) {
      emptyDays.push(dayIndex + 1);
      continue;
    }
    for (const [mealIndex, meal] of day.meals.entries()) {
      if (meal.foods?.length || meal.items?.length) continue;
      emptyMeals.push(`day ${dayIndex + 1}, meal ${mealIndex + 1}`);
    }
  }
  return [
    ...(emptyDays.length
      ? [`Add at least one meal to ${emptyDays.length === 1 ? "day" : "days"} ${emptyDays.join(", ")}.`]
      : []),
    ...(emptyMeals.length ? [`Add at least one food to ${emptyMeals.join("; ")}.`] : []),
  ];
}

// ---- Structured 15-day plans (free-text foods with portions) ----
// Kept alongside the catalogue plan workflow so both editors and stored
// documents stay supported.
async function writeStructuredDietPlan(
  db: Firestore, actor: AuthenticatedUser, clientId: string, planId: string | undefined,
  input: Record<string, unknown>, correlationId: string,
) {
  const action = input.action;
  if (action !== undefined && (typeof action !== "string" || !Object.hasOwn(transitions, action) || !planId)) {
    throw new AccountInputError("Choose a valid plan action.");
  }
  const transition = action === undefined ? undefined : transitions[action as keyof typeof transitions];
  assertTransitionRole(actor.role, transition);
  const allowed = transition ? ["action", "version", "reason"]
    : ["title", "description", "draft", "version", "request_id", "revision_reason", "days", "food_items",
      "food_acknowledgements"];
  if (Object.keys(input).some(key => !allowed.includes(key)) ||
      (input.draft !== undefined && typeof input.draft !== "boolean") ||
      (input.food_acknowledgements !== undefined && input.draft !== true)) {
    throw new AccountInputError("The plan includes an unsupported field.");
  }
  const namedDays = isCataloguePlanDays(input.days);
  const days = input.days === undefined || namedDays ? undefined : parseStructuredDays(input.days);
  const title = typeof input.title === "string" ? input.title.trim() : "";
  const description = typeof input.description === "string" ? input.description.trim() : "";
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  const requestedRevisionReason = input.revision_reason === undefined ? undefined
    : planText(input.revision_reason, "Reason for revision", 500);
  const requestedAcknowledgements = structuredFoodAcknowledgements(input.food_acknowledgements);
  if ((!transition && (!title || title.length > 120 || description.length > 10000 ||
      (input.description !== undefined && typeof input.description !== "string"))) ||
      (action === "return" ? !reason || reason.length > 500 : input.reason !== undefined)) {
    throw new AccountInputError(action === "return" ? "Enter a reason up to 500 characters." : "Supply a plan title and valid plan notes.");
  }
  if (input.days !== undefined && input.food_items !== undefined) {
    throw new AccountInputError("Use either day-wise meals or a flat food list, not both.");
  }
  if (!transition && input.draft !== true) {
    throw new AccountInputError("Save the plan as a draft and submit it for review.");
  }
  const selections = input.food_items === undefined ? undefined : parsePlanFoodSelections(input.food_items);
  const daySelections = namedDays ? parsePlanDays(input.days, { allowEmptyDays: true }) : undefined;
  if ((transition || (input.draft && planId) || input.version !== undefined) &&
      (!Number.isSafeInteger(input.version) || Number(input.version) < 1)) {
    throw new AccountInputError("Reload the plan to get the current version.");
  }
  const requestId = input.request_id === undefined ? undefined : identifier(input.request_id);
  const scopedId = requestId ? createHash("sha256").update(JSON.stringify([actor.uid, clientId, requestId])).digest("hex") : undefined;
  const requestedDays = days ?? daySelections;
  const requestFingerprint = !planId && scopedId && requestedDays
    ? createHash("sha256").update(JSON.stringify([title, description, requestedDays])).digest("hex")
    : undefined;
  const plans = db.collection("diet_plans");
  const ref = planId || scopedId ? plans.doc(planId ?? scopedId!) : plans.doc();
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const [accountDoc, assignment, current] = await Promise.all([
      transaction.get(db.doc(`users/${actor.uid}`)), getCurrentAssignment(db, clientId, transaction), transaction.get(ref),
    ]);
    const account = accountFrom(actor.uid, accountDoc.data());
    if (!accountMatchesActor(account, actor) || !assignment || !assignmentIncludesActor(actor, assignment) ||
        (current.exists && current.get("client_id") !== clientId) || (planId && !current.exists)) {
      throw new PermissionDeniedError();
    }
    assertTransitionRole(account.role, transition);
    const previous = current.data();
    const previousFoods = previous?.food_items as PlanFoodItem[] | undefined;
    const savedDays: unknown = previous?.days;
    const previousNamedDays = isCataloguePlanDays(savedDays) ? savedDays : undefined;
    const previousTimedDays = previousNamedDays === undefined ? savedDays as StructuredDay[] | undefined : undefined;
    // A plan keeps one content layout for its lifetime. Converting a flat plan
    // to day-wise content (or the reverse) would silently reorganize it.
    if ((input.days !== undefined && previousFoods !== undefined) ||
        (input.food_items !== undefined && savedDays !== undefined) ||
        (daySelections !== undefined && previousTimedDays !== undefined) ||
        (days !== undefined && previousNamedDays !== undefined)) {
      throw new AccountInputError("This plan already uses a different meal layout. Start a new plan to use this content.");
    }
    // Plan writes require the same current consent as opening the plan.
    const [accepted, sharing] = await Promise.all([
      new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
      new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
    ]);
    if (!accepted) throw new PermissionDeniedError();
    if (!sharing.shareNutritionRecords) {
      throw new PrivateRecordAuthorizationError(
        "The client has not enabled sharing for this category.", "shareNutritionRecords",
      );
    }
    if (!planId && previous) {
      // The same creation request can be replayed after a lost response.
      if (requestedDays !== undefined && (previous.status !== "draft" || previous.title !== title ||
          previous.description !== description || (!isDeepStrictEqual(previous.days, requestedDays) &&
            (previous.version !== 1 || previous.request_fingerprint !== requestFingerprint)))) {
        throw new AccountInputError("This draft was already saved. Open it from the diet plan list to make changes.");
      }
      return;
    }
    const planDays: StructuredDay[] | undefined = days ?? previousTimedDays;
    if (!transition && !requestedDays && !savedDays && !description && selections === undefined) {
      throw new AccountInputError("Supply a title and a diet plan description.");
    }
    const priorVersion = (previous?.version ?? 1) as number;
    const priorStatus = (previous?.status ?? "published") as string;
    if (action === "submit" && priorStatus === "submitted") {
      throw new PlanAlreadySubmittedError();
    }
    if (input.version !== undefined && input.version !== priorVersion) {
      throw new AccountInputError("This plan version changed. Refresh before continuing.");
    }
    if (transition && !(transition.from as readonly string[]).includes(priorStatus)) {
      throw new AccountInputError("This plan status changed. Refresh before continuing.");
    }
    const publishingSubmission = action === "publish" && priorStatus === "submitted";
    if (publishingSubmission && (previous?.saved_by_id ?? previous?.assigned_by_id) === actor.uid) {
      throw new AccountInputError("You cannot approve a plan you authored.");
    }
    if (action === "submit" && !await hasStaffReviewer(db, transaction, assignment)) {
      throw new AccountInputError(missingReviewer);
    }
    if (action === "publish") {
      const blocker = await planPublishBlocker(db, transaction, clientId);
      if (blocker) throw new AccountInputError(blocker);
    }
    // Read before any write; records the first Support Chat unlock with the publication.
    const recordChatUnlock = action === "publish" ? await prepareSupportChatUnlock(db, transaction, clientId) : undefined;
    if (previous && !transition &&
        (priorStatus === "submitted" || (priorStatus === "approved" && !previousFoods?.length && !previousNamedDays?.length))) {
      throw new AccountInputError("Wait for the current plan decision before editing.");
    }
    if (action === "submit") {
      const revisionIssues = revisionSubmissionIssues(previous);
      if (revisionIssues.length) throw new AccountInputError(revisionIssues.join("\n"));
    }
    const revisionReason = revisionReasonFor(requestedRevisionReason, previous, priorStatus, transition !== undefined);
    const snapshotRevisionReason = revisionReason ?? (typeof previous?.revision_reason === "string" &&
      previous.revision_reason.trim() ? previous.revision_reason : undefined);
    // Older editors omit this field. An explicit empty list removes the foods.
    const selectedFoods = selections === undefined ? previousFoods : resolvePlanFoodItems(selections,
      await customFoodsForPlan(db, transaction, actor.uid, selections, previousFoods ?? []), previousFoods);
    const previousNamedFoods = previousNamedDays === undefined ? [] : planDayFoodItems(previousNamedDays);
    const selectedDays = daySelections === undefined ? previousNamedDays : resolvePlanDays(daySelections,
      await customFoodsForPlan(db, transaction, actor.uid, planDaySelections(daySelections), previousNamedFoods),
      previousNamedFoods);
    const allSelectedFoods = selectedFoods ?? (selectedDays === undefined ? undefined : planDayFoodItems(selectedDays));
    if (action === "submit") {
      const dayIssues = structuredSubmissionIssues(selectedDays ?? planDays);
      if (dayIssues.length) throw new AccountInputError(dayIssues.join("\n"));
    }
    const intakeSnapshot = await transaction.get(db.doc(`client_intakes/${clientId}`));
    const usableIntake = intakeSnapshot.exists && intakeSnapshot.get("status") !== "draft" &&
      (intakeSnapshot.get("client_id") === undefined || intakeSnapshot.get("client_id") === clientId);
    const rawAllergies = usableIntake ? intakeSnapshot.get("allergies") ?? intakeSnapshot.get("food_allergies") : undefined;
    let parsedIntake: ReturnType<typeof parseIntake> | undefined;
    if (usableIntake) {
      const intakeData = intakeSnapshot.data()!;
      try {
        parsedIntake = parseIntake(clientId, intakeData);
      } catch (error) {
        if (!(error instanceof ClientIntakeError)) throw error;
      }
      // Match the catalogue conflict checker's support for legacy intake
      // documents that have no explicit status field.
      if (!parsedIntake && (intakeData.status === undefined || intakeData.status === null) &&
          intakeData.answers === undefined && intakeData.submitted_at == null) {
        try {
          parsedIntake = parseIntake(clientId, { ...intakeData, status: "submitted" });
        } catch (error) {
          if (!(error instanceof ClientIntakeError)) throw error;
        }
      }
    }
    const checks = dietPlanChecks(parsedIntake);
    const blocking = action === "submit" || action === "publish";
    if (blocking && !parsedIntake) {
      throw new ClientIntakeError(
        400,
        "Food conflict check unavailable: the client needs submitted allergy and dietary restriction records.",
      );
    }
    const selectedIds = new Set((allSelectedFoods ?? []).map(item => item.food_id));
    if ([...requestedAcknowledgements.keys()].some(id => !selectedIds.has(id))) {
      throw new AccountInputError("Only selected foods can have warnings acknowledged.");
    }
    const foodReason = planFoodReasons(requestedAcknowledgements,
      selectedFoods !== undefined ? previousFoods ?? [] : previousNamedFoods,
      selections !== undefined || daySelections !== undefined);
    const issues: string[] = [];
    let acknowledged = false;
    const validateCatalogueItem = (item: PlanFoodItem, day: number | null, meal: string | null): PlanFoodItem => {
      const conflicts = catalogueFoodConflicts(item, checks, rawAllergies);
      const supplied = requestedAcknowledgements.get(item.food_id) ?? [];
      const accepted: { conflict: string; reason: string }[] = [];
      for (const [conflictKey, label] of conflicts) {
        const reason = foodReason(item.food_id, conflictKey);
        if (reason?.trim()) accepted.push({ conflict: conflictKey, reason: reason.trim() });
        else if (blocking) issues.push(catalogueConflictMessage(day, meal, item.name, label, action));
      }
      if (supplied.length && accepted.length) acknowledged = true;
      const { acknowledgements: _acknowledgements, ...content } = item;
      return accepted.length ? { ...content, acknowledgements: accepted } : content;
    };
    let checkedSelectedFoods = selectedFoods;
    let checkedSelectedDays = selectedDays;
    if (selectedFoods !== undefined) {
      checkedSelectedFoods = selectedFoods.map(item => validateCatalogueItem(
        item, item.slot?.day ?? null, item.slot ? mealSlotLabel(item.slot.meal) : null,
      ));
    }
    if (selectedDays !== undefined) {
      checkedSelectedDays = selectedDays.map((day, dayIndex) => ({ ...day,
        meals: day.meals.map((meal, mealIndex) => ({ ...meal, items: meal.items.map(item =>
          validateCatalogueItem(item, dayIndex + 1, meal.title || `Meal ${mealIndex + 1}`)) })),
      }));
    }
    if (issues.length) {
      throw new AccountInputError(`${issues.join("\n")}\nEdit the plan to remove the conflicting ingredient or add a written acknowledgement reason.`);
    }
    let checkedDays = planDays;
    if (planDays && (days || action === "submit" || action === "publish") && planDays.some(day => day.meals.some(meal =>
      meal.foods.some(food => Boolean(food.allergen_tags?.length || food.dietary_tag)),
    ))) {
      const validateFood = (food: DayFood, dayNumber: number, mealType: string) => {
        const day = dayNumber + " (" + mealSlotLabel(mealType) + ")";
        const conflicts = checks(food);
        addLocalizedAllergyConflicts(conflicts, food.allergen_tags ?? [], food.name, rawAllergies);
        const { acknowledgements: reasons = [], ...content } = food;
        const accepted = reasons.filter(entry => conflicts.has(entry.conflict) && entry.reason.trim());
        if (blocking) {
          for (const [conflict, label] of conflicts) {
            if (!accepted.some(entry => entry.conflict === conflict)) {
              throw new AccountInputError(
                "Day " + day + " · " + food.name + ". " + label +
                ". Edit the plan to remove the food or acknowledge the warning before " +
                (action === "publish" ? "publishing." : "submitting."),
              );
            }
          }
        }
        if (!transition) acknowledged ||= accepted.length > 0;
        return accepted.length ? { ...content, acknowledgements: accepted } : content;
      };
      checkedDays = planDays.map(day => ({ ...day, meals: day.meals.map(meal => ({
        ...meal, foods: meal.foods.map(food => validateFood(food, day.day, meal.type)),
      })) }));
    }
    const status = transition?.to ?? "draft";
    // A published or approved plan opens as its own draft version. Saving that
    // draft again updates the same version instead of forking another draft.
    const versionedDraft = !transition && previous !== undefined &&
      (priorStatus === "published" || priorStatus === "approved" ||
        (priorStatus === "draft" && Number.isSafeInteger(previous.previous_version)));
    const previousVersion = versionedDraft && priorStatus === "draft"
      ? previous!.previous_version as number : priorVersion;
    const version = transition ? priorVersion : !previous ? 1
      : versionedDraft && priorStatus === "draft" ? priorVersion : priorVersion + 1;
    const versionRef = ref.collection("versions").doc(String(version));
    const versionExists = transition || versionedDraft && priorStatus === "draft"
      ? (await transaction.get(versionRef)).exists : false;
    const scopedActor = { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
    const auditPlan = (event: Parameters<FirestoreAuditWriter["appendInTransaction"]>[1]["action"], status: string) =>
      audit.appendInTransaction(transaction, { actor: scopedActor, action: event, targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, version, status,
        outcome: "succeeded", correlationId });
    const revisedPublication = action === "publish" && (!neverPublished(previous) || snapshotRevisionReason !== undefined);
    const contentDays = checkedDays ?? checkedSelectedDays;
    const content = {
      title: transition ? previous!.title : title,
      description: transition ? previous!.description : description,
      dietitian_name: transition ? previous!.dietitian_name : account.full_name,
      ...(contentDays === undefined ? {} : { days: contentDays }),
      ...(checkedSelectedFoods === undefined ? {} : { food_items: checkedSelectedFoods }),
      ...(snapshotRevisionReason === undefined ? {} : { revision_reason: snapshotRevisionReason }),
      status, version,
    };
    const updatedAt = FieldValue.serverTimestamp();
    const published = status === "published" ? { ...content,
      ...(contentDays === undefined ? {} : { days: clientVisibleDays(contentDays) }),
      ...(checkedSelectedFoods === undefined ? {} : { food_items: clientVisibleFoodItems(checkedSelectedFoods) }),
      ...(revisedPublication ? { published_revision: true } : {}),
    } : previous?.published ??
      (previous && priorStatus === "published" ? { title: previous.title, description: previous.description,
        ...(previous.days === undefined ? {} : { days: clientVisibleDays(previous.days) }),
        dietitian_name: previous.dietitian_name ?? "", status: "published", version: priorVersion,
        ...(previous.food_items === undefined ? {} : { food_items: clientVisibleFoodItems(previous.food_items) }) } : undefined);
    const reviewStatus = publishingSubmission ? "approved" : status;
    const reviewer = reviewMetadata(reviewStatus, scopedActor, version, updatedAt);
    const submittedAt = action === "submit" ? updatedAt : previous && planSubmissionTime(previous);
    const transitionEventId = transition ? audit.appendWithEvent(transaction, {
      actor: scopedActor, action: transition.event, targetType: "plan", targetId: ref.id, clientId,
      dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
      operationId: `${status}-v${version}`,
    }, transition.event) : undefined;
    const submissionFields = status === "submitted" ? {
      submission_id: transitionEventId, client_name: assignment.client.full_name, previous_status: priorStatus,
      submitted_at: updatedAt,
    } : {};
    const update = {
      ...content, client_id: clientId, assigned_by_id: assignment.team.dietitianId, assigned_by_role: "dietitian",
      saved_by_id: transition ? previous?.saved_by_id ?? previous?.assigned_by_id ?? actor.uid : actor.uid,
      saved_by_name: transition ? previous?.saved_by_name ?? previous?.dietitian_name ?? scopedActor.displayName
        : scopedActor.displayName,
      updated_at: updatedAt,
      return_reason: keptReturnReason(action, reason, previous),
      ...(versionedDraft ? { previous_version: previousVersion } : {}),
      ...(transition && current.exists ? { previous_version: FieldValue.delete() } : {}),
      ...reviewer,
      ...(submittedAt === undefined ? {} : { submitted_at: submittedAt }),
      ...(published ? { published } : {}),
      ...(status === "published" ? { published_at: updatedAt } : {}),
      ...(status === "submitted" ? { latest_submission_version: version } : {}),
      ...(current.exists ? { published_revision: status === "published" && revisedPublication
        ? true : FieldValue.delete() } : {}),
      ...(status === "published" && neverPublished(previous) ? { first_published_at: updatedAt } : {}),
    };
    if (current.exists) transaction.update(ref,
      status === "published" ? { ...update, revision_reason: FieldValue.delete() } : update);
    else transaction.create(ref, { ...update, created_at: updatedAt,
      ...(requestFingerprint === undefined ? {} : { request_fingerprint: requestFingerprint }) });
    const snapshotScope = { client_id: clientId, plan_id: ref.id, dietitian_id: assignment.team.dietitianId };
    const decisionFields = { return_reason: action === "return" ? reason : null, updated_at: updatedAt };
    if (versionExists) {
      transaction.update(versionRef, {
        ...content, ...(transition ? { ...decisionFields, ...submissionFields } : {}),
        ...(versionedDraft ? { previous_version: previousVersion } : {}),
        saved_by_id: update.saved_by_id, saved_by_name: update.saved_by_name, updated_at: updatedAt,
      });
    } else {
      transaction.create(versionRef, { ...content, ...snapshotScope, created_at: submittedAt ?? updatedAt,
        ...(transition ? { ...decisionFields, ...submissionFields } : {}),
        ...(previous && (version > priorVersion || versionedDraft)
          ? { previous_version: previousVersion } : {}),
        saved_by_id: update.saved_by_id, saved_by_name: update.saved_by_name });
    }
    recordPlanReview(transaction, ref, clientId, version, reviewStatus, update.return_reason, reviewer);
    if (!transition) auditPlan(current.exists ? "plan.revised" : "plan.created", status);
    // Publishing a submitted plan is also its approval.
    else if (publishingSubmission) auditPlan("plan.approved", "approved");
    // The immutable plan version keeps reasons inside the clinical access boundary.
    if (acknowledged) auditPlan("plan.conflict_acknowledged", status);
    if (status === "published") {
      advanceMealReminderRevision(db, transaction, clientId);
      recordChatUnlock?.({ planId: ref.id, publishedAt: updatedAt, actor: scopedActor, correlationId, audit });
    }
  });
  return publicDietPlan(ref.id, (await ref.get()).data()!, false);
}

const mealTypes = new Set(["breakfast", "early_morning", "lunch", "dinner", "snack"]);

type StructuredDay = ReturnType<typeof parseStructuredDays>[number];

function mapStructuredFoods(days: StructuredDay[], project: (food: DayFood, day: number) => DayFood): StructuredDay[] {
  return days.map(day => ({ ...day, meals: day.meals.map(meal => ({
    ...meal, foods: meal.foods.map(food => project(food, day.day)),
  })) }));
}

function clientVisibleDays(days: StructuredDay[] | ReturnType<typeof resolvePlanDays>) {
  return isCataloguePlanDays(days) ? clientVisibleCatalogueDays(days) : clientStructuredDays(days);
}

function clientStructuredDays(days: StructuredDay[]): StructuredDay[] {
  return mapStructuredFoods(days, ({ name, portion }) => ({ name, portion }));
}

function clientVisibleCatalogueDays(days: readonly CataloguePlanDay[]): CataloguePlanDay[] {
  return days.map(day => ({ ...day, meals: day.meals.map(meal => ({
    ...meal, items: clientVisibleFoodItems(meal.items),
  })) }));
}

function clientVisibleFoodItems<T>(items: readonly T[]): T[] {
  return items.map(item => {
    if (!item || typeof item !== "object" || Array.isArray(item)) return item;
    const clean = { ...(item as Record<string, unknown>) };
    delete clean.acknowledgements;
    delete clean.acknowledgement;
    return clean as T;
  });
}

function parseStructuredDays(value: unknown) {
  if (!Array.isArray(value) || value.length !== 15) {
    throw new AccountInputError("Supply all 15 days of the plan in order.");
  }
  const days = value.map((entry, index) => {
    const day = index + 1;
    const data = planFields(entry, ["day", "meals"]);
    if (data.day !== day || !Array.isArray(data.meals) || data.meals.length > 12) {
      throw new AccountInputError(`Day ${day} must be in order and can have up to 12 meals.`);
    }
    const meals = data.meals.map(entry => {
      const { type, time, foods, notes } = planFields(entry, ["type", "time", "foods", "notes"]);
      // Meal times are optional. FitNep plans describe meal types and portions;
      // older plans that still carry a clock time remain valid.
      if (typeof type !== "string" || !mealTypes.has(type)) {
        throw new AccountInputError(`Each meal on day ${day} needs a valid meal type.`);
      }
      if (!Array.isArray(foods) || foods.length < 1 || foods.length > 12) {
        throw new AccountInputError(`Each meal on day ${day} needs between 1 and 12 foods.`);
      }
      const items = foods.map(parseStructuredFood);
      return { type, ...(typeof time === "string" && time.trim() && time.length <= 32 ? { time } : {}), foods: items,
        notes: planText(notes === undefined ? "" : notes, "Special notes", 500, true) };
    });
    return { day, meals };
  });
  if (days.every(day => day.meals.length === 0)) {
    throw new AccountInputError("Add at least one meal before saving.");
  }
  return days;
}

function parseStructuredFood(value: unknown): DayFood {
  const { name, portion, allergen_tags: tags, dietary_tag: dietaryTag, acknowledgements } = planFields(
    value, ["name", "portion", "allergen_tags", "dietary_tag", "acknowledgements"],
  );
  if (tags !== undefined && (!Array.isArray(tags) || tags.length > 12)) {
    throw new AccountInputError("Enter up to 12 allergen tags per food.");
  }
  if (dietaryTag !== undefined && !dietaryTags.includes(dietaryTag as DietaryTag)) {
    throw new AccountInputError("Choose a valid dietary tag.");
  }
  if (acknowledgements !== undefined && (!Array.isArray(acknowledgements) || acknowledgements.length > 25)) {
    throw new AccountInputError("Supply valid food warning acknowledgements.");
  }
  const allergenTags = tags?.map(tag => planText(tag, "Allergen tag", 64));
  const reasons = acknowledgements?.map(entry => {
    const { conflict, reason } = planFields(entry, ["conflict", "reason"]);
    return { conflict: planText(conflict, "Food warning", 88), reason: planText(reason, "Written reason", 500) };
  });
  if (reasons?.length && !allergenTags?.length && dietaryTag === undefined) {
    throw new AccountInputError("Add food tags before acknowledging food warnings.");
  }
  if (reasons && new Set(reasons.map(entry => entry.conflict)).size !== reasons.length) {
    throw new AccountInputError("Enter one reason per food warning.");
  }
  return {
    name: planText(name, "Food name", 120),
    portion: planText(portion, "Portion", 80),
    ...(allergenTags?.length ? { allergen_tags: allergenTags } : {}),
    ...(dietaryTag === undefined ? {} : { dietary_tag: dietaryTag as DietaryTag }),
    ...(reasons?.length ? { acknowledgements: reasons } : {}),
  };
}

function planFields(value: unknown, allowed: string[]): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value) ||
      Object.keys(value).some(key => !allowed.includes(key))) {
    throw new AccountInputError("A plan day, meal, or food contains an unsupported field.");
  }
  return value as Record<string, unknown>;
}

function planText(value: unknown, field: string, max: number, optional = false): string {
  const text = typeof value === "string" ? value.trim() : "";
  if (typeof value !== "string" || (!optional && !text) || text.length > max) {
    throw new AccountInputError(`${field} must ${optional ? "have at most" : "have between 1 and"} ${max} characters.`);
  }
  return text;
}

type StructuredFoodAcknowledgement = { tags: string[]; reason: string };

export function structuredFoodAcknowledgements(value: unknown): Map<string, StructuredFoodAcknowledgement[]> {
  const acknowledgements = new Map<string, StructuredFoodAcknowledgement[]>();
  if (value === undefined) return acknowledgements;
  const invalid = () => new AccountInputError(
    "Enter a written reason of up to 500 characters to acknowledge each food warning.",
  );
  if (!Array.isArray(value) || value.length > 100) {
    throw new AccountInputError("Supply up to 100 food warning acknowledgements.");
  }
  for (const entry of value) {
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) throw invalid();
    const record = entry as Record<string, unknown>;
    if (Object.keys(record).some(key => !["food_id", "allergens", "restrictions", "conflict", "conflicts", "reason"].includes(key))) {
      throw invalid();
    }
    const tags: string[] = [];
    for (const candidate of [record.allergens, record.restrictions, record.conflicts]) {
      if (candidate === undefined) continue;
      if (!Array.isArray(candidate) || candidate.length > 50 ||
          candidate.some(tag => typeof tag !== "string" || !tag.trim() || tag.length > 120)) throw invalid();
      tags.push(...candidate.map(tag => (tag as string).trim()));
    }
    if (record.conflict !== undefined) {
      if (typeof record.conflict !== "string" || !record.conflict.trim() || record.conflict.length > 120) throw invalid();
      tags.push(record.conflict.trim());
    }
    const reason = typeof record.reason === "string" ? record.reason.trim() : "";
    if (!tags.length || !reason || reason.length > 500) throw invalid();
    const id = identifier(record.food_id);
    const existing = acknowledgements.get(id) ?? [];
    const normalizedTags = [...new Set(tags)];
    if (!existing.some(saved => saved.reason === reason &&
        isDeepStrictEqual(saved.tags, normalizedTags))) {
      existing.push({ tags: normalizedTags, reason });
    }
    acknowledgements.set(id, existing);
  }
  return acknowledgements;
}

/**
 * The written reason for a food's conflict, by exact food ID. A save that
 * sends the food list ([foodsSent]) must send every reason it keeps: a food
 * removed and added back looks the same as one that stayed, so a saved reason
 * is never filled in for it. Saved reasons count only while the foods are
 * untouched (submitting, publishing, or editing just the title or notes).
 */
export function planFoodReasons(supplied: ReadonlyMap<string, StructuredFoodAcknowledgement[]>,
  saved: readonly PlanFoodItem[], foodsSent: boolean) {
  const kept = foodsSent ? undefined : foodAcknowledgementsByFood(saved);
  return (foodId: string, conflict: string): string | undefined =>
    supplied.get(foodId)?.find(entry => dietPlanConflictMatches(conflict, entry.tags))?.reason ??
    kept?.get(foodId)?.find(entry => entry.conflict === conflict)?.reason;
}

function foodAcknowledgementsByFood(items: readonly PlanFoodItem[]) {
  const byFood = new Map<string, { conflict: string; reason: string }[]>();
  for (const item of items) {
    const entries = byFood.get(item.food_id) ?? [];
    for (const entry of item.acknowledgements ?? []) {
      if (typeof entry?.conflict !== "string" || typeof entry?.reason !== "string" ||
          !entry.conflict.trim() || !entry.reason.trim() ||
          entries.some(existing => existing.conflict === entry.conflict)) continue;
      entries.push({ conflict: entry.conflict, reason: entry.reason.trim() });
    }
    if (entries.length) byFood.set(item.food_id, entries);
  }
  return byFood;
}

function addLocalizedAllergyConflicts(conflicts: Map<string, string>, tags: readonly string[],
  foodName: string, reported: unknown) {
  for (const tag of tags) {
    if (!foodsMatchingReportedAllergies([{
      food_id: "localized-conflict-check", name: foodName, unit: "", amount: 1, allergen_tags: [tag],
    }], reported).length) continue;
    const canonical = dietPlanAllergenKey(tag) || tag.trim().toLowerCase();
    if (!canonical) continue;
    const key = "allergy:" + canonical;
    if (!conflicts.has(key)) conflicts.set(key, "Allergy conflict: " + canonical);
  }
}

/** Conflict key for typed text that matches a reported allergy without a known allergen name. */
export const reportedAllergyConflict = "allergy:reported";

/**
 * A plan food's conflict IDs. The Flutter editors build the same IDs
 * (DayPlanFoodChecks.conflicts); test/fixtures/allergy_conflict_ids.json
 * holds the shared expectations.
 */
export function catalogueFoodConflicts(item: PlanFoodItem, checks: ReturnType<typeof dietPlanChecks>,
  rawAllergies: unknown) {
  // Allergens named in a manual food's name or a preparation note are
  // checked like tags. They do not change the food's dietary tag.
  const tags = [...planFoodAllergenTags(item), ...typedAllergenMentions(item)];
  const portion = item.amount === undefined ? item.amount_text ?? "" : String(item.amount);
  const conflicts = checks({
    name: item.name, portion, allergen_tags: tags, dietary_tag: planFoodDietaryTag(item),
  });
  addLocalizedAllergyConflicts(conflicts, tags, item.name, rawAllergies);
  if (![...conflicts.keys()].some(key => key.startsWith("allergy:")) &&
      typedTextMatchesReportedAllergies(item, rawAllergies)) {
    conflicts.set(reportedAllergyConflict, "Allergy conflict: matches a reported allergy");
  }
  return conflicts;
}

function mealSlotLabel(slot: string): string {
  return slot ? slot[0]!.toUpperCase() + slot.slice(1) : "Meal";
}

function catalogueConflictMessage(day: number | null, meal: string | null, food: string,
  label: string, action: unknown): string {
  const where = day === null ? (meal ?? "Plan item") : `Day ${day}${meal ? `, ${meal}` : ""}`;
  return `${where} - ${food}. ${label}. Remove the conflicting ingredient or acknowledge the warning ` +
    `with a written reason before ${action === "publish" ? "publishing" : "submitting"}.`;
}
