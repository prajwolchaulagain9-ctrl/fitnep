import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";
import { accountFrom, AccountInputError, accountMatchesActor, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { isCataloguePlanDays } from "./diet_plan_days";
import { publicDietPlan } from "./diet_plan_workflow";
import type { AuthenticatedUser } from "./domain";
import { nepalOffsetMinutes } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

type VisiblePlan = NonNullable<ReturnType<typeof publicDietPlan>>;
type DailyPlan = { plan: VisiblePlan; day: number; scheduled_date: string };
const dayMillis = 86_400_000;

const nepalDate = (instant: number) =>
  new Date(instant + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);

async function todayPlan(db: Firestore, transaction: Transaction, clientId: string, now: number): Promise<DailyPlan | null> {
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  let latest: VisiblePlan | null = null;
  let latestStart = -Infinity;
  for (const document of plans.docs) {
    const plan = publicDietPlan(document.id, document.data(), true);
    if (!plan || plan.status !== "published") continue;
    const startsAt = Date.parse(("published_at" in plan ? plan.published_at : null) ?? plan.created_at ?? "");
    if (startsAt <= now && startsAt > latestStart) {
      latest = plan;
      latestStart = startsAt;
    }
  }
  if (!latest) return null;
  const scheduled_date = nepalDate(now);
  const day = (Date.parse(scheduled_date) - Date.parse(nepalDate(latestStart))) / dayMillis + 1;
  return { plan: latest, day, scheduled_date };
}

function mealKeys({ plan, day }: DailyPlan): string[] {
  if (Array.isArray(plan.days)) {
    const selected = isCataloguePlanDays(plan.days) ? plan.days[day - 1]
      : plan.days.find(entry => entry.day === day);
    const meals: unknown = selected?.meals;
    return Array.isArray(meals) ? meals.map((_meal, index) => `meal-${index}`) : [];
  }
  if (Array.isArray(plan.food_items)) {
    const foods = plan.food_items;
    const slots = ["breakfast", "lunch", "dinner", "snack"].filter(meal =>
      foods.some(food => food.slot?.day === day && food.slot?.meal === meal));
    if (slots.length) return slots.map(slot => `slot-${slot}`);
  }
  const legacyMeals = day <= 15 && Array.isArray(plan.meal_days) ? plan.meal_days[day - 1]?.meals : null;
  return Array.isArray(legacyMeals) ? legacyMeals.filter(meal => Array.isArray(meal?.food_ids))
    .map((_meal, index) => `meal-${index}`) : [];
}

function logRef(db: Firestore, clientId: string, daily: DailyPlan) {
  return db.doc(`client_meal_logs/${clientId}/days/${daily.scheduled_date}/plans/${daily.plan.id}:${daily.plan.version}`);
}

export async function readDailyMeals(db: Firestore, transaction: Transaction, clientId: string) {
  const daily = await todayPlan(db, transaction, clientId, Date.now());
  if (!daily || mealKeys(daily).length === 0) return { plan: null };
  const log = await transaction.get(logRef(db, clientId, daily));
  return { ...daily, statuses: log.get("statuses") ?? {} };
}

export async function saveDailyMealStatus(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
  const { scheduled_date, plan_id, plan_version, meal_key, status } = input;
  if (Object.keys(input).some(key => !["scheduled_date", "plan_id", "plan_version", "meal_key", "status"].includes(key)) ||
      typeof scheduled_date !== "string" || typeof meal_key !== "string" ||
      !Number.isSafeInteger(plan_version) || (status !== "logged" && status !== "skipped")) {
    throw new AccountInputError("Invalid meal status request.");
  }
  const planId = identifier(plan_id);
  const now = Date.now();
  return db.runTransaction(async transaction => {
    const account = accountFrom(clientId, (await transaction.get(db.doc(`users/${clientId}`))).data());
    if (!accountMatchesActor(account, actor) ||
        !(await new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction))) {
      throw new PermissionDeniedError();
    }
    const daily = await todayPlan(db, transaction, clientId, now);
    if (!daily || daily.scheduled_date !== scheduled_date || daily.plan.id !== planId ||
        daily.plan.version !== plan_version || !mealKeys(daily).includes(meal_key)) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const ref = logRef(db, clientId, daily);
    const statuses = (await transaction.get(ref)).get("statuses") ?? {};
    const existing = statuses[meal_key];
    if (existing === "logged" || existing === "skipped") return existing;
    transaction.set(ref, { client_id: clientId, scheduled_date, plan_id: planId, plan_version,
      statuses: { ...statuses, [meal_key]: status }, updated_at: FieldValue.serverTimestamp() });
    return status;
  });
}
