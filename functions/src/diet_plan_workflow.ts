import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { DocumentData, FieldValue, Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, assignmentIncludesActor,
  getCurrentAssignment, identifier } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { dietPlanChecks, DietaryTag, dietaryTags, PlanFood } from "./diet_plan_conflicts";
import { AuthenticatedUser } from "./domain";
import { parseIntake } from "./firestore_client_intake_repository";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { parsePlanFoodSelections, PlanFoodItem, resolvePlanFoodItems } from "./food_catalogue";
import { customFoodsForPlan } from "./custom_foods";
import { foodsMatchingReportedAllergies } from "./plan_food_allergies";

const transitions = {
  submit: { from: "draft", to: "submitted", role: "dietitian", event: "plan.submitted" },
  return: { from: "submitted", to: "returned", role: "admin", event: "plan.returned" },
  approve: { from: "submitted", to: "approved", role: "admin", event: "plan.approved" },
  publish: { from: "approved", to: "published", role: "dietitian", event: "plan.published" },
} as const;

export function publicDietPlan(id: string, data: DocumentData, owner: boolean) {
  const fields = owner && data.status !== "published" && data.status !== undefined ? data.published : data;
  if (!fields) return null;
  return { id, title: fields.title, description: fields.description, dietitian_name: fields.dietitian_name,
    ...(fields.days === undefined ? {} : { days: owner ? clientPlanDays(fields.days) : fields.days }),
    status: fields.status ?? "published", version: fields.version ?? 1,
    ...(fields.food_items === undefined ? {} : { food_items: fields.food_items }),
    ...(owner ? {} : { return_reason: fields.return_reason ?? null }),
    created_at: data.created_at instanceof Timestamp ? data.created_at.toDate().toISOString() : null };
}

export async function writeDietPlan(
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
  const days = input.days === undefined ? undefined : parsePlanDays(input.days);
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
    const planDays: PlanDay[] | undefined = days ?? previous?.days;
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
      const validateFood = (food: PlanFood, day: number) => {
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
      checkedDays = mapPlanFoods(planDays, validateFood);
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
      ...(checkedDays === undefined ? {} : { days: clientPlanDays(checkedDays) }),
    } : previous?.published ??
      (previous && priorStatus === "published" ? { title: previous.title, description: previous.description,
        ...(previous.days === undefined ? {} : { days: clientPlanDays(previous.days) }),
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

type PlanDay = ReturnType<typeof parsePlanDays>[number];

function mapPlanFoods(days: PlanDay[], project: (food: PlanFood, day: number) => PlanFood): PlanDay[] {
  return days.map(day => ({ ...day, meals: day.meals.map(meal => ({
    ...meal, foods: meal.foods.map(food => project(food, day.day)),
  })) }));
}

function clientPlanDays(days: PlanDay[]): PlanDay[] {
  return mapPlanFoods(days, ({ name, portion }) => ({ name, portion }));
}

function parsePlanDays(value: unknown) {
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
      const items = foods.map(parsePlanFood);
      return { type, time, foods: items, notes: planText(notes === undefined ? "" : notes, "Special notes", 500, true) };
    });
    return { day, meals };
  });
  if (days.every(day => day.meals.length === 0)) {
    throw new AccountInputError("Add at least one meal before saving.");
  }
  return days;
}

function parsePlanFood(value: unknown): PlanFood {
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
