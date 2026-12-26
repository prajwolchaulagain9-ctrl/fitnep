import { DocumentSnapshot, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { FirestoreAuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate, nepalTimeZone } from "./nepal_time";
import { WaterTarget } from "./water_targets";

/**
 * Daily tracking, the streak and achievement badges.
 *
 * `client_engagement/{clientId}/days/{date}` keeps how each day ended up. It is
 * written in the same transaction as the meal or water entry that changed it.
 * Meals and water can only be recorded on the current Nepal day, so a past day
 * never changes: a later plan version, a hidden plan or an ended membership
 * cannot rewrite it. Nothing here is ever taken from the app.
 */
export const badgeIds = [
  "hydration_hero", "meal_champion", "consistency_star", "comeback_champion", "workout_warrior",
] as const;
export type BadgeId = typeof badgeIds[number];

/** Badges a water entry can cause, so undoing one can take them back. Recorded meals cannot be undone. */
const waterBadges: readonly BadgeId[] = ["hydration_hero", "consistency_star", "comeback_champion"];

export const streakBadgeDays = 7;
export const comebackMissedDays = 3;
const dayMillis = 86_400_000;

/** Meals planned for the day, and how many have any recorded status (skipped included). */
export type MealTracking = { planned: number; recorded: number };
export type DayFacts = { meals: MealTracking; water_ml: number; target: WaterTarget };

type StoredBadge = { status: "earned" | "reversed"; earned_on: string };
export type StoredDay = { tracked: boolean; meals_complete: boolean; streak: number; previous_tracked_date: string | null };
export type EngagementState = {
  today: string;
  lastTrackedDate: string | null;
  day: StoredDay | null;
  yesterdayStreak: number;
  badges: Partial<Record<BadgeId, StoredBadge>>;
};

export type DayOutcome = StoredDay & { lastTrackedDate: string | null; awarded: BadgeId[]; reversed: BadgeId[] };

/** Whole days between two Nepal dates. */
const daysBetween = (from: string, to: string) => Math.round((Date.parse(to) - Date.parse(from)) / dayMillis);

/**
 * Decides today's outcome.
 *
 * - A day is tracked with every planned meal recorded and some water. Without
 *   planned meals, water alone is enough.
 * - Once today's meals were complete they stay complete, so a plan published or
 *   revised later that day never takes the day away.
 * - The streak continues yesterday's; today never breaks it before it ends.
 * - Badges are earned once. Only an undo (`undoing`) can take one back, only
 *   on the day it was earned and only when its rule no longer holds.
 */
export function evaluateDay(state: EngagementState, facts: DayFacts, undoing = false): DayOutcome {
  const { planned, recorded } = facts.meals;
  const allRecorded = planned > 0 && recorded >= planned;
  const meals_complete = state.day?.meals_complete === true || planned === 0 || allRecorded;
  const tracked = meals_complete && facts.water_ml > 0;
  const previous_tracked_date = state.lastTrackedDate === state.today
    ? state.day?.previous_tracked_date ?? null : state.lastTrackedDate;
  const streak = tracked ? state.yesterdayStreak + 1 : 0;
  const missedDays = previous_tracked_date === null ? 0 : daysBetween(previous_tracked_date, state.today) - 1;
  const holds: Record<BadgeId, boolean> = {
    hydration_hero: facts.target.source === "dietitian" && facts.water_ml >= facts.target.target_ml,
    meal_champion: allRecorded,
    consistency_star: streak >= streakBadgeDays,
    comeback_champion: tracked && missedDays >= comebackMissedDays,
    // No workout can be assigned, approved or completed in FitNep yet.
    workout_warrior: false,
  };
  const earned = (id: BadgeId) => state.badges[id]?.status === "earned";
  return {
    tracked, meals_complete, streak, previous_tracked_date,
    lastTrackedDate: tracked ? state.today : previous_tracked_date,
    awarded: badgeIds.filter(id => holds[id] && !earned(id)),
    reversed: undoing
      ? waterBadges.filter(id => !holds[id] && earned(id) && state.badges[id]!.earned_on === state.today) : [],
  };
}

const headRef = (db: Firestore, clientId: string) => db.doc(`client_engagement/${clientId}`);
const dayRef = (db: Firestore, clientId: string, date: string) => headRef(db, clientId).collection("days").doc(date);
const badgeRef = (db: Firestore, clientId: string, id: BadgeId) => headRef(db, clientId).collection("badges").doc(id);

function storedDay(snapshot: DocumentSnapshot | undefined): StoredDay | null {
  if (!snapshot?.exists) return null;
  const previous = snapshot.get("previous_tracked_date");
  const streak = snapshot.get("streak");
  return {
    tracked: snapshot.get("tracked") === true,
    meals_complete: snapshot.get("meals_complete") === true,
    streak: Number.isSafeInteger(streak) ? streak as number : 0,
    previous_tracked_date: typeof previous === "string" ? previous : null,
  };
}

const lastDates = (today: string, count: number) => Array.from({ length: count }, (_, index) =>
  new Date(Date.parse(today) - (count - 1 - index) * dayMillis).toISOString().slice(0, 10));

/** The stored records for today; read before any write of the transaction. */
export async function readEngagement(db: Firestore, transaction: Transaction, clientId: string, now: number) {
  const today = nepalCalendarDate(now);
  const dates = lastDates(today, 7);
  const snapshots = await transaction.getAll(headRef(db, clientId),
    ...dates.map(date => dayRef(db, clientId, date)), ...badgeIds.map(id => badgeRef(db, clientId, id)));
  const days = dates.map((date, index) => ({ date, stored: storedDay(snapshots[index + 1]) }));
  const badges: EngagementState["badges"] = {};
  badgeIds.forEach((id, index) => {
    const snapshot = snapshots[1 + dates.length + index]!;
    const earned_on = snapshot.get("earned_on");
    if (snapshot.exists && typeof earned_on === "string") {
      badges[id] = { status: snapshot.get("status") === "earned" ? "earned" : "reversed", earned_on };
    }
  });
  const last = snapshots[0]!.get("last_tracked_date");
  const yesterday = days.at(-2)!.stored;
  const state: EngagementState = {
    today, badges, day: days.at(-1)!.stored,
    lastTrackedDate: typeof last === "string" && last <= today ? last : null,
    yesterdayStreak: yesterday?.tracked ? yesterday.streak : 0,
  };
  return { state, days };
}

/** Saves today's outcome with the change that caused it. Writes nothing for a day without any tracking. */
export function saveEngagement(db: Firestore, transaction: Transaction, clientId: string, state: EngagementState,
  facts: DayFacts, options: { now: number; actor: AuthenticatedUser; correlationId: string; undoing?: boolean },
): DayOutcome {
  const outcome = evaluateDay(state, facts, options.undoing);
  const { day, today } = state;
  const started = day !== null || facts.water_ml > 0 || facts.meals.recorded > 0;
  const savedAt = Timestamp.fromMillis(options.now);
  if (started && (day === null || day.tracked !== outcome.tracked || day.meals_complete !== outcome.meals_complete ||
      day.streak !== outcome.streak || day.previous_tracked_date !== outcome.previous_tracked_date)) {
    transaction.set(dayRef(db, clientId, today), {
      client_id: clientId, date: today, tracked: outcome.tracked, meals_complete: outcome.meals_complete,
      streak: outcome.streak, previous_tracked_date: outcome.previous_tracked_date, updated_at: savedAt,
    });
  }
  if (outcome.lastTrackedDate !== state.lastTrackedDate) {
    transaction.set(headRef(db, clientId),
      { client_id: clientId, last_tracked_date: outcome.lastTrackedDate, updated_at: savedAt });
  }
  const audit = new FirestoreAuditWriter(db);
  const record = (id: BadgeId, action: "achievement.awarded" | "achievement.reversed") =>
    audit.appendInTransaction(transaction, {
      actor: options.actor, action, outcome: "succeeded", correlationId: options.correlationId,
      targetType: "health_record", targetId: `${clientId}/achievements/${id}`, clientId,
    });
  for (const id of outcome.awarded) {
    transaction.set(badgeRef(db, clientId, id),
      { client_id: clientId, badge: id, status: "earned", earned_on: today, earned_at: savedAt });
    record(id, "achievement.awarded");
  }
  for (const id of outcome.reversed) {
    transaction.update(badgeRef(db, clientId, id), { status: "reversed", reversed_at: savedAt });
    record(id, "achievement.reversed");
  }
  return outcome;
}

/** Rounded down, so a goal never shows 100% before it is reached. */
const percent = (value: number, goal: number) => Math.min(100, Math.floor(value / goal * 100));

/** What the client's Home shows. Counts and dates only: no meal names, notes or photos. */
export function engagementView(state: EngagementState, days: readonly { date: string; stored: StoredDay | null }[],
  facts: DayFacts, outcome: DayOutcome) {
  const { planned, recorded } = facts.meals;
  const meals = planned > 0
    ? { active: true, planned, recorded: Math.min(recorded, planned), percent: percent(recorded, planned) }
    : { active: false, planned: 0, recorded: 0, percent: null };
  const water = { active: true, total_ml: facts.water_ml, target_ml: facts.target.target_ml,
    target_source: facts.target.source, percent: percent(facts.water_ml, facts.target.target_ml) };
  const active = [meals.percent, water.percent].filter((value): value is number => value !== null);
  return {
    today: state.today,
    time_zone: nepalTimeZone,
    goals: {
      meals, water,
      // Left out of the overall percentage until dietitians can assign workouts.
      workout: { active: false, status: "not_assigned" },
      overall_percent: Math.floor(active.reduce((sum, value) => sum + value, 0) / active.length),
    },
    streak: {
      current_days: outcome.tracked ? outcome.streak : state.yesterdayStreak,
      days: days.map(({ date, stored }) => ({
        date, today: date === state.today, tracked: date === state.today ? outcome.tracked : stored?.tracked === true,
      })),
    },
    badges: badgeIds.map(id => {
      const stored = state.badges[id];
      const earned_on = outcome.awarded.includes(id) ? state.today
        : stored?.status === "earned" ? stored.earned_on : null;
      return { id, available: id !== "workout_warrior", earned: earned_on !== null, earned_on };
    }),
  };
}
