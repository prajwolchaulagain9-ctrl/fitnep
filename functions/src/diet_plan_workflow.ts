import { createHash } from "node:crypto";
import { DocumentData, DocumentReference, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, assignmentIncludesActor,
  getCurrentAssignment, identifier } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { ClientIntakeError } from "./client_intake_service";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { checkedPlanFoods, PlanFood, planFoodAcknowledgements, planFoodIds } from "./meal_plan_foods";

const transitions = {
  submit: { from: "draft", to: "submitted", role: "dietitian", event: "plan.submitted" },
  return: { from: "submitted", to: "returned", role: "admin", event: "plan.returned" },
  approve: { from: "submitted", to: "approved", role: "admin", event: "plan.approved" },
  publish: { from: "approved", to: "published", role: "dietitian", event: "plan.published" },
} as const;

const planDayCount = 15;
type PlanDay = { meals: { food_ids: string[] }[] };

export class PlanAlreadySubmittedError extends Error {
  constructor() { super("This diet plan has already been submitted for review."); }
}

export function publicDietPlan(id: string, data: DocumentData, owner: boolean) {
  const fields = owner && data.status !== "published" && data.status !== undefined ? data.published : data;
  if (!fields) return null;
  const snapshot = dietPlanSnapshot(id, fields, owner, data.created_at);
  return owner ? snapshot : { ...snapshot, revision: data.revision ?? data.version ?? 1,
    ...(data.status === "submitted" && data.updated_at instanceof Timestamp
      ? { submitted_at: data.updated_at.toDate().toISOString() } : {}) };
}

export function dietPlanSnapshot(id: string, data: DocumentData, owner = false, createdAt = data.created_at) {
  return { id, title: data.title, description: data.description, dietitian_name: data.dietitian_name,
    foods: ((data.foods ?? []) as PlanFood[]).map(food => owner ? { id: food.id, name: food.name } : food),
    ...(data.meal_days === undefined ? {} : { meal_days: data.meal_days }),
    status: data.status ?? "published", version: isSavedPlanVersion(data) ? data.version ?? 1 : null,
    ...(owner ? {} : { return_reason: data.return_reason ?? null }),
    created_at: createdAt instanceof Timestamp ? createdAt.toDate().toISOString() : null };
}

export function isSavedPlanVersion(data: DocumentData) {
  return data.status !== "draft" || Number.isSafeInteger(data.restored_from_version);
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

export function legacyPublishedSnapshot(data: DocumentData) {
  if (data.revision !== undefined) return undefined;
  const published = data.published ?? (data.status === undefined || data.status === "published" ? data : undefined);
  if (!published) return undefined;
  return { title: published.title ?? "", description: published.description ?? "",
    dietitian_name: published.dietitian_name ?? "", foods: published.foods ?? [],
    ...(published.meal_days === undefined ? {} : { meal_days: published.meal_days }),
    status: "published", version: (published.version ?? 1) as number,
    created_at: data.published_at ?? data.created_at ?? null };
}

export async function readPlanVersionAttribution(
  transaction: Transaction, plan: DocumentReference, clientId: string, snapshots: DocumentData[],
) {
  const missing = new Map<number, string>();
  for (const snapshot of snapshots) {
    if (!snapshot.saved_by_name || !(snapshot.created_at instanceof Timestamp)) {
      missing.set(snapshot.version ?? 1, (snapshot.status ?? "published") === "published" ? "plan.published" : "plan.submitted");
    }
  }
  const audited = new Map<number, { name: string; at: Timestamp }>();
  const versions = [...missing.keys()];
  for (let offset = 0; offset < versions.length; offset += 30) {
    const events = await transaction.get(plan.firestore.collection("audit_events")
      .where("target_id", "==", plan.id).where("version", "in", versions.slice(offset, offset + 30))
      .select("version", "client_id", "target_type", "outcome", "action", "actor_role", "actor_name", "occurred_at"));
    for (const event of events.docs) {
      const data = event.data();
      if (data.client_id !== clientId || data.target_type !== "plan" || data.outcome !== "succeeded" ||
          data.actor_role !== "dietitian" || data.action !== missing.get(data.version) ||
          typeof data.actor_name !== "string" || !(data.occurred_at instanceof Timestamp)) continue;
      const prior = audited.get(data.version);
      if (!prior || data.occurred_at.toMillis() > prior.at.toMillis()) {
        audited.set(data.version, { name: data.actor_name, at: data.occurred_at });
      }
    }
  }
  return snapshots.map(snapshot => {
    const event = audited.get(snapshot.version ?? 1);
    const savedAt = event?.at ?? snapshot.created_at;
    return {
      saved_by_name: snapshot.saved_by_name || event?.name || snapshot.dietitian_name || null,
      saved_at: savedAt instanceof Timestamp ? savedAt.toDate().toISOString() : null,
      ...(Number.isSafeInteger(snapshot.restored_from_version) ? {
        restored_from_version: snapshot.restored_from_version as number,
      } : {}),
    };
  });
}

export async function writeDietPlan(
  db: Firestore, actor: AuthenticatedUser, clientId: string, planId: string | undefined,
  input: Record<string, unknown>, correlationId: string, restoreVersion?: number,
) {
  const restoring = restoreVersion !== undefined;
  const action = input.action;
  if (action !== undefined && (typeof action !== "string" || !Object.hasOwn(transitions, action) || !planId)) {
    throw new AccountInputError("Choose a valid plan action.");
  }
  const transition = action === undefined ? undefined : transitions[action as keyof typeof transitions];
  if (actor.role !== (transition?.role ?? "dietitian")) throw new PermissionDeniedError();
  const allowed = restoring ? ["revision"] : transition ? ["action", "revision", "reason"] : ["title", "description", "draft", "revision", "request_id", "food_ids", "food_acknowledgements", "meal_days"];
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
    const previous = current.data();
    const priorStatus = (previous?.status ?? "published") as string;
    const previousFoods: PlanFood[] = previous?.foods ?? [];
    const priorDays = restoring || previous?.meal_days === undefined ? undefined : readPlanDays(previous.meal_days);
    const mealDays = requestedDays ?? priorDays;
    const priorIngredients = new Set(ingredientIds(priorDays));
    const unscheduledFoods = requestedFoods ?? previousFoods.map(food => food.id).filter(id => !priorIngredients.has(id));
    const foodIds = restoring ? [] : planFoodIds([...new Set([...unscheduledFoods, ...ingredientIds(mealDays)])]);
    // Reviewing a plan requires the same current consent as opening its contents.
    if (restoring || actor.role === "admin" || input.draft || transition || priorStatus === "submitted" || requestedFoods !== undefined || foodIds.length) {
      const [accepted, sharing] = await Promise.all([
        new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
        new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
      ]);
      if (!accepted || !sharing.shareNutritionRecords) throw new PermissionDeniedError();
    }
    if (!planId && current.exists) return undefined; // Retry of the same scoped creation.
    const priorVersion = (previous ? previous.version ?? 1 : 0) as number;
    const priorRevision = (previous?.revision ?? priorVersion) as number;
    if (action === "submit" && priorStatus === "submitted") {
      throw new PlanAlreadySubmittedError();
    }
    if (!transition && priorStatus === "submitted") {
      throw new AccountInputError("This diet plan is submitted for review and is read-only.");
    }
    if (input.revision !== undefined && input.revision !== priorRevision) {
      throw new AccountInputError("This plan changed. Refresh before continuing.");
    }
    if (transition && priorStatus !== transition.from) {
      throw new AccountInputError("This plan status changed. Refresh before continuing.");
    }
    if (action === "submit" && !completePlan(previous?.title, previous?.description)) {
      throw new AccountInputError("Add a valid title and description before submitting this plan.");
    }
    if (previous && !restoring && !transition && !input.draft && priorStatus !== "published") {
      throw new AccountInputError("Wait for the current plan decision before editing.");
    }
    const versions = ref.collection("versions");
    const legacy = previous && legacyPublishedSnapshot(previous);
    let restored: DocumentData | undefined;
    if (restoring) {
      if (restoreVersion >= priorVersion) throw new AccountInputError("Choose a previous plan version to restore.");
      const stored = (await transaction.get(versions.doc(String(restoreVersion)))).data();
      restored = stored && isSavedPlanVersion(stored) ? stored : legacy?.version === restoreVersion ? legacy : undefined;
      if (!restored || restored.version !== restoreVersion ||
          (restored.client_id !== undefined && restored.client_id !== clientId) ||
          (restored.plan_id !== undefined && restored.plan_id !== ref.id)) {
        throw new AccountInputError("The requested plan version is unavailable.");
      }
    }
    const dayIssues = action === "submit" ? submissionDayIssues(mealDays ?? []) : [];
    const checked = restored
      ? { foods: ((restored.foods ?? []) as PlanFood[]).map(({ id, name }) => ({ id, name })), acknowledged: [] }
      : !transition || action === "submit" || action === "publish"
      ? await checkedPlanFoods(db, transaction, clientId, foodIds, actor.uid,
        input.draft || transition ? previousFoods : [], requestedAcknowledgements)
        .catch(error => {
          if (dayIssues.length && (error instanceof AccountInputError || error instanceof ClientIntakeError)) {
            throw new AccountInputError([...dayIssues, error.message].join("\n"));
          }
          throw error;
        })
      : { foods: previousFoods, acknowledged: [] };
    if (dayIssues.length) throw new AccountInputError(dayIssues.join("\n"));
    const status = transition?.to ?? (restoring || input.draft ? "draft" : "published");
    const snapshot = status === "submitted" || status === "published";
    const version = snapshot || restoring ? priorVersion + 1 : priorVersion;
    const revision = priorRevision + 1;
    const legacyRef = legacy ? versions.doc(String(legacy.version)) : undefined;
    const preserveLegacy = legacyRef && !(await transaction.get(legacyRef)).exists;
    const scopedActor = { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
    const auditNumber = status === "draft" && !restoring ? { revision } : { version };
    const auditPlan = (event: Parameters<FirestoreAuditWriter["appendInTransaction"]>[1]["action"]) =>
      audit.appendInTransaction(transaction, { actor: scopedActor, action: event, targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, ...auditNumber, status,
        outcome: "succeeded", correlationId });
    const savedDays = restored ? restored.meal_days : mealDays;
    const content = {
      title: restored ? restored.title : transition ? previous!.title : title,
      description: restored ? restored.description : transition ? previous!.description : description,
      dietitian_name: transition ? previous!.dietitian_name ?? "" : account.full_name,
      foods: checked.foods,
      ...(savedDays === undefined ? {} : { meal_days: savedDays }),
      status, version,
    };
    const updatedAt = FieldValue.serverTimestamp();
    const published = status === "published" ? content : previous?.published ?? legacy;
    const update = {
      ...content, revision, client_id: clientId, assigned_by_id: assignment.team.dietitianId, assigned_by_role: "dietitian",
      updated_at: updatedAt, return_reason: action === "return" ? reason : null,
      ...(restoring && savedDays === undefined ? { meal_days: FieldValue.delete() } : {}),
      ...(published ? { published } : {}),
      ...(status === "published" ? { published_at: updatedAt } : {}),
      ...(status === "submitted" ? { latest_submission_version: version } : {}),
    };
    if (current.exists) transaction.update(ref, update);
    else transaction.create(ref, { ...update, created_at: updatedAt });
    const snapshotScope = { client_id: clientId, plan_id: ref.id, dietitian_id: assignment.team.dietitianId };
    if (preserveLegacy) transaction.create(legacyRef!, { ...legacy, ...snapshotScope });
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
    else if (transition.event !== "plan.submitted" && transition.event !== "plan.published") auditPlan(transition.event);
    for (const { includesRestriction, ...foodAcknowledgement } of checked.acknowledged) {
      audit.appendInTransaction(transaction, { actor: scopedActor,
        action: includesRestriction ? "plan.food_conflict_acknowledged" : "plan.allergy_acknowledged",
        targetType: "plan", targetId: ref.id, clientId, dietitianId: actor.uid, ...auditNumber, status,
        outcome: "succeeded", correlationId, foodAcknowledgement });
    }
    if (snapshot) {
      const event = status === "submitted" ? "plan.submitted" : "plan.published";
      const eventId = audit.appendWithEvent(transaction, {
        actor: scopedActor, action: event, targetType: "plan", targetId: ref.id, clientId,
        dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
        operationId: `${status}-v${version}`,
      }, event);
      transaction.create(versions.doc(String(version)), {
        ...content, ...snapshotScope, saved_by_id: actor.uid, saved_by_name: scopedActor.displayName, created_at: updatedAt,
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
