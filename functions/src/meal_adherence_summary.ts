import { nepalCalendarDate as nepalDate } from "./nepal_time";
import { Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import {
  DatedPlan, dayInPlan, isScheduledMealDate, mealKeys, mealLogForDay, mealStatusesAcrossVersions,
  publishedSchedule,
} from "./client_daily_meals";
import { readOnboardingRecords } from "./client_onboarding_progress";
import { isCataloguePlanDays } from "./diet_plan_days";
import { nepalOffsetMinutes } from "./nepal_time";

/** The longest range one request may cover, today included. */
export const maxMealAdherenceDays = 90;

const dayMillis = 86_400_000;

export type MealAdherenceRange = { from: string; to: string };

/**
 * Counts for one Nepal calendar day. Meal names, foods, times and plan
 * content are never part of it.
 */
export type MealAdherenceDay = {
  date: string;
  /** False when no published plan schedules a meal that day. */
  has_plan: boolean;
  /** True only for today, which is not over yet. */
  in_progress: boolean;
  planned: number;
  logged: number;
  /** Skipped meals count as not followed. */
  skipped: number;
  /**
   * Neither logged nor skipped, and due: reported apart, not counted as
   * skipped. Today it leaves out meals that are not due yet.
   */
  not_recorded: number;
  /**
   * Today only: meals neither logged nor skipped whose time is still ahead,
   * or that have no time. Always 0 for past days.
   */
  upcoming: number;
  /**
   * logged / (logged + skipped + not_recorded) × 100, rounded; null without a
   * plan, or today while nothing is due or recorded yet. On past days the
   * denominator is every planned meal; today it is provisional ("so far").
   */
  adherence_percent: number | null;
};

/** One planned meal: its status key and, when the plan gives one, its Nepal time (HH:mm). */
export type PlannedMeal = { key: string; time: string | null };

const mealTime = /^(?:[01]\d|2[0-3]):[0-5]\d$/;

const nextDate = (date: string) => new Date(Date.parse(date) + dayMillis).toISOString().slice(0, 10);

/** Accepts only `from` and `to`, both Nepal dates, at most 90 days, not after today. */
export function parseMealAdherenceRange(query: Record<string, unknown>, now = Date.now()): MealAdherenceRange {
  if (Object.keys(query).some(key => key !== "from" && key !== "to")) {
    throw new AccountInputError("Only from and to can be used to choose meal adherence dates.");
  }
  const { from, to } = query;
  if (!isScheduledMealDate(from) || !isScheduledMealDate(to)) {
    throw new AccountInputError("Choose valid from and to dates (YYYY-MM-DD).");
  }
  if (from > to) throw new AccountInputError("The from date must be on or before the to date.");
  if (to > nepalDate(now)) throw new AccountInputError("Dates after today cannot be chosen.");
  if ((Date.parse(to) - Date.parse(from)) / dayMillis + 1 > maxMealAdherenceDays) {
    throw new AccountInputError(`Choose a range of ${maxMealAdherenceDays} days or fewer.`);
  }
  return { from, to };
}

/** The instant a meal at `time` (Nepal wall clock) on `date` is due. */
export function mealDueAt(date: string, time: string): number {
  return Date.parse(`${date}T${time}:00Z`) - nepalOffsetMinutes * 60_000;
}

/**
 * Counts one day's planned meals; statuses for meals not on that day are
 * ignored. Today, a meal counts once it is logged or skipped (even early) or
 * once its time has passed; until then, or all day without a time, it is
 * upcoming and left out of the percentage.
 */
export function adherenceDay(date: string, now: number, meals: readonly PlannedMeal[] | null,
  statuses: Readonly<Record<string, unknown>> = {}): MealAdherenceDay {
  const in_progress = date === nepalDate(now);
  if (!meals?.length) {
    return { date, has_plan: false, in_progress, planned: 0, logged: 0, skipped: 0, not_recorded: 0, upcoming: 0,
      adherence_percent: null };
  }
  const status = (meal: PlannedMeal) => statuses[meal.key];
  const logged = meals.filter(meal => status(meal) === "logged").length;
  const skipped = meals.filter(meal => status(meal) === "skipped").length;
  const unrecorded = meals.filter(meal => status(meal) !== "logged" && status(meal) !== "skipped");
  const upcoming = in_progress
    ? unrecorded.filter(meal => meal.time === null || mealDueAt(date, meal.time) > now).length : 0;
  const not_recorded = unrecorded.length - upcoming;
  const counted = logged + skipped + not_recorded;
  return { date, has_plan: true, in_progress, planned: meals.length, logged, skipped, not_recorded, upcoming,
    adherence_percent: counted ? Math.round(logged / counted * 100) : null };
}

/** The day's meals with their times, in the order `mealKeys` numbers them. */
function plannedMeals(daily: Parameters<typeof mealKeys>[0]): PlannedMeal[] {
  const keys = mealKeys(daily);
  const { plan, day } = daily;
  const days: unknown = plan.days;
  const selected = Array.isArray(days)
    ? (isCataloguePlanDays(days) ? days[day - 1] : days.find(entry => entry?.day === day)) : undefined;
  const meals: unknown = selected?.meals;
  return keys.map((key, index) => {
    // Only day-wise plans carry times; older formats and free-text times count as having none.
    const time: unknown = Array.isArray(meals) && key === `meal-${index}` ? meals[index]?.time : undefined;
    return { key, time: typeof time === "string" && mealTime.test(time) ? time : null };
  });
}

/**
 * Every published version of every plan for the client, oldest first. The
 * head document stands for its own current version; earlier published
 * versions come from `diet_plans/{id}/versions`, with the same rules the meal
 * photo check uses for an older version.
 */
async function publishedTimeline(db: Firestore, transaction: Transaction, clientId: string) {
  const { publicationAfter } = await readOnboardingRecords(db, clientId, transaction, true, false);
  if (publicationAfter === null) return [];
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  const histories = await Promise.all(plans.docs.map(plan => transaction.get(plan.ref.collection("versions"))));
  const byVersion = new Map<string, DatedPlan>();
  const key = (schedule: DatedPlan) => `${schedule.plan.id}:${schedule.plan.version}`;
  plans.docs.forEach((plan, index) => {
    for (const version of histories[index]!.docs) {
      const saved = version.data();
      if (saved.status !== "published" || saved.client_id !== clientId || saved.plan_id !== plan.id ||
          !Number.isSafeInteger(saved.version) || String(saved.version) !== version.id) continue;
      const schedule = publishedSchedule(plan.id, {
        ...saved, published_at: saved.published_at ?? saved.updated_at ?? saved.created_at,
      }, publicationAfter);
      if (schedule) byVersion.set(key(schedule), schedule);
    }
    const head = publishedSchedule(plan.id, plan.data(), publicationAfter);
    if (head) byVersion.set(key(head), head);
  });
  return [...byVersion.values()].sort((left, right) => left.start - right.start);
}

/** The version in force at the end of `date`: the latest one published by then. */
function scheduleOn(timeline: readonly DatedPlan[], date: string) {
  let current: DatedPlan | null = null;
  for (const schedule of timeline) {
    if (nepalDate(schedule.start) > date) break;
    current = schedule;
  }
  return current;
}

/** Daily counts for a validated range, read inside the audited health read. */
export async function readMealAdherence(db: Firestore, transaction: Transaction, clientId: string,
  { from, to }: MealAdherenceRange, now = Date.now()) {
  const timeline = await publishedTimeline(db, transaction, clientId);
  const days: MealAdherenceDay[] = [];
  const planIds = new Set<string>();
  for (let date = from; date <= to; date = nextDate(date)) {
    const schedule = scheduleOn(timeline, date);
    const daily = schedule ? dayInPlan(schedule, date).daily : null;
    const meals = daily ? plannedMeals(daily) : [];
    if (!daily || !meals.length) {
      days.push(adherenceDay(date, now, null));
      continue;
    }
    // On the day a plan is replaced, meals recorded before the change still count.
    const { statuses } = timeline.length > 1 && nepalDate(schedule!.start) === date
      ? await mealStatusesAcrossVersions(db, transaction, clientId, daily, timeline)
      : await mealLogForDay(db, transaction, clientId, daily);
    days.push(adherenceDay(date, now, meals, statuses));
    planIds.add(daily.plan.id);
  }
  return { data: { from, to, today: nepalDate(now), time_zone: "Asia/Kathmandu", days }, recordIds: [...planIds] };
}
