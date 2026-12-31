import { dailyReplacements, foodSwap } from "./food_swaps";
import { randomUUID } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { accountFrom, AccountInputError, accountMatchesActor, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { MealTracking, readEngagement, saveEngagement } from "./client_engagement";
import { readOnboardingRecords } from "./client_onboarding_progress";
import { isCataloguePlanDays } from "./diet_plan_days";
import { publicDietPlan } from "./diet_plan_workflow";
import type { AuthenticatedUser } from "./domain";
import { advanceMealReminderRevision } from "./meal_reminder_revision";
import {
  adherenceStatuses,
  calculateDailyAdherence,
  emptyDailyAdherence,
  type DailyAdherenceSummary,
  type MealAdherenceStatus,
} from "./meal_adherence";
import { nepalCalendarDate, nepalTimeZone, storedTimeMillis } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { readWaterDay } from "./water_day";
import { readWaterTarget } from "./water_targets";

type VisiblePlan = NonNullable<ReturnType<typeof publicDietPlan>>;
export type DatedPlan = { plan: VisiblePlan; start: number };
type DailyPlan = { plan: VisiblePlan; day: number; scheduled_date: string };

export type ScheduledMealIdentity = {
  plan_id: string;
  plan_version: number;
  scheduled_date: string;
  meal_key: string;
};

const dayMillis = 86_400_000;
const legacyDayLimit = 15;
const maxMealNoteLength = 500;
const maxMealPhotoUrlLength = 2000;
type MealRecord = {
  client_id: string; plan_id: string; plan_version: number; meal_id: string;
  meal_name: string; tracking_state: "logged"; adherence_status: MealAdherenceStatus;
  note: string | null; photo_url: string | null; local_date: string; timezone: string;
  logged_at: string; updated_at: string;
};
type StoredMealRecord = Omit<MealRecord, "logged_at" | "updated_at"> & {
  logged_at: Timestamp | string; updated_at: Timestamp | string;
};
type MealEditHistoryEntry = {
  previous_status: MealAdherenceStatus | null;
  updated_status: MealAdherenceStatus;
  previous_note: string | null;
  updated_note: string | null;
  previous_photo_url: string | null;
  updated_photo_url: string | null;
  edited_at: Timestamp;
};
type WrittenMealRecord = Omit<MealRecord, "logged_at" | "updated_at"> & {
  logged_at: FieldValue | Timestamp; updated_at: FieldValue; history?: MealEditHistoryEntry[];
};
type DayMeal = { key: string; name: string; time: string | null; reminderId?: string };

export type PublicMealHistoryEntry = {
  previous_status: MealAdherenceStatus | null;
  updated_status: MealAdherenceStatus;
  previous_note: string | null;
  updated_note: string | null;
  previous_photo_url: string | null;
  updated_photo_url: string | null;
  edited_at: string;
};

export type ClientMealAdherenceMeal = {
  key: string;
  name: string;
  scheduled_time: string | null;
  plan_id: string;
  plan_version: number;
  tracking_state: "pending" | "logged";
  adherence_status: MealAdherenceStatus | null;
  note: string | null;
  photo_url: string | null;
  logged_at: string | null;
  updated_at: string | null;
  history: PublicMealHistoryEntry[];
};

export type ClientMealAdherenceDay = {
  scheduled_date: string;
  today: string;
  plan_period: { start: string; end: string } | null;
  day?: number;
  plan: { id: string; version: number; title: string; status: string | null } | null;
  adherence: DailyAdherenceSummary;
  meals: ClientMealAdherenceMeal[];
  reported_meals: number;
  pending_meals: number;
};

const mealTypeNames: Record<string, string> = {
  early_morning: "Early Morning", breakfast: "Breakfast", lunch: "Lunch",
  snack: "Snack", dinner: "Dinner",
};
const slotMealNames: Record<string, string> = {
  breakfast: "Breakfast", lunch: "Lunch", dinner: "Dinner", snack: "Snack",
};

const planDay = (date: string, start: string) => (Date.parse(date) - Date.parse(start)) / dayMillis + 1;

export function isScheduledMealDate(value: unknown): value is string {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;
}

export function parseScheduledMealIdentity(input: Record<string, unknown>): ScheduledMealIdentity {
  const { plan_id, plan_version, scheduled_date, meal_key } = input;
  if (typeof plan_version !== "number" || !Number.isSafeInteger(plan_version) || plan_version < 1 ||
      !isScheduledMealDate(scheduled_date) || typeof meal_key !== "string" || !meal_key) {
    throw new AccountInputError("Invalid meal schedule request.");
  }
  return { plan_id: identifier(plan_id), plan_version, scheduled_date, meal_key };
}

export function publishedSchedule(id: string, data: DocumentData, publicationAfter: number): DatedPlan | null {
  const plan = publicDietPlan(id, data, true, publicationAfter);
  if (plan?.status !== "published") return null;
  const savedAt = data.status === "published" ? data.created_at : data.published?.created_at;
  const start = storedTimeMillis(data.published_at ?? savedAt ?? data.created_at);
  return Number.isFinite(start) ? { plan, start } : null;
}

async function publishedMealSchedules(db: Firestore, transaction: Transaction, clientId: string) {
  const { publicationAfter } = await readOnboardingRecords(db, clientId, transaction, true, false);
  if (publicationAfter === null) return null;
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  const schedules = new Map<string, DatedPlan>();
  const add = (schedule: DatedPlan | null) => {
    if (!schedule) return;
    const key = `${schedule.plan.id}:${schedule.plan.version}`;
    if (!schedules.has(key)) schedules.set(key, schedule);
  };
  for (const document of plans.docs) {
    add(publishedSchedule(document.id, document.data(), publicationAfter));
  }
  const versions = await Promise.all(plans.docs.map(document =>
    transaction.get(document.ref.collection("versions"))));
  versions.forEach((rows, index) => {
    const planId = plans.docs[index]!.id;
    for (const snapshot of rows.docs) {
      const data = snapshot.data();
      if (data.status !== "published") continue;
      add(publishedSchedule(planId, {
        ...data,
        published_at: data.published_at ?? data.updated_at ?? data.created_at,
      }, publicationAfter));
    }
  });
  return [...schedules.values()];
}

function latestPublishedSchedule(schedules: readonly DatedPlan[]): DatedPlan | null {
  let latest: DatedPlan | null = null;
  for (const schedule of schedules) {
    if (!latest || schedule.start > latest.start ||
        (schedule.start === latest.start && schedule.plan.version > latest.plan.version)) {
      latest = schedule;
    }
  }
  return latest;
}

/** A historical date keeps the exact plan version that was assigned on that Nepal day. */
const scheduleForDate = (schedules: readonly DatedPlan[], scheduled_date: string) =>
  latestPublishedSchedule(schedules.filter(schedule =>
    nepalCalendarDate(schedule.start) <= scheduled_date)) ?? latestPublishedSchedule(schedules);

async function planForDate(db: Firestore, transaction: Transaction, clientId: string, scheduled_date: string) {
  const schedules = await publishedMealSchedules(db, transaction, clientId);
  const assigned = schedules && scheduleForDate(schedules, scheduled_date);
  if (!assigned) return { daily: null, plan_period: null, revisedSchedules: null };
  // Only a plan that starts on this date can have replaced one the client was already recording against.
  const revised = schedules.length > 1 && nepalCalendarDate(assigned.start) === scheduled_date;
  return { ...dayInPlan(assigned, scheduled_date), revisedSchedules: revised ? schedules : null };
}

export function dayInPlan({ plan, start: publicationTime }: DatedPlan, scheduled_date: string) {
  const length = planLength(plan);
  if (!length) return { daily: null, plan_period: null };
  const start = nepalCalendarDate(publicationTime);
  const end = new Date(Date.parse(start) + (length - 1) * dayMillis).toISOString().slice(0, 10);
  const day = planDay(scheduled_date, start);
  const daily = day >= 1 && day <= length ? { plan, day, scheduled_date } : null;
  return { daily, plan_period: { start, end } };
}

export async function readMealReminderPlan(db: Firestore, transaction: Transaction, clientId: string) {
  const schedules = await publishedMealSchedules(db, transaction, clientId);
  const assigned = schedules ? latestPublishedSchedule(schedules) : null;
  const today = nepalCalendarDate(Date.now());
  const empty = { scope: "plan", today, plan: null, plan_period: null };
  if (!assigned) return empty;
  const { daily, plan_period } = dayInPlan(assigned, today);
  if (!plan_period) return empty;
  const schedule = { scope: "plan", today, plan: assigned.plan, plan_period };
  if (!daily) return schedule;
  const { statuses } = await mealLogForDay(db, transaction, clientId, daily, true);
  return Object.keys(statuses).length ? { ...schedule, scheduled_date: today, statuses } : schedule;
}

function planLength(plan: VisiblePlan): number {
  if (Array.isArray(plan.days)) {
    if (isCataloguePlanDays(plan.days)) return plan.days.length;
    const numbered = plan.days.map(day => (day as Record<string, unknown> | null)?.day);
    if (numbered.every(day => typeof day === "number" && Number.isSafeInteger(day))) {
      return Math.max(0, ...numbered as number[]);
    }
    return plan.days.length;
  }
  const legacyLength = Array.isArray(plan.meal_days) ? Math.min(plan.meal_days.length, legacyDayLimit) : 0;
  const foods = Array.isArray(plan.food_items) ? plan.food_items : [];
  return foods.reduce<number>((length, food) => Math.max(length, food.slot?.day ?? 0), legacyLength);
}

function dayMeals(daily: DailyPlan): DayMeal[] {
  const { plan, day } = daily;
  if (Array.isArray(plan.days)) {
    const days = plan.days as unknown[];
    const catalogue = isCataloguePlanDays(days);
    const selectedRaw = catalogue ? days[day - 1] : days.find(entry => {
      const record = entry as Record<string, unknown> | null;
      return record?.day === day;
    }) ?? days[day - 1];
    const selected = selectedRaw as Record<string, unknown> | undefined;
    const meals = selected?.meals;
    if (!Array.isArray(meals)) return [];
    const entries = meals.map((meal, index) => ({
      meal: (meal && typeof meal === "object" ? meal : {}) as Record<string, unknown>,
      index,
    }));
    if (!catalogue) {
      entries.sort((left, right) => {
        const leftTime = typeof left.meal.time === "string" ? left.meal.time : "";
        const rightTime = typeof right.meal.time === "string" ? right.meal.time : "";
        const order = leftTime.localeCompare(rightTime);
        return order !== 0 ? order : left.index - right.index;
      });
    }
    return entries.map(({ meal }, index) => {
      const title = typeof meal.title === "string" ? meal.title.trim() : "";
      const type = typeof meal.type === "string" ? meal.type : "";
      const name = title || mealTypeNames[type] || type || `Meal ${index + 1}`;
      const time = typeof meal.time === "string" && meal.time.trim()
        ? meal.time.trim()
        : null;
      const reminder = meal.reminder_id;
      return {
        key: `meal-${index}`, name, time,
        ...(typeof reminder === "string" && reminder ? { reminderId: reminder } : {}),
      };
    });
  }
  if (Array.isArray(plan.food_items)) {
    const foods = plan.food_items as unknown[];
    const slots = ["breakfast", "lunch", "dinner", "snack"].filter(meal =>
      foods.some(food => {
        const record = food as Record<string, unknown> | null;
        const slot = record?.slot as Record<string, unknown> | undefined;
        return slot?.day === day && slot?.meal === meal;
      }));
    if (slots.length) return slots.map(slot => ({
      key: `slot-${slot}`, name: slotMealNames[slot] ?? slot, time: null,
    }));
  }
  const legacyDays = day <= legacyDayLimit && Array.isArray(plan.meal_days)
    ? plan.meal_days as unknown[] : null;
  const legacyDay = legacyDays?.[day - 1] as Record<string, unknown> | undefined;
  const legacyMeals = legacyDay?.meals;
  if (!Array.isArray(legacyMeals)) return [];
  return legacyMeals.filter(meal => Array.isArray((meal as Record<string, unknown> | null)?.food_ids))
    .map((_meal, index) => ({ key: `meal-${index}`, name: `Meal ${index + 1}`, time: null }));
}

export function mealKeys(daily: DailyPlan): string[] {
  return dayMeals(daily).map(meal => meal.key);
}

function storedTimeISO(value: unknown): string | null {
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (typeof value === "string") {
    const millis = Date.parse(value);
    if (Number.isFinite(millis)) return new Date(millis).toISOString();
  }
  return null;
}

function storedMealRecord(value: unknown): MealRecord | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const record = value as Record<string, unknown>;
  const loggedAt = storedTimeISO(record.logged_at);
  const updatedAt = storedTimeISO(record.updated_at);
  const adherence = record.adherence_status;
  const rawNote = record.note;
  const rawPhotoUrl = record.photo_url;
  if (typeof record.client_id !== "string" || typeof record.plan_id !== "string" ||
      typeof record.plan_version !== "number" || typeof record.meal_id !== "string" ||
      typeof record.meal_name !== "string" || record.tracking_state !== "logged" ||
      typeof adherence !== "string" ||
      !(adherenceStatuses as readonly string[]).includes(adherence) ||
      !isScheduledMealDate(record.local_date) || record.timezone !== nepalTimeZone ||
      !loggedAt || !updatedAt ||
      (rawNote !== undefined && rawNote !== null && typeof rawNote !== "string") ||
      (rawPhotoUrl !== undefined && rawPhotoUrl !== null && typeof rawPhotoUrl !== "string")) {
    return null;
  }
  return {
    client_id: record.client_id, plan_id: record.plan_id, plan_version: record.plan_version,
    meal_id: record.meal_id, meal_name: record.meal_name, tracking_state: "logged",
    adherence_status: adherence as MealAdherenceStatus,
    note: typeof rawNote === "string" && rawNote.length ? rawNote : null,
    photo_url: typeof rawPhotoUrl === "string" && rawPhotoUrl.length ? rawPhotoUrl : null,
    local_date: record.local_date, timezone: record.timezone,
    logged_at: loggedAt, updated_at: updatedAt,
  };
}

function storedMealHistory(value: unknown): PublicMealHistoryEntry[] {
  if (!value || typeof value !== "object" || Array.isArray(value)) return [];
  const raw = (value as Record<string, unknown>).history;
  if (!Array.isArray(raw)) return [];
  const entries: PublicMealHistoryEntry[] = [];
  for (const item of raw) {
    if (!item || typeof item !== "object" || Array.isArray(item)) continue;
    const entry = item as Record<string, unknown>;
    const updated = entry.updated_status;
    const previous = entry.previous_status;
    const editedAt = storedTimeISO(entry.edited_at);
    const validStatus = (status: unknown): status is MealAdherenceStatus =>
      typeof status === "string" && (adherenceStatuses as readonly string[]).includes(status);
    if (!validStatus(updated) || !editedAt ||
        (previous !== null && previous !== undefined && !validStatus(previous))) {
      continue;
    }
    const textOrNull = (rawValue: unknown) =>
      typeof rawValue === "string" && rawValue.length ? rawValue : null;
    entries.push({
      previous_status: validStatus(previous) ? previous : null,
      updated_status: updated,
      previous_note: textOrNull(entry.previous_note),
      updated_note: textOrNull(entry.updated_note),
      previous_photo_url: textOrNull(entry.previous_photo_url),
      updated_photo_url: textOrNull(entry.updated_photo_url),
      edited_at: editedAt,
    });
  }
  return entries;
}

function logRef(db: Firestore, clientId: string, plan: VisiblePlan, scheduledDate: string) {
  return db.doc(`client_meal_logs/${clientId}/days/${scheduledDate}/plans/${plan.id}:${plan.version}`);
}

export async function mealLogForDay(db: Firestore, transaction: Transaction, clientId: string, daily: DailyPlan,
  inheritEarlierStatuses = false) {
  const { plan, scheduled_date } = daily;
  const ref = logRef(db, clientId, plan, scheduled_date);
  const document = await transaction.get(ref);
  const saved: Record<string, string> = document.get("statuses") ?? {};
  const rawRecords: unknown = document.get("records");
  const savedRecords: Record<string, unknown> = rawRecords && typeof rawRecords === "object" &&
    !Array.isArray(rawRecords) ? { ...(rawRecords as Record<string, unknown>) } : {};
  if (!inheritEarlierStatuses) return { ref, saved, statuses: saved, records: savedRecords };
  const keys = new Map(dayMeals(daily).flatMap(meal =>
    meal.reminderId ? [[meal.reminderId, meal.key] as const] : []));
  if (keys.size === 0 || plan.version <= 1) return { ref, saved, statuses: saved, records: savedRecords };

  const logs = await transaction.get(ref.parent.where("plan_id", "==", plan.id));
  const earlier = logs.docs.filter(log => log.get("client_id") === clientId &&
    Number.isSafeInteger(log.get("plan_version")) && log.get("plan_version") < plan.version)
    .sort((left, right) => right.get("plan_version") - left.get("plan_version"));
  if (!earlier.length) return { ref, saved, statuses: saved, records: savedRecords };

  const versions = db.collection(`diet_plans/${plan.id}/versions`);
  const snapshots = await transaction.getAll(...earlier.map(log => versions.doc(String(log.get("plan_version")))));
  const statuses = { ...saved };
  snapshots.forEach((snapshot, index) => {
    const days = snapshot.get("days");
    const start = storedTimeMillis(snapshot.get("updated_at") ?? snapshot.get("created_at"));
    if (snapshot.get("status") !== "published" || snapshot.get("client_id") !== clientId ||
        !Number.isFinite(start) || !isCataloguePlanDays(days)) return;
    const original = days[planDay(scheduled_date, nepalCalendarDate(start)) - 1]?.meals ?? [];
    const previous = earlier[index]!.get("statuses");
    original.forEach((meal, position) => {
      const key = keys.get(meal.reminder_id ?? `meal-${position}`);
      const status = previous?.[`meal-${position}`];
      if (key && statuses[key] === undefined && (status === "logged" || status === "skipped")) statuses[key] = status;
    });
  });
  return { ref, saved, statuses, records: savedRecords };
}

type SavedMealStatus = { plan_id: string; plan_version: number; meal_key: string; status: "logged" | "skipped" };

/**
 * The day's recorded meals when the plan was replaced that same day. Meals
 * recorded against an earlier version (or plan) still count for the matching
 * meal of the current one: the same reminder ID, else the same meal name, each
 * earlier meal at most once. Nothing is copied or rewritten, and a meal the
 * new plan no longer has is not counted.
 */
export async function mealStatusesAcrossVersions(db: Firestore, transaction: Transaction, clientId: string,
  daily: DailyPlan, schedules: readonly DatedPlan[], saving?: SavedMealStatus) {
  const { plan, scheduled_date } = daily;
  const terminal = (value: unknown): value is "logged" | "skipped" => value === "logged" || value === "skipped";
  const logs = await transaction.get(logRef(db, clientId, plan, scheduled_date).parent);
  const saved = new Map<string, Record<string, unknown>>();
  for (const log of logs.docs) {
    if (log.get("client_id") === clientId) saved.set(log.id, { ...(log.get("statuses") ?? {}) });
  }
  if (saving) {
    const id = `${saving.plan_id}:${saving.plan_version}`;
    saved.set(id, { ...saved.get(id), [saving.meal_key]: saving.status });
  }
  const meals = dayMeals(daily);
  const statuses: Record<string, "logged" | "skipped"> = {};
  const own = saved.get(`${plan.id}:${plan.version}`) ?? {};
  for (const { key } of meals) if (terminal(own[key])) statuses[key] = own[key];
  const carried: Record<string, "logged" | "skipped"> = {};
  const name = (meal: DayMeal) => meal.name.trim().toLowerCase();
  const earlier = schedules.filter(({ plan: other, start }) => nepalCalendarDate(start) <= scheduled_date &&
    !(other.id === plan.id && other.version === plan.version) && saved.has(`${other.id}:${other.version}`))
    .sort((left, right) => right.start - left.start);
  for (const schedule of earlier) {
    const previous = dayInPlan(schedule, scheduled_date).daily;
    const previousStatuses = saved.get(`${schedule.plan.id}:${schedule.plan.version}`)!;
    const matched = new Set<string>();
    for (const meal of previous ? dayMeals(previous) : []) {
      const status = previousStatuses[meal.key];
      if (!terminal(status)) continue;
      const free = meals.filter(({ key }) => !matched.has(key));
      const candidates = [
        ...free.filter(entry => meal.reminderId !== undefined && entry.reminderId === meal.reminderId),
        ...free.filter(entry => name(entry) === name(meal)),
      ];
      // A meal recorded again under the new version uses up its earlier record.
      const target = candidates.find(({ key }) => statuses[key] !== undefined) ?? candidates[0];
      if (!target) continue;
      matched.add(target.key);
      if (statuses[target.key] === undefined) statuses[target.key] = carried[target.key] = status;
    }
  }
  return { statuses, carried };
}

/** How many of the day's planned meals have any recorded status. Adherence is a separate figure. */
export async function readMealTracking(db: Firestore, transaction: Transaction, clientId: string,
  scheduled_date: string, known?: { schedules: readonly DatedPlan[]; saving: SavedMealStatus }): Promise<MealTracking> {
  const schedules = known?.schedules ?? await publishedMealSchedules(db, transaction, clientId);
  const assigned = schedules && scheduleForDate(schedules, scheduled_date);
  const daily = assigned ? dayInPlan(assigned, scheduled_date).daily : null;
  const planned = daily ? mealKeys(daily).length : 0;
  if (!schedules || !daily || planned === 0) return { planned: 0, recorded: 0 };
  const { statuses } = await mealStatusesAcrossVersions(db, transaction, clientId, daily, schedules, known?.saving);
  return { planned, recorded: Object.keys(statuses).length };
}

function matchesScheduledMeal(daily: DailyPlan, identity: ScheduledMealIdentity): boolean {
  return daily.plan.id === identity.plan_id && daily.plan.version === identity.plan_version &&
    daily.scheduled_date === identity.scheduled_date && mealKeys(daily).includes(identity.meal_key);
}

async function assertCurrentMealClient(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, clientId: string) {
  const account = accountFrom(clientId, (await transaction.get(db.doc(`users/${clientId}`))).data());
  if (!accountMatchesActor(account, actor) ||
      !(await new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction))) {
    throw new PermissionDeniedError();
  }
}

export async function requireClientScheduledMeal(db: Firestore, transaction: Transaction,
  actor: AuthenticatedUser, clientId: string, input: Record<string, unknown>) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
  const identity = parseScheduledMealIdentity(input);
  await assertCurrentMealClient(db, transaction, actor, clientId);
  const ref = db.collection("diet_plans").doc(identity.plan_id);
  const [head, { publicationAfter }] = await Promise.all([
    transaction.get(ref), readOnboardingRecords(db, clientId, transaction, true, false),
  ]);
  const unavailable = () => new AccountInputError("The selected meal is not in your published schedule.");
  const current = head.data();
  if (!current || current.client_id !== clientId || publicationAfter === null) throw unavailable();

  let schedule = publishedSchedule(ref.id, current, publicationAfter);
  if (schedule?.plan.version !== identity.plan_version) {
    // An offline photo may arrive after the plan is revised. Validate its original published version.
    const saved = (await transaction.get(ref.collection("versions").doc(String(identity.plan_version)))).data();
    if (saved?.status !== "published" || saved.client_id !== clientId ||
        saved.plan_id !== ref.id || saved.version !== identity.plan_version) throw unavailable();
    schedule = publishedSchedule(ref.id, {
      ...saved, published_at: saved.published_at ?? saved.updated_at ?? saved.created_at,
    }, publicationAfter);
  }
  const daily = schedule && dayInPlan(schedule, identity.scheduled_date).daily;
  if (!daily || !matchesScheduledMeal(daily, identity)) throw unavailable();
  return { client_id: clientId, ...identity };
}

async function readDailyMealState(
  db: Firestore, transaction: Transaction, clientId: string, scheduled_date: string,
) {
  const now = Date.now();
  const today = nepalCalendarDate(now);
  const { daily, revisedSchedules, ...period } = await planForDate(db, transaction, clientId, scheduled_date);
  const dates = { scheduled_date, today, ...period, ...(daily ? { day: daily.day } : {}) };
  const scheduledMeals = daily ? dayMeals(daily) : [];
  if (!daily || scheduledMeals.length === 0) {
    return { dates, daily, scheduledMeals, statuses: {} as Record<string, string>,
      publicRecords: {} as Record<string, MealRecord>,
      histories: {} as Record<string, PublicMealHistoryEntry[]>, revisedSchedules,
      adherence: emptyDailyAdherence() };
  }
  const { statuses, records } = await mealLogForDay(db, transaction, clientId, daily);
  const allowedKeys = new Set(scheduledMeals.map(meal => meal.key));
  const publicRecords: Record<string, MealRecord> = {};
  const histories: Record<string, PublicMealHistoryEntry[]> = {};
  for (const [mealKey, raw] of Object.entries(records)) {
    const record = storedMealRecord(raw);
    if (record && allowedKeys.has(mealKey) && record.client_id === clientId &&
        record.plan_id === daily.plan.id && record.plan_version === daily.plan.version &&
        record.meal_id === mealKey && record.local_date === scheduled_date) {
      publicRecords[mealKey] = record;
      const history = storedMealHistory(raw);
      if (history.length) histories[mealKey] = history;
    }
  }
  const adherence = calculateDailyAdherence({
    clientId,
    planId: daily.plan.id,
    planVersion: daily.plan.version,
    localDate: scheduled_date,
    scheduledMealIds: scheduledMeals.map(meal => meal.key),
    records: Object.values(publicRecords),
    legacyStatuses: statuses,
  });
  return { dates, daily, scheduledMeals, statuses, publicRecords, histories, revisedSchedules, adherence };
}

export async function swapDailyFood(db: Firestore, tx: Transaction, actor: AuthenticatedUser,
  clientId: string, input: Record<string, unknown>) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
  const identity = parseScheduledMealIdentity(input);
  await assertCurrentMealClient(db, tx, actor, clientId);
  const { daily } = await planForDate(db, tx, clientId, identity.scheduled_date);
  if (!daily || !matchesScheduledMeal(daily, identity)) {
    throw new AccountInputError("Reload your published meal schedule.");
  }
  return foodSwap(db, tx, clientId, daily, identity, input);
}

export async function readDailyMeals(db: Firestore, transaction: Transaction, clientId: string, date?: string) {
  const scheduled_date = date ?? nepalCalendarDate(Date.now());
  const state = await readDailyMealState(db, transaction, clientId, scheduled_date);
  if (!state.daily || state.scheduledMeals.length === 0) {
    return { ...state.dates, plan: null };
  }
  const { carried } = state.revisedSchedules
    ? await mealStatusesAcrossVersions(db, transaction, clientId, state.daily, state.revisedSchedules) : { carried: {} };
  const replacements = await dailyReplacements(db, transaction, clientId, state.daily);
  return { ...state.dates, plan: state.daily.plan, statuses: state.statuses,
    ...(replacements.length ? { food_swaps: replacements } : {}),
    // Recorded today before the plan changed; these meals already count as tracked.
    ...(Object.keys(carried).length ? { carried_statuses: carried } : {}),
    ...(Object.keys(state.publicRecords).length ? { records: state.publicRecords } : {}),
    adherence: state.adherence };
}

function legacyMealAdherence(value: string | undefined): MealAdherenceStatus | null {
  if (value === "skipped") return "skipped";
  if (value === "followed" || value === "partly_followed" || value === "replaced") return value;
  if (value === "logged") return "followed";
  return null;
}

/**
 * Dietitian-facing daily meal adherence. Uses the same plan-for-date lookup
 * and adherence calculation as the client dashboard so historical versions
 * and pending/skipped distinctions stay consistent.
 */
export async function readClientMealAdherence(
  db: Firestore, transaction: Transaction, clientId: string, date: string | undefined,
): Promise<ClientMealAdherenceDay> {
  const scheduled_date = date ?? nepalCalendarDate(Date.now());
  const state = await readDailyMealState(db, transaction, clientId, scheduled_date);
  const daily = state.daily;
  const planSummary = daily ? {
    id: daily.plan.id,
    version: daily.plan.version,
    title: typeof daily.plan.title === "string" ? daily.plan.title : "",
    status: typeof daily.plan.status === "string" ? daily.plan.status : null,
  } : null;
  if (!daily || state.scheduledMeals.length === 0) {
    return { ...state.dates, plan: planSummary, adherence: state.adherence,
      meals: [], reported_meals: 0, pending_meals: 0 };
  }
  const meals: ClientMealAdherenceMeal[] = state.scheduledMeals.map(meal => {
    const record = state.publicRecords[meal.key];
    const history = state.histories[meal.key] ?? [];
    if (record) {
      return {
        key: meal.key,
        name: record.meal_name || meal.name,
        scheduled_time: meal.time,
        plan_id: record.plan_id,
        plan_version: record.plan_version,
        tracking_state: "logged",
        adherence_status: record.adherence_status,
        note: record.note,
        photo_url: null,
        logged_at: record.logged_at,
        updated_at: record.updated_at,
        history: history.map(entry => ({
          ...entry, previous_photo_url: null, updated_photo_url: null,
        })),
      };
    }
    const legacy = legacyMealAdherence(state.statuses[meal.key]);
    if (legacy) {
      return {
        key: meal.key,
        name: meal.name,
        scheduled_time: meal.time,
        plan_id: daily.plan.id,
        plan_version: daily.plan.version,
        tracking_state: "logged",
        adherence_status: legacy,
        note: null,
        photo_url: null,
        logged_at: null,
        updated_at: null,
        history: [],
      };
    }
    return {
      key: meal.key,
      name: meal.name,
      scheduled_time: meal.time,
      plan_id: daily.plan.id,
      plan_version: daily.plan.version,
      tracking_state: "pending",
      adherence_status: null,
      note: null,
      photo_url: null,
      logged_at: null,
      updated_at: null,
      history: [],
    };
  });
  return { ...state.dates, plan: planSummary, adherence: state.adherence,
    meals, reported_meals: state.adherence.reported_meals,
    pending_meals: state.adherence.pending_meals };
}

const allowedMealFields = ["scheduled_date", "plan_id", "plan_version", "meal_key", "status",
  "tracking_state", "adherence_status", "meal_name", "note", "photo_url", "local_date", "timezone", "edit"];

function readAdherenceStatus(value: unknown): MealAdherenceStatus {
  if (typeof value === "string" && (adherenceStatuses as readonly string[]).includes(value)) {
    return value as MealAdherenceStatus;
  }
  throw new AccountInputError("Invalid meal adherence status.");
}

function readMealName(value: unknown, mealKey: string): string {
  if (value === undefined) return mealKey;
  if (typeof value !== "string" || !value.trim() || value.trim().length > 120) {
    throw new AccountInputError("Invalid meal name.");
  }
  return value.trim();
}

function readOptionalNote(value: unknown): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw new AccountInputError("Invalid meal note.");
  const note = value.trim();
  if (!note) return undefined;
  if (note.length > maxMealNoteLength) throw new AccountInputError("Meal note is too long.");
  return note;
}

function readOptionalPhotoUrl(value: unknown): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw new AccountInputError("Invalid meal photo URL.");
  const url = value.trim();
  if (!url) return undefined;
  if (url.length > maxMealPhotoUrlLength) throw new AccountInputError("Meal photo URL is too long.");
  let parsed: URL;
  try { parsed = new URL(url); } catch { throw new AccountInputError("Invalid meal photo URL."); }
  if ((parsed.protocol !== "https:" && parsed.protocol !== "http:") || !parsed.hostname) {
    throw new AccountInputError("Invalid meal photo URL.");
  }
  return url;
}

export async function saveDailyMealStatus(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string = randomUUID()) {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
  if (Object.keys(input).some(key => !allowedMealFields.includes(key))) {
    throw new AccountInputError("Invalid meal status request.");
  }
  let adherence: MealAdherenceStatus;
  let legacyStatus: "logged" | "skipped";
  if (input.status !== undefined) {
    const status = input.status;
    if (status !== "logged" && status !== "skipped") {
      throw new AccountInputError("Invalid meal status request.");
    }
    const requested = input.adherence_status === undefined
      ? (status === "skipped" ? "skipped" : "followed")
      : readAdherenceStatus(input.adherence_status);
    if ((status === "skipped") !== (requested === "skipped")) {
      throw new AccountInputError("Invalid meal adherence status.");
    }
    adherence = requested;
    legacyStatus = status;
  } else {
    if (input.tracking_state !== "logged") {
      throw new AccountInputError("Invalid meal status request.");
    }
    adherence = readAdherenceStatus(input.adherence_status);
    legacyStatus = adherence === "skipped" ? "skipped" : "logged";
  }
  if (input.tracking_state !== undefined && input.tracking_state !== "logged") {
    throw new AccountInputError("Invalid meal tracking state.");
  }
  const identity = parseScheduledMealIdentity(input);
  const { scheduled_date, plan_id, plan_version, meal_key } = identity;
  if (input.local_date !== undefined && input.local_date !== scheduled_date) {
    throw new AccountInputError("Meal local date must match the scheduled date.");
  }
  if (input.timezone !== undefined && input.timezone !== nepalTimeZone) {
    throw new AccountInputError("Meal timezone must be Asia/Kathmandu.");
  }
  if (input.edit !== undefined && typeof input.edit !== "boolean") {
    throw new AccountInputError("Invalid meal edit request.");
  }
  const edit = input.edit === true;
  if (input.meal_name !== undefined) readMealName(input.meal_name, meal_key);
  const note = readOptionalNote(input.note);
  const photoUrl = readOptionalPhotoUrl(input.photo_url);
  const extended = input.tracking_state !== undefined || input.adherence_status !== undefined ||
    input.note !== undefined || input.photo_url !== undefined || input.meal_name !== undefined;
  return db.runTransaction(async transaction => {
    await assertCurrentMealClient(db, transaction, actor, clientId);
    const now = Date.now();
    const today = nepalCalendarDate(now);
    if (scheduled_date !== today) {
      throw new AccountInputError(scheduled_date < today
        ? "The edit window for this meal has closed. Meals can be edited only on the scheduled day in Nepal time."
        : "Meals can be recorded or edited only on the scheduled day in Nepal time.");
    }
    const schedules = await publishedMealSchedules(db, transaction, clientId);
    const schedule = schedules?.find(schedule => schedule.plan.id === plan_id &&
      schedule.plan.version === plan_version) ?? null;
    const { daily } = schedule ? dayInPlan(schedule, scheduled_date) : { daily: null };
    if (!daily || !matchesScheduledMeal(daily, identity)) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const scheduledMeal = dayMeals(daily).find(meal => meal.key === meal_key);
    if (!scheduledMeal) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const mealName = scheduledMeal.name;
    const { ref, saved, records } = await mealLogForDay(db, transaction, clientId, daily);
    const existing = saved[meal_key];
    const previous = storedMealRecord(records[meal_key]);
    const timestamp = new Date(now).toISOString();
    const legacyPrevious = legacyMealAdherence(existing);
    const prior: MealRecord | null = previous ?? (legacyPrevious ? {
      client_id: clientId, plan_id, plan_version, meal_id: meal_key, meal_name: mealName,
      tracking_state: "logged" as const, adherence_status: legacyPrevious,
      note: null, photo_url: null, local_date: scheduled_date, timezone: nepalTimeZone,
      logged_at: timestamp, updated_at: timestamp,
    } : null);
    if (edit && !prior) {
      throw new AccountInputError("No saved meal found for this edit request.");
    }
    const rawPrevious = records[meal_key];
    const previousHistory = rawPrevious && typeof rawPrevious === "object" &&
      !Array.isArray(rawPrevious) && Array.isArray((rawPrevious as Record<string, unknown>).history)
      ? ((rawPrevious as Record<string, unknown>).history as MealEditHistoryEntry[]).slice(-99)
      : [];
    if ((existing === "logged" || existing === "skipped") && !edit) {
      const stored = prior!;
      return { status: existing, already_recorded: true,
        ...(extended ? { tracking_state: "logged", adherence_status: stored.adherence_status,
          record: stored } : {}) };
    }
    const updatedPhotoUrl = photoUrl ?? prior?.photo_url ?? null;
    const historyEntry: MealEditHistoryEntry | null = edit && (existing !== undefined || prior)
      ? {
          previous_status: prior?.adherence_status ??
            (existing === "skipped" ? "skipped" : existing === "logged" ? "followed" : null),
          updated_status: adherence,
          previous_note: prior?.note ?? null,
          updated_note: note ?? null,
          previous_photo_url: prior?.photo_url ?? null,
          updated_photo_url: updatedPhotoUrl,
          edited_at: Timestamp.fromMillis(now),
        }
      : null;
    const history = historyEntry ? [...previousHistory, historyEntry] : previousHistory;
    const publicRecord: MealRecord = {
      client_id: clientId, plan_id, plan_version, meal_id: meal_key, meal_name: mealName,
      tracking_state: "logged", adherence_status: adherence,
      note: note ?? null,
      photo_url: updatedPhotoUrl,
      local_date: scheduled_date, timezone: nepalTimeZone,
      logged_at: prior?.logged_at ?? timestamp, updated_at: timestamp,
    };
    const record: WrittenMealRecord = {
      ...publicRecord,
      logged_at: prior
        ? Timestamp.fromMillis(Date.parse(prior.logged_at))
        : FieldValue.serverTimestamp(),
      updated_at: FieldValue.serverTimestamp(),
      ...(history.length ? { history } : {}),
    };
    // Streak and badges are saved with the meal itself, from the server's own records.
    const [engagement, meals, water, target] = await Promise.all([
      readEngagement(db, transaction, clientId, now),
      readMealTracking(db, transaction, clientId, today,
        { schedules: schedules!, saving: { plan_id, plan_version, meal_key, status: legacyStatus } }),
      readWaterDay(db, transaction, clientId, today), readWaterTarget(db, transaction, clientId, today),
    ]);
    saveEngagement(db, transaction, clientId, engagement.state, { meals, water_ml: water.total_ml, target },
      { now, actor, correlationId });
    transaction.set(ref, { client_id: clientId, scheduled_date, plan_id, plan_version,
      statuses: { ...saved, [meal_key]: legacyStatus },
      records: { ...records, [meal_key]: record },
      updated_at: FieldValue.serverTimestamp() });
    if (legacyStatus === "logged") advanceMealReminderRevision(db, transaction, clientId);
    return { status: legacyStatus, already_recorded: false,
      ...(extended ? { tracking_state: "logged", adherence_status: adherence, record: publicRecord } : {}) };
  });
}


/** History used by RBAC tests to verify edit-window and audit behavior without rules. */
export function readMealEditHistory(raw: unknown): MealEditHistoryEntry[] {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return [];
  const value = raw as Record<string, unknown>;
  if (!Array.isArray(value.history)) {
    return [];
  }
  return value.history as MealEditHistoryEntry[];
}
