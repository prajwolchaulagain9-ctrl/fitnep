export const adherenceStatuses = ["followed", "partly_followed", "replaced", "skipped"] as const;
export type MealAdherenceStatus = typeof adherenceStatuses[number];

export type MealTrackingState = "pending" | "logged";

export type MealAdherenceRecord = {
  client_id: string;
  plan_id: string;
  plan_version: number;
  meal_id: string;
  local_date: string;
  tracking_state: MealTrackingState;
  adherence_status: MealAdherenceStatus | null;
  updated_at?: string | number | Date;
};

/**
 * Initial daily meal adherence scoring. Keep these values here so the client
 * and dietitian dashboards always use the same points for every status.
 * Uploading a photo is never part of the score.
 */
export interface MealAdherenceScoring {
  readonly maxPointsPerMeal: number;
  readonly points: Readonly<Record<MealAdherenceStatus, number>>;
}

export const defaultMealAdherenceScoring: MealAdherenceScoring = {
  maxPointsPerMeal: 100,
  points: {
    followed: 100,
    partly_followed: 50,
    replaced: 50,
    skipped: 0,
  },
};

export type DailyAdherenceSummary = {
  scheduled_meals: number;
  reported_meals: number;
  pending_meals: number;
  earned_points: number;
  eligible_points: number;
  percentage: number;
  is_complete: boolean;
};

export type CalculateDailyAdherenceInput = {
  clientId: string;
  planId: string;
  planVersion: number;
  localDate: string;
  scheduledMealIds: readonly string[];
  records: Iterable<MealAdherenceRecord>;
  legacyStatuses?: Readonly<Record<string, string | undefined>>;
  scoring?: MealAdherenceScoring;
};

const newerRecord = (incoming: MealAdherenceRecord, current: MealAdherenceRecord) => {
  const incomingTime = timestampMillis(incoming.updated_at);
  const currentTime = timestampMillis(current.updated_at);
  return incomingTime >= currentTime ? incoming : current;
};

function timestampMillis(value: MealAdherenceRecord["updated_at"]): number {
  if (value instanceof Date) return value.getTime();
  if (typeof value === "number") return Number.isFinite(value) ? value : 0;
  if (typeof value === "string") {
    const millis = Date.parse(value);
    return Number.isFinite(millis) ? millis : 0;
  }
  return 0;
}

function legacyAdherence(status: string | undefined): MealAdherenceStatus | null {
  if (status === "skipped") return "skipped";
  if (status === "logged" || status === "followed" || status === "partly_followed" ||
      status === "replaced") {
    return status === "logged" ? "followed" : status;
  }
  return null;
}

export function emptyDailyAdherence(): DailyAdherenceSummary {
  return {
    scheduled_meals: 0,
    reported_meals: 0,
    pending_meals: 0,
    earned_points: 0,
    eligible_points: 0,
    percentage: 0,
    is_complete: false,
  };
}

/**
 * Calculates one client's adherence for a plan version and Nepal calendar day.
 *
 * - Only records matching client, plan, plan version and local date count.
 * - Each scheduled meal is counted at most once; duplicate records resolve to
 *   the newest record instead of adding points.
 * - Pending meals are excluded from the denominator and are never treated as
 *   Skipped. For an in-progress day the percentage uses reported meals only.
 * - When all scheduled meals are reported, the denominator is all scheduled
 *   meals (the same as all reported meals, each counted once).
 * - Days without scheduled meals return 0% instead of dividing by zero.
 */
export function calculateDailyAdherence({
  clientId,
  planId,
  planVersion,
  localDate,
  scheduledMealIds,
  records,
  legacyStatuses = {},
  scoring = defaultMealAdherenceScoring,
}: CalculateDailyAdherenceInput): DailyAdherenceSummary {
  const scheduled = new Set<string>();
  for (const mealId of scheduledMealIds) {
    if (mealId.trim()) scheduled.add(mealId);
  }
  if (scheduled.size === 0) return emptyDailyAdherence();

  const effective = new Map<string, MealAdherenceRecord>();
  for (const record of records) {
    if (record.client_id !== clientId || record.plan_id !== planId ||
        record.plan_version !== planVersion || record.local_date !== localDate ||
        !scheduled.has(record.meal_id)) {
      continue;
    }
    const current = effective.get(record.meal_id);
    effective.set(record.meal_id, current ? newerRecord(record, current) : record);
  }

  for (const [mealId, rawStatus] of Object.entries(legacyStatuses)) {
    if (!scheduled.has(mealId) || effective.has(mealId)) continue;
    const adherence = legacyAdherence(rawStatus);
    if (!adherence) continue;
    effective.set(mealId, {
      client_id: clientId,
      plan_id: planId,
      plan_version: planVersion,
      meal_id: mealId,
      local_date: localDate,
      tracking_state: "logged",
      adherence_status: adherence,
      updated_at: 0,
    });
  }

  let reportedMeals = 0;
  let earnedPoints = 0;
  for (const record of effective.values()) {
    if (record.tracking_state !== "logged" || !record.adherence_status) continue;
    const points = scoring.points[record.adherence_status];
    if (points === undefined) continue;
    reportedMeals++;
    earnedPoints += points;
  }

  const eligiblePoints = reportedMeals * scoring.maxPointsPerMeal;
  const rawPercentage = eligiblePoints === 0 ? 0 : (earnedPoints / eligiblePoints) * 100;
  const percentage = Math.min(100, Math.max(0, rawPercentage));
  return {
    scheduled_meals: scheduled.size,
    reported_meals: reportedMeals,
    pending_meals: scheduled.size - reportedMeals,
    earned_points: earnedPoints,
    eligible_points: eligiblePoints,
    percentage,
    is_complete: reportedMeals === scheduled.size,
  };
}
