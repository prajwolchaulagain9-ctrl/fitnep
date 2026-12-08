import { FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { accountFrom, AccountInputError, accountMatchesActor, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { isCataloguePlanDays } from "./diet_plan_days";
import { publicDietPlan } from "./diet_plan_workflow";
import type { AuthenticatedUser } from "./domain";
import { nepalOffsetMinutes } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

type VisiblePlan = NonNullable<ReturnType<typeof publicDietPlan>>;
type DatedPlan = { plan: VisiblePlan; start: Timestamp | null; rank: number };
type DailyPlan = { plan: VisiblePlan; day: number; scheduled_date: string };
const dayMillis = 86_400_000;
const legacyDayLimit = 15;

const nepalDate = (instant: number) =>
  new Date(instant + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);

async function planForDate(db: Firestore, transaction: Transaction, clientId: string,
  now: number, scheduled_date: string) {
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  let latest: DatedPlan | null = null;
  let upcoming: DatedPlan | null = null;
  for (const document of plans.docs) {
    const data = document.data();
    const plan = publicDietPlan(document.id, data, true);
    if (!plan || plan.status !== "published") continue;
    const storedStart = data.published_at ?? data.created_at;
    const start = storedStart instanceof Timestamp ? storedStart : null;
    const rank = start?.toMillis() ?? (data.created_at instanceof Timestamp ? data.created_at.toMillis() : -Infinity);
    if (rank > now) {
      if (start && (!upcoming || rank < upcoming.rank)) upcoming = { plan, start, rank };
    } else if (!latest || rank > latest.rank) {
      latest = { plan, start, rank };
    }
  }
  const selected = latest ?? upcoming;
  if (!selected) return { daily: null, plan_period: null };
  if (!selected.start) return { daily: null, plan_period: null, plan_start_unavailable: true };
  const length = planLength(selected.plan);
  if (!length) return { daily: null, plan_period: null };
  const start = nepalDate(selected.start.toMillis());
  const startDay = Date.parse(start) / dayMillis;
  const end = new Date((startDay + length - 1) * dayMillis).toISOString().slice(0, 10);
  const plan_period = { start, end };
  if (!latest) return { daily: null, plan_period, plan_not_started: true };
  const day = Date.parse(scheduled_date) / dayMillis - startDay + 1;
  return { daily: day >= 1 && day <= length ? { plan: latest.plan, day, scheduled_date } : null, plan_period };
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

function logRef(db: Firestore, clientId: string, daily: DailyPlan) {
  return db.doc(`client_meal_logs/${clientId}/days/${daily.scheduled_date}/plans/${daily.plan.id}:${daily.plan.version}`);
}

export async function readDailyMeals(db: Firestore, transaction: Transaction, clientId: string, date?: string) {
  const now = Date.now();
  const today = nepalDate(now);
  const scheduled_date = date ?? today;
  const { daily, ...period } = await planForDate(db, transaction, clientId, now, scheduled_date);
  const dates = { scheduled_date, today, ...period, ...(daily ? { day: daily.day } : {}) };
  if (!daily || mealKeys(daily).length === 0) return { ...dates, plan: null };
  const log = await transaction.get(logRef(db, clientId, daily));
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
    const { daily } = await planForDate(db, transaction, clientId, now, nepalDate(now));
    if (!daily || daily.scheduled_date !== scheduled_date || daily.plan.id !== planId ||
        daily.plan.version !== plan_version || !mealKeys(daily).includes(meal_key)) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const ref = logRef(db, clientId, daily);
    const statuses = (await transaction.get(ref)).get("statuses") ?? {};
    const existing = statuses[meal_key];
    if (existing === "logged" || existing === "skipped") {
      return { status: existing, already_recorded: true };
    }
    transaction.set(ref, { client_id: clientId, scheduled_date, plan_id: planId, plan_version,
      statuses: { ...statuses, [meal_key]: status }, updated_at: FieldValue.serverTimestamp() });
    return { status, already_recorded: false };
  });
}
