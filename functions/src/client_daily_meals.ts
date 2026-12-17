import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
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

export type ScheduledMealIdentity = {
  plan_id: string;
  plan_version: number;
  scheduled_date: string;
  meal_key: string;
};

const dayMillis = 86_400_000;
const legacyDayLimit = 15;
const nepalTimezone = "Asia/Kathmandu";
const maxMealNoteLength = 500;
const maxMealPhotoUrlLength = 2000;
const adherenceStatuses = ["followed", "partly_followed", "replaced", "skipped"] as const;
type MealAdherenceStatus = typeof adherenceStatuses[number];
type MealRecord = {
  client_id: string; plan_id: string; plan_version: number; meal_id: string;
  meal_name: string; tracking_state: "logged"; adherence_status: MealAdherenceStatus;
  note: string | null; photo_url: string | null; local_date: string; timezone: string;
  logged_at: string; updated_at: string;
};
type StoredMealRecord = Omit<MealRecord, "logged_at" | "updated_at"> & {
  logged_at: Timestamp | string; updated_at: Timestamp | string;
};
type WrittenMealRecord = Omit<MealRecord, "logged_at" | "updated_at"> & {
  logged_at: FieldValue | Timestamp; updated_at: FieldValue;
};
type DayMeal = { key: string; name: string; reminderId?: string };

const mealTypeNames: Record<string, string> = {
  early_morning: "Early Morning", breakfast: "Breakfast", lunch: "Lunch",
  snack: "Snack", dinner: "Dinner",
};
const slotMealNames: Record<string, string> = {
  breakfast: "Breakfast", lunch: "Lunch", dinner: "Dinner", snack: "Snack",
};

const nepalDate = (instant: number) =>
  new Date(instant + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);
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

function publishedSchedule(id: string, data: DocumentData, publicationAfter: number): DatedPlan | null {
  const plan = publicDietPlan(id, data, true, publicationAfter);
  if (plan?.status !== "published") return null;
  const savedAt = data.status === "published" ? data.created_at : data.published?.created_at;
  const start = storedTimeMillis(data.published_at ?? savedAt ?? data.created_at);
  return Number.isFinite(start) ? { plan, start } : null;
}

async function assignedMealPlan(db: Firestore, transaction: Transaction, clientId: string) {
  const { publicationAfter } = await readOnboardingRecords(db, clientId, transaction, true, false);
  if (publicationAfter === null) return null;
  const plans = await transaction.get(db.collection("diet_plans").where("client_id", "==", clientId));
  let latest: DatedPlan | null = null;
  for (const document of plans.docs) {
    const schedule = publishedSchedule(document.id, document.data(), publicationAfter);
    if (schedule && (!latest || schedule.start > latest.start)) latest = schedule;
  }
  return latest;
}

async function planForDate(db: Firestore, transaction: Transaction, clientId: string, scheduled_date: string) {
  const assigned = await assignedMealPlan(db, transaction, clientId);
  return assigned ? dayInPlan(assigned, scheduled_date) : { daily: null, plan_period: null };
}

function dayInPlan({ plan, start: publicationTime }: DatedPlan, scheduled_date: string) {
  const length = planLength(plan);
  if (!length) return { daily: null, plan_period: null };
  const start = nepalDate(publicationTime);
  const end = new Date(Date.parse(start) + (length - 1) * dayMillis).toISOString().slice(0, 10);
  const day = planDay(scheduled_date, start);
  const daily = day >= 1 && day <= length ? { plan, day, scheduled_date } : null;
  return { daily, plan_period: { start, end } };
}

export async function readMealReminderPlan(db: Firestore, transaction: Transaction, clientId: string) {
  const assigned = await assignedMealPlan(db, transaction, clientId);
  const today = nepalDate(Date.now());
  const empty = { scope: "plan", today, plan: null, plan_period: null };
  if (!assigned) return empty;
  const { daily, plan_period } = dayInPlan(assigned, today);
  if (!plan_period) return empty;
  const schedule = { scope: "plan", today, plan: assigned.plan, plan_period };
  if (!daily) return schedule;
  const { statuses } = await mealLogForDay(db, transaction, clientId, daily);
  return Object.keys(statuses).length ? { ...schedule, scheduled_date: today, statuses } : schedule;
}

function planLength(plan: VisiblePlan): number {
  if (Array.isArray(plan.days)) {
    return isCataloguePlanDays(plan.days) ? plan.days.length : Math.max(0, ...plan.days.map(day => day.day));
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
    });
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
      const reminder = meal.reminder_id;
      return {
        key: `meal-${index}`, name,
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
    if (slots.length) return slots.map(slot => ({ key: `slot-${slot}`, name: slotMealNames[slot] ?? slot }));
  }
  const legacyDays = day <= legacyDayLimit && Array.isArray(plan.meal_days)
    ? plan.meal_days as unknown[] : null;
  const legacyDay = legacyDays?.[day - 1] as Record<string, unknown> | undefined;
  const legacyMeals = legacyDay?.meals;
  if (!Array.isArray(legacyMeals)) return [];
  return legacyMeals.filter(meal => Array.isArray((meal as Record<string, unknown> | null)?.food_ids))
    .map((_meal, index) => ({ key: `meal-${index}`, name: `Meal ${index + 1}` }));
}

function mealKeys(daily: DailyPlan): string[] {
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
      typeof record.local_date !== "string" || typeof record.timezone !== "string" ||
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

function logRef(db: Firestore, clientId: string, plan: VisiblePlan, scheduledDate: string) {
  return db.doc(`client_meal_logs/${clientId}/days/${scheduledDate}/plans/${plan.id}:${plan.version}`);
}

async function mealLogForDay(db: Firestore, transaction: Transaction, clientId: string, daily: DailyPlan) {
  const { plan, scheduled_date } = daily;
  const ref = logRef(db, clientId, plan, scheduled_date);
  const document = await transaction.get(ref);
  const saved: Record<string, string> = document.get("statuses") ?? {};
  const rawRecords: unknown = document.get("records");
  const savedRecords: Record<string, unknown> = rawRecords && typeof rawRecords === "object" &&
    !Array.isArray(rawRecords) ? { ...(rawRecords as Record<string, unknown>) } : {};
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
    const original = days[planDay(scheduled_date, nepalDate(start)) - 1]?.meals ?? [];
    const previous = earlier[index]!.get("statuses");
    original.forEach((meal, position) => {
      const key = keys.get(meal.reminder_id ?? `meal-${position}`);
      const status = previous?.[`meal-${position}`];
      if (key && statuses[key] === undefined && (status === "logged" || status === "skipped")) statuses[key] = status;
    });
  });
  return { ref, saved, statuses, records: savedRecords };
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

export async function readDailyMeals(db: Firestore, transaction: Transaction, clientId: string, date?: string) {
  const now = Date.now();
  const today = nepalDate(now);
  const scheduled_date = date ?? today;
  const { daily, ...period } = await planForDate(db, transaction, clientId, scheduled_date);
  const dates = { scheduled_date, today, ...period, ...(daily ? { day: daily.day } : {}) };
  const scheduledMeals = daily ? dayMeals(daily) : [];
  if (!daily || scheduledMeals.length === 0) return { ...dates, plan: null };
  const { statuses, records } = await mealLogForDay(db, transaction, clientId, daily);
  const allowedKeys = new Set(scheduledMeals.map(meal => meal.key));
  const publicRecords: Record<string, MealRecord> = {};
  for (const [mealKey, raw] of Object.entries(records)) {
    const record = storedMealRecord(raw);
    if (record && allowedKeys.has(mealKey) && record.client_id === clientId &&
        record.plan_id === daily.plan.id && record.plan_version === daily.plan.version &&
        record.meal_id === mealKey && record.local_date === scheduled_date) {
      publicRecords[mealKey] = record;
    }
  }
  return { ...dates, plan: daily.plan, statuses,
    ...(Object.keys(publicRecords).length ? { records: publicRecords } : {}) };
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
  input: Record<string, unknown>) {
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
  if (input.timezone !== undefined && input.timezone !== nepalTimezone) {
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
  const now = Date.now();
  return db.runTransaction(async transaction => {
    await assertCurrentMealClient(db, transaction, actor, clientId);
    const { daily } = await planForDate(db, transaction, clientId, nepalDate(now));
    if (!daily || !matchesScheduledMeal(daily, identity)) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const scheduledMeal = dayMeals(daily).find(meal => meal.key === meal_key);
    if (!scheduledMeal) {
      throw new AccountInputError("Your meal schedule has changed. Refresh and try again.");
    }
    const mealName = scheduledMeal.name;
    const { ref, saved, statuses, records } = await mealLogForDay(db, transaction, clientId, daily);
    const existing = statuses[meal_key];
    const previous = storedMealRecord(records[meal_key]);
    const timestamp = new Date(now).toISOString();
    if ((existing === "logged" || existing === "skipped") && !edit) {
      const stored = previous ?? {
        client_id: clientId, plan_id, plan_version, meal_id: meal_key, meal_name: mealName,
        tracking_state: "logged" as const,
        adherence_status: (existing === "skipped" ? "skipped" : "followed") as MealAdherenceStatus,
        note: null, photo_url: null, local_date: scheduled_date, timezone: nepalTimezone,
        logged_at: timestamp, updated_at: timestamp,
      };
      return { status: existing, already_recorded: true,
        ...(extended ? { tracking_state: "logged", adherence_status: stored.adherence_status,
          record: stored } : {}) };
    }
    const publicRecord: MealRecord = {
      client_id: clientId, plan_id, plan_version, meal_id: meal_key, meal_name: mealName,
      tracking_state: "logged", adherence_status: adherence,
      note: note ?? null,
      photo_url: photoUrl ?? previous?.photo_url ?? null,
      local_date: scheduled_date, timezone: nepalTimezone,
      logged_at: previous?.logged_at ?? timestamp, updated_at: timestamp,
    };
    const record: WrittenMealRecord = {
      ...publicRecord,
      logged_at: previous
        ? Timestamp.fromMillis(Date.parse(previous.logged_at))
        : FieldValue.serverTimestamp(),
      updated_at: FieldValue.serverTimestamp(),
    };
    transaction.set(ref, { client_id: clientId, scheduled_date, plan_id, plan_version,
      statuses: { ...saved, [meal_key]: legacyStatus },
      records: { ...records, [meal_key]: record },
      updated_at: FieldValue.serverTimestamp() });
    if (legacyStatus === "logged") advanceMealReminderRevision(db, transaction, clientId);
    return { status: legacyStatus, already_recorded: false,
      ...(extended ? { tracking_state: "logged", adherence_status: adherence, record: publicRecord } : {}) };
  });
}
