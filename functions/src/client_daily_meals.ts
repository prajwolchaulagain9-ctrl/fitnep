import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";
import { accountFrom, AccountInputError, accountMatchesActor, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { readOnboardingRecords } from "./client_onboarding_progress";
import { isCataloguePlanDays } from "./diet_plan_days";
import { publicDietPlan } from "./diet_plan_workflow";
import type { AuthenticatedUser } from "./domain";
import { advanceMealReminderRevision } from "./meal_reminder_revision";
import { nepalOffsetMinutes, storedTimeMillis } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

type VisiblePlan = NonNullable<ReturnType<typeof publicDietPlan>>;
type DatedPlan = { plan: VisiblePlan; start: number };
type DailyPlan = { plan: VisiblePlan; day: number; scheduled_date: string };
const dayMillis = 86_400_000;
const legacyDayLimit = 15;

const nepalDate = (instant: number) =>
  new Date(instant + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);

async function assignedMealPlan(db: Firestore, transaction: Transaction, clientId: string) {
  const { publicationAfter } = await readOnboardingRecords(db, clientId, transaction, true, false);
  if (publicationAfter === null) return null;
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  let latest: DatedPlan | null = null;
  for (const document of plans.docs) {
    const data = document.data();
    const plan = publicDietPlan(document.id, data, true, publicationAfter);
    if (!plan || plan.status !== "published") continue;
    const savedAt = data.status === "published" ? data.created_at : data.published?.created_at;
    const start = storedTimeMillis(data.published_at ?? savedAt ?? data.created_at);
    if (Number.isFinite(start) && (!latest || start > latest.start)) {
      latest = { plan, start };
    }
  }
  if (!latest) return null;
  const length = planLength(latest.plan);
  if (!length) return null;
  const start = nepalDate(latest.start);
  const end = new Date(Date.parse(start) + (length - 1) * dayMillis).toISOString().slice(0, 10);
  return { plan: latest.plan, plan_period: { start, end } };
}

async function planForDate(db: Firestore, transaction: Transaction, clientId: string, scheduled_date: string) {
  const assigned = await assignedMealPlan(db, transaction, clientId);
  if (!assigned) return { daily: null, plan_period: null };
  const { plan, plan_period } = assigned;
  const day = (Date.parse(scheduled_date) - Date.parse(plan_period.start)) / dayMillis + 1;
  const daily = day >= 1 && scheduled_date <= plan_period.end ? { plan, day, scheduled_date } : null;
  return { daily, plan_period };
}

export async function readMealReminderPlan(db: Firestore, transaction: Transaction, clientId: string) {
  const assigned = await assignedMealPlan(db, transaction, clientId);
  if (!assigned) return { scope: "plan", plan: null, plan_period: null };
  const scheduled_date = nepalDate(Date.now());
  const { plan, plan_period } = assigned;
  if (scheduled_date < plan_period.start || scheduled_date > plan_period.end) {
    return { scope: "plan", ...assigned };
  }
  const log = await transaction.get(logRef(db, clientId, plan, scheduled_date));
  const statuses = log.get("statuses");
  return { scope: "plan", ...assigned, ...(statuses ? { scheduled_date, statuses } : {}) };
}

function planLength(plan: VisiblePlan): number {
  if (Array.isArray(plan.days)) {
    return isCataloguePlanDays(plan.days) ? plan.days.length : Math.max(0, ...plan.days.map(day => day.day));
  }
  const legacyLength = Array.isArray(plan.meal_days) ? Math.min(plan.meal_days.length, legacyDayLimit) : 0;
  const foods = Array.isArray(plan.food_items) ? plan.food_items : [];
  return foods.reduce<number>((length, food) => Math.max(length, food.slot?.day ?? 0), legacyLength);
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
  const legacyMeals = day <= legacyDayLimit && Array.isArray(plan.meal_days) ? plan.meal_days[day - 1]?.meals : null;
  return Array.isArray(legacyMeals) ? legacyMeals.filter(meal => Array.isArray(meal?.food_ids))
    .map((_meal, index) => `meal-${index}`) : [];
}

function logRef(db: Firestore, clientId: string, plan: VisiblePlan, scheduledDate: string) {
  return db.doc(`client_meal_logs/${clientId}/days/${scheduledDate}/plans/${plan.id}:${plan.version}`);
}

export async function readDailyMeals(db: Firestore, transaction: Transaction, clientId: string, date?: string) {
  const now = Date.now();
  const today = nepalDate(now);
  const scheduled_date = date ?? today;
  const { daily, ...period } = await planForDate(db, transaction, clientId, scheduled_date);
  const dates = { scheduled_date, today, ...period, ...(daily ? { day: daily.day } : {}) };
  if (!daily || mealKeys(daily).length === 0) return { ...dates, plan: null };
  const log = await transaction.get(logRef(db, clientId, daily.plan, scheduled_date));
  return { ...dates, plan: daily.plan, statuses: log.get("statuses") ?? {} };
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
    const { daily } = await planForDate(db, transaction, clientId, nepalDate(now));
    if (!daily || daily.scheduled_date !== scheduled_date || daily.plan.id !== planId ||
        daily.plan.version !== plan_version || !mealKeys(daily).includes(meal_key)) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const ref = logRef(db, clientId, daily.plan, scheduled_date);
    const statuses = (await transaction.get(ref)).get("statuses") ?? {};
    const existing = statuses[meal_key];
    if (existing === "logged" || existing === "skipped") {
      return { status: existing, already_recorded: true };
    }
    transaction.set(ref, { client_id: clientId, scheduled_date, plan_id: planId, plan_version,
      statuses: { ...statuses, [meal_key]: status }, updated_at: FieldValue.serverTimestamp() });
    if (status === "logged") advanceMealReminderRevision(db, transaction, clientId);
    return { status, already_recorded: false };
  });
}
