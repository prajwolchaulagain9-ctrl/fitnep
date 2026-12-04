import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { DocumentData, DocumentReference, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, assignmentIncludesActor,
  getCurrentAssignment, identifier } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { dietPlanChecks, DietaryTag, dietaryTags, PlanFood as DayFood } from "./diet_plan_conflicts";
import { parsePlanDays, PlanDay, PlanDaySelection, planDayFoodItems, planDaySelectionFoodIds,
  resolvePlanDays } from "./diet_plan_days";
import { AuthenticatedUser } from "./domain";
import { parseIntake } from "./firestore_client_intake_repository";
import { ClientIntakeError } from "./client_intake_service";
import { parsePlanFoodSelections, PlanFoodItem, resolvePlanFoodItems } from "./food_catalogue";
import { customFoodsForPlan } from "./custom_foods";
import { checkedPlanFoods, PlanFood, planFoodAcknowledgements, planFoodIds } from "./meal_plan_foods";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { foodsMatchingReportedAllergies } from "./plan_food_allergies";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

const transitions = {
  submit: { from: "draft", to: "submitted", role: "dietitian", event: "plan.submitted" },
  return: { from: "submitted", to: "returned", role: "admin", event: "plan.returned" },
  approve: { from: "submitted", to: "approved", role: "admin", event: "plan.approved" },
  publish: { from: "approved", to: "published", role: "dietitian", event: "plan.published" },
} as const;

const planDayCount = 15;
type CatalogueDay = { meals: { food_ids: string[] }[] };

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
  if (restoreVersion === undefined) {
    const requested = dayDialect(input.days);
    if (requested === "daywise") {
      return writeDayWiseDietPlan(db, actor, clientId, planId, input, correlationId);
    }
    if (requested === "structured" || input.food_items !== undefined) {
      return writeStructuredDietPlan(db, actor, clientId, planId, input, correlationId);
    }
    if (input.days === undefined && planId !== undefined) {
      const stored = (await db.collection("diet_plans").doc(planId).get()).data();
      const layout = dayDialect(stored?.days);
      if (layout === "daywise") {
        return writeDayWiseDietPlan(db, actor, clientId, planId, input, correlationId);
      }
      if (stored !== undefined && (layout === "structured" || stored.food_items !== undefined)) {
        return writeStructuredDietPlan(db, actor, clientId, planId, input, correlationId);
      }
    }
  }
  return writeCatalogueDietPlan(db, actor, clientId, planId, input, correlationId, restoreVersion);
}

export function publicDietPlan(id: string, data: DocumentData, owner: boolean) {
  const fields = owner && data.status !== "published" && data.status !== undefined ? data.published : data;
  if (!fields) return null;
  const snapshot = dietPlanSnapshot(id, fields, owner, data.created_at);
  const structured = structuredSnapshot(fields, owner);
  return owner ? { ...snapshot, ...structured } : { ...snapshot, ...structured,
    revision: data.revision ?? data.version ?? 1,
    ...(data.status === "submitted" && data.updated_at instanceof Timestamp
      ? { submitted_at: data.updated_at.toDate().toISOString() } : {}) };
}

function structuredSnapshot(fields: DocumentData, owner: boolean) {
  const structured = dayDialect(fields.days) === "structured";
  return {
    ...(fields.days === undefined ? {} : {
      days: owner && structured ? clientStructuredDays(fields.days) : fields.days,
    }),
    ...(fields.food_items === undefined ? {} : { food_items: fields.food_items }),
  };
}

// Two independent day layouts share the `days` field: free-text foods with
// portions (structured) and catalogue meal titles with food ids (day-wise).
// The stored document decides which workflow and snapshot rules apply.
type DayDialect = "structured" | "daywise";

function dayDialect(value: unknown): DayDialect | undefined {
  if (!Array.isArray(value)) return undefined;
  for (const day of value) {
    if (!day || typeof day !== "object") continue;
    const meals = (day as { meals?: unknown }).meals;
    if (!Array.isArray(meals)) continue;
    for (const meal of meals) {
      if (!meal || typeof meal !== "object") continue;
      if (Array.isArray((meal as { items?: unknown }).items)) return "daywise";
      if (Array.isArray((meal as { foods?: unknown }).foods)) return "structured";
    }
  }
  return undefined;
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
  return data.status !== "draft" || Number.isSafeInteger(data.restored_from_version) ||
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

function readPlanDays(value: unknown): CatalogueDay[] {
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

function ingredientIds(days: CatalogueDay[] | undefined) {
  return days?.flatMap(day => day.meals.flatMap(meal => meal.food_ids)) ?? [];
}

function submissionDayIssues(days: CatalogueDay[]) {
  const empty = Array.from({ length: planDayCount }, (_, index) => index + 1)
    .filter(day => !days[day - 1]?.meals.length);
  return [
    ...(days.length === planDayCount ? [] : [`A diet plan must contain exactly ${planDayCount} days (found ${days.length}).`]),
    ...(empty.length ? [`Add at least one meal to ${empty.length === 1 ? "day" : "days"} ${empty.join(", ")}.`] : []),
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
  if (actor.role !== (transition?.role ?? "dietitian")) throw new PermissionDeniedError();
  const allowed = transition ? ["action", "version", "reason"]
    : ["title", "description", "draft", "version", "request_id", "days", "food_items"];
  if (Object.keys(input).some(key => !allowed.includes(key)) ||
      (input.draft !== undefined && typeof input.draft !== "boolean")) {
    throw new AccountInputError("The plan includes an unsupported field.");
  }
  if (input.days !== undefined && input.draft !== true) {
    throw new AccountInputError("Save the 15-day plan as a draft.");
  }
  const days = input.days === undefined ? undefined : parseStructuredDays(input.days);
  const title = typeof input.title === "string" ? input.title.trim() : "";
  const description = typeof input.description === "string" ? input.description.trim() : "";
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  if ((!transition && (!title || title.length > 120 || description.length > 10000 ||
      (input.description !== undefined && typeof input.description !== "string"))) ||
      (action === "return" ? !reason || reason.length > 500 : input.reason !== undefined)) {
    throw new AccountInputError(action === "return" ? "Enter a reason up to 500 characters." : "Supply a plan title and valid plan notes.");
  }
  if (input.food_items !== undefined && input.draft !== true) {
    throw new AccountInputError("Save food portions as a draft before submitting the plan.");
  }
  const selections = input.food_items === undefined ? undefined : parsePlanFoodSelections(input.food_items);
  if ((transition || (input.draft && planId) || input.version !== undefined) &&
      (!Number.isSafeInteger(input.version) || Number(input.version) < 1)) {
    throw new AccountInputError("Reload the plan to get the current version.");
  }
  const requestId = input.request_id === undefined ? undefined : identifier(input.request_id);
  const scopedId = requestId ? createHash("sha256").update(JSON.stringify([actor.uid, clientId, requestId])).digest("hex") : undefined;
  const requestFingerprint = !planId && scopedId && days
    ? createHash("sha256").update(JSON.stringify([title, description, days])).digest("hex")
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
    const previous = current.data();
    const previousFoods = previous?.food_items as PlanFoodItem[] | undefined;
    // Plan writes that read intake data require the same current sharing consent.
    if (actor.role === "admin" || input.draft || transition || previousFoods?.length) {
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
    }
    if (!planId && previous) {
      // The same creation request can be replayed after a lost response.
      if (days !== undefined && (previous.status !== "draft" || previous.title !== title ||
          previous.description !== description || (!isDeepStrictEqual(previous.days, days) &&
            (previous.version !== 1 || previous.request_fingerprint !== requestFingerprint)))) {
        throw new AccountInputError("This draft was already saved. Open it from the diet plan list to make changes.");
      }
      return;
    }
    const planDays: StructuredDay[] | undefined = days ?? previous?.days;
    if (!transition && planDays === undefined && !description && selections === undefined) {
      throw new AccountInputError("Supply a title and a diet plan description.");
    }
    if (!transition && planDays !== undefined && input.draft !== true) {
      throw new AccountInputError("Save the 15-day plan as a draft.");
    }
    const priorVersion = (previous?.version ?? 1) as number;
    const priorStatus = (previous?.status ?? "published") as string;
    if (input.version !== undefined && input.version !== priorVersion) {
      throw new AccountInputError("This plan version changed. Refresh before continuing.");
    }
    if (transition && priorStatus !== transition.from) {
      throw new AccountInputError("This plan status changed. Refresh before continuing.");
    }
    if (previous && !transition &&
        (priorStatus === "submitted" || (priorStatus === "approved" && !previousFoods?.length) ||
         (!input.draft && priorStatus !== "published"))) {
      throw new AccountInputError("Wait for the current plan decision before editing.");
    }
    // Older editors omit this field. An explicit empty list removes the foods.
    const selectedFoods = selections === undefined ? previousFoods : resolvePlanFoodItems(selections,
      await customFoodsForPlan(db, transaction, actor.uid, selections, previousFoods ?? []));
    if (selectedFoods?.length && action !== "return" && input.draft !== true) {
      const intake = (await transaction.get(db.doc(`client_intakes/${clientId}`))).data();
      if (intake && intake.status !== "draft" && (intake.client_id ?? clientId) === clientId) {
        const conflicts = foodsMatchingReportedAllergies(selectedFoods, intake.allergies ?? intake.food_allergies);
        if (conflicts.length) {
          const names = conflicts.slice(0, 4).join(", ");
          const extra = conflicts.length > 4 ? ` and ${conflicts.length - 4} more` : "";
          throw new AccountInputError(`Potential allergy conflict with ${names}${extra}. Review and replace these foods before continuing.`);
        }
      }
    }
    let checkedDays = planDays;
    let acknowledged = false;
    if (planDays && (days || action === "submit") && planDays.some(day => day.meals.some(meal =>
      meal.foods.some(food => Boolean(food.allergen_tags?.length || food.dietary_tag)),
    ))) {
      const intake = await transaction.get(db.doc("client_intakes/" + clientId));
      const checks = dietPlanChecks(
        intake.exists && intake.get("status") !== "draft" ? parseIntake(clientId, intake.data()) : undefined,
      );
      const validateFood = (food: DayFood, day: number) => {
        const conflicts = checks(food);
        const { acknowledgements: reasons = [], ...content } = food;
        if (action === "submit") {
          for (const [conflict, label] of conflicts) {
            if (!reasons.some(entry => entry.conflict === conflict && entry.reason.trim())) {
              throw new AccountInputError(
                "Day " + day + " · " + food.name + ". " + label +
                ". Edit the plan to remove the food or acknowledge the warning before submitting.",
              );
            }
          }
          return food;
        }
        const accepted = reasons.filter(entry => conflicts.has(entry.conflict));
        acknowledged ||= accepted.length > 0;
        return accepted.length ? { ...content, acknowledgements: accepted } : content;
      };
      checkedDays = mapStructuredFoods(planDays, validateFood);
    }
    const version = transition ? priorVersion : previous ? priorVersion + 1 : 1;
    const versionRef = ref.collection("versions").doc(String(version));
    const scopedActor = { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
    const auditPlan = (event: Parameters<FirestoreAuditWriter["appendInTransaction"]>[1]["action"], status: string) =>
      audit.appendInTransaction(transaction, { actor: scopedActor, action: event, targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, version, status,
        outcome: "succeeded", correlationId });
    const status = transition?.to ?? (input.draft ? "draft" : "published");
    const content = {
      title: transition ? previous!.title : title,
      description: transition ? previous!.description : description,
      dietitian_name: transition ? previous!.dietitian_name : account.full_name,
      ...(checkedDays === undefined ? {} : { days: checkedDays }),
      ...(selectedFoods === undefined ? {} : { food_items: selectedFoods }),
      status, version,
    };
    const updatedAt = FieldValue.serverTimestamp();
    const published = status === "published" ? { ...content,
      ...(checkedDays === undefined ? {} : { days: clientStructuredDays(checkedDays) }),
    } : previous?.published ??
      (previous && priorStatus === "published" ? { title: previous.title, description: previous.description,
        ...(previous.days === undefined ? {} : { days: clientStructuredDays(previous.days) }),
        dietitian_name: previous.dietitian_name ?? "", status: "published", version: priorVersion,
        ...(previous.food_items === undefined ? {} : { food_items: previous.food_items }) } : undefined);
    const update = {
      ...content, client_id: clientId, assigned_by_id: assignment.team.dietitianId, assigned_by_role: "dietitian",
      updated_at: updatedAt, return_reason: action === "return" ? reason : null,
      ...(published ? { published } : {}),
      ...(status === "published" ? { published_at: updatedAt } : {}),
    };
    if (current.exists) transaction.update(ref, update);
    else transaction.create(ref, { ...update, created_at: updatedAt,
      ...(requestFingerprint === undefined ? {} : { request_fingerprint: requestFingerprint }) });
    if (transition) transaction.update(versionRef, { status, return_reason: update.return_reason, updated_at: updatedAt });
    else transaction.create(versionRef, { ...content, client_id: clientId, plan_id: ref.id,
      dietitian_id: assignment.team.dietitianId, created_at: updatedAt });
    if (!transition) auditPlan(current.exists ? "plan.revised" : "plan.created", status);
    else if (transition.event !== "plan.published") auditPlan(transition.event, status);
    // The immutable plan version keeps reasons inside the clinical access boundary.
    if (acknowledged) auditPlan("plan.conflict_acknowledged", status);
    if (status === "published") audit.appendWithEvent(transaction, {
      actor: scopedActor, action: "plan.published", targetType: "plan", targetId: ref.id, clientId,
      dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
      operationId: `published-v${version}`,
    }, "plan.published");
  });
  return publicDietPlan(ref.id, (await ref.get()).data()!, false);
}

const mealTypes = new Set(["breakfast", "lunch", "dinner", "snack"]);
const mealTime = /^(?:[01]\d|2[0-3]):[0-5]\d$/;

type StructuredDay = ReturnType<typeof parseStructuredDays>[number];

function mapStructuredFoods(days: StructuredDay[], project: (food: DayFood, day: number) => DayFood): StructuredDay[] {
  return days.map(day => ({ ...day, meals: day.meals.map(meal => ({
    ...meal, foods: meal.foods.map(food => project(food, day.day)),
  })) }));
}

function clientStructuredDays(days: StructuredDay[]): StructuredDay[] {
  return mapStructuredFoods(days, ({ name, portion }) => ({ name, portion }));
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
      if (typeof type !== "string" || !mealTypes.has(type) || typeof time !== "string" || !mealTime.test(time)) {
        throw new AccountInputError(`Each meal on day ${day} needs a valid meal type and time.`);
      }
      if (!Array.isArray(foods) || foods.length < 1 || foods.length > 12) {
        throw new AccountInputError(`Each meal on day ${day} needs between 1 and 12 foods.`);
      }
      const items = foods.map(parseStructuredFood);
      return { type, time, foods: items, notes: planText(notes === undefined ? "" : notes, "Special notes", 500, true) };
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
// ---- Day-wise catalogue plans (meal titles with food ids and amounts) ----
// Barsha's day-wise layout, kept separate so its stored documents keep
// their meal titles and resolved food items.
async function writeDayWiseDietPlan(
  db: Firestore, actor: AuthenticatedUser, clientId: string, planId: string | undefined,
  input: Record<string, unknown>, correlationId: string,
) {
  const action = input.action;
  if (action !== undefined && (typeof action !== "string" || !Object.hasOwn(transitions, action) || !planId)) {
    throw new AccountInputError("Choose a valid plan action.");
  }
  const transition = action === undefined ? undefined : transitions[action as keyof typeof transitions];
  if (actor.role !== (transition?.role ?? "dietitian")) throw new PermissionDeniedError();
  const allowed = transition ? ["action", "version", "reason"] :
    ["title", "description", "draft", "version", "request_id", "food_items", "days"];
  if (Object.keys(input).some(key => !allowed.includes(key)) ||
      (input.draft !== undefined && typeof input.draft !== "boolean")) {
    throw new AccountInputError("The plan includes an unsupported field.");
  }
  const title = typeof input.title === "string" ? input.title.trim() : "";
  const description = typeof input.description === "string" ? input.description.trim() : "";
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  if ((!transition && (!title || title.length > 120 || !description || description.length > 10000)) ||
      (action === "return" ? !reason || reason.length > 500 : input.reason !== undefined)) {
    throw new AccountInputError(action === "return" ? "Enter a reason up to 500 characters." : "Supply a title and a diet plan description.");
  }
  if (input.days !== undefined && input.food_items !== undefined) {
    throw new AccountInputError("Use either day-wise meals or a flat food list, not both.");
  }
  if ((input.food_items !== undefined || input.days !== undefined) && input.draft !== true) {
    throw new AccountInputError("Save food portions as a draft before submitting the plan.");
  }
  const selections = input.food_items === undefined ? undefined : parsePlanFoodSelections(input.food_items);
  const daySelections = input.days === undefined ? undefined : parsePlanDays(input.days);
  if ((transition || (input.draft && planId) || input.version !== undefined) &&
      (!Number.isSafeInteger(input.version) || Number(input.version) < 1)) {
    throw new AccountInputError("Reload the plan to get the current version.");
  }
  const requestId = input.request_id === undefined ? undefined : identifier(input.request_id);
  const scopedId = requestId ? createHash("sha256").update(JSON.stringify([actor.uid, clientId, requestId])).digest("hex") : undefined;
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
    const previous = current.data();
    const previousFoods = previous?.food_items as PlanFoodItem[] | undefined;
    const previousDays = previous?.days as PlanDay[] | undefined;
    // A plan keeps one content layout for its lifetime. Converting a flat plan
    // to day-wise content (or the reverse) would silently reorganize it.
    if ((input.days !== undefined && previousFoods !== undefined) ||
        (input.food_items !== undefined && previousDays !== undefined)) {
      throw new AccountInputError("This plan already uses a different meal layout. Start a new plan to use this content.");
    }
    // Plan writes that read intake data require the same current sharing consent.
    if (actor.role === "admin" || input.draft || transition || previousFoods?.length || previousDays?.length) {
      const [accepted, sharing] = await Promise.all([
        new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
        new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
      ]);
      if (!accepted || !sharing.shareNutritionRecords) throw new PermissionDeniedError();
    }
    if (!planId && current.exists) return; // Retry of the same scoped creation.
    const priorVersion = (previous?.version ?? 1) as number;
    const priorStatus = (previous?.status ?? "published") as string;
    if (input.version !== undefined && input.version !== priorVersion) {
      throw new AccountInputError("This plan version changed. Refresh before continuing.");
    }
    if (transition && priorStatus !== transition.from) {
      throw new AccountInputError("This plan status changed. Refresh before continuing.");
    }
    if (previous && !transition &&
        (priorStatus === "submitted" || (priorStatus === "approved" && !previousFoods?.length && !previousDays?.length) ||
         (!input.draft && priorStatus !== "published"))) {
      throw new AccountInputError("Wait for the current plan decision before editing.");
    }
    // Older editors omit this field. An explicit empty list removes the foods.
    const selectedFoods = selections === undefined ? previousFoods : resolvePlanFoodItems(selections,
      await customFoodsForPlan(db, transaction, actor.uid, selections, previousFoods ?? []));
    const selectedDays = daySelections === undefined ? previousDays : resolvePlanDays(daySelections,
      await customFoodsForPlan(db, transaction, actor.uid, planDaySelectionFoodIds(daySelections)
        .map(food_id => ({ food_id })),
        [...(previousFoods ?? []), ...(previousDays === undefined ? [] : planDayFoodItems(previousDays))]));
    const allSelectedFoods = selectedFoods ?? (selectedDays === undefined ? undefined : planDayFoodItems(selectedDays));
    if (allSelectedFoods?.length && action !== "return" && input.draft !== true) {
      const intake = (await transaction.get(db.doc(`client_intakes/${clientId}`))).data();
      if (intake && intake.status !== "draft" && (intake.client_id ?? clientId) === clientId) {
        const conflicts = foodsMatchingReportedAllergies(allSelectedFoods, intake.allergies ?? intake.food_allergies);
        if (conflicts.length) {
          const names = conflicts.slice(0, 4).join(", ");
          const extra = conflicts.length > 4 ? ` and ${conflicts.length - 4} more` : "";
          throw new AccountInputError(`Potential allergy conflict with ${names}${extra}. Review and replace these foods before continuing.`);
        }
      }
    }
    const version = transition ? priorVersion : previous ? priorVersion + 1 : 1;
    const versionRef = ref.collection("versions").doc(String(version));
    const scopedActor = { ...actor, displayName: account.full_name || actor.displayName || actor.uid };
    const auditPlan = (event: Parameters<FirestoreAuditWriter["appendInTransaction"]>[1]["action"], status: string) =>
      audit.appendInTransaction(transaction, { actor: scopedActor, action: event, targetType: "plan",
        targetId: ref.id, clientId, dietitianId: assignment.team.dietitianId, version, status,
        outcome: "succeeded", correlationId });
    const status = transition?.to ?? (input.draft ? "draft" : "published");
    const content = {
      title: transition ? previous!.title : title,
      description: transition ? previous!.description : description,
      dietitian_name: transition ? previous!.dietitian_name : account.full_name,
      ...(selectedFoods === undefined ? {} : { food_items: selectedFoods }),
      ...(selectedDays === undefined ? {} : { days: selectedDays }),
      status, version,
    };
    const updatedAt = FieldValue.serverTimestamp();
    const published = status === "published" ? content : previous?.published ??
      (previous && priorStatus === "published" ? { title: previous.title, description: previous.description,
        dietitian_name: previous.dietitian_name ?? "", status: "published", version: priorVersion,
        ...(previous.food_items === undefined ? {} : { food_items: previous.food_items }),
        ...(previous.days === undefined ? {} : { days: previous.days }) } : undefined);
    const update = {
      ...content, client_id: clientId, assigned_by_id: assignment.team.dietitianId, assigned_by_role: "dietitian",
      updated_at: updatedAt, return_reason: action === "return" ? reason : null,
      ...(published ? { published } : {}),
      ...(status === "published" ? { published_at: updatedAt } : {}),
    };
    if (current.exists) transaction.update(ref, update);
    else transaction.create(ref, { ...update, created_at: updatedAt });
    if (transition) transaction.update(versionRef, { status, return_reason: update.return_reason, updated_at: updatedAt });
    else transaction.create(versionRef, { ...content, client_id: clientId, plan_id: ref.id,
      dietitian_id: assignment.team.dietitianId, created_at: updatedAt });
    if (!transition) auditPlan(current.exists ? "plan.revised" : "plan.created", status);
    else if (transition.event !== "plan.published") auditPlan(transition.event, status);
    if (status === "published") audit.appendWithEvent(transaction, {
      actor: scopedActor, action: "plan.published", targetType: "plan", targetId: ref.id, clientId,
      dietitianId: assignment.team.dietitianId, version, status, outcome: "succeeded", correlationId,
      operationId: `published-v${version}`,
    }, "plan.published");
  });
  return publicDietPlan(ref.id, (await ref.get()).data()!, false);
}
