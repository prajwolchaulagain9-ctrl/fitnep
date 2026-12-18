import { AccountInputError } from "./account_service";
import { parsePlanFoodSelections, PlanFoodDetails, PlanFoodItem, PlanFoodSelection, resolvePlanFoodItems } from "./food_catalogue";

// Day order is array order and meal sections are free text, so a plan can cover
// any number of days and any meal structure a dietitian uses.
export const planDaysLimits = {
  maxDays: 60,
  maxMealsPerDay: 20,
  maxItemsPerMeal: 50,
  mealTitleMaxLength: 60,
  mealNoteMaxLength: 200,
  // Firestore documents are limited to 1 MiB. Leave room for the plan's other
  // fields and document overhead.
  maxContentBytes: 700_000,
} as const;

export type PlanMealSelection = {
  title: string;
  reminder_id?: string;
  note?: string;
  time?: string;
  items: PlanFoodSelection[];
};
export type PlanDaySelection = { meals: PlanMealSelection[] };
export type PlanMeal = Omit<PlanMealSelection, "items"> & { items: PlanFoodItem[] };
export type PlanDay = { meals: PlanMeal[] };

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function requireContentSize(value: unknown): void {
  if (Buffer.byteLength(JSON.stringify(value), "utf8") > planDaysLimits.maxContentBytes) {
    throw new AccountInputError("The plan content is too large. Split it into shorter plans.");
  }
}

function parseMeal(input: unknown, label: string): PlanMealSelection {
  const allowed = ["title", "reminder_id", "note", "time", "items"];
  if (!isRecord(input) || Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError(`${label} includes an unsupported field.`);
  }
  const rawTitle = input.title;
  const title = typeof rawTitle === "string" ? rawTitle.trim() : "";
  if (!title || title.length > planDaysLimits.mealTitleMaxLength) {
    throw new AccountInputError(`${label} needs a meal name of up to ${planDaysLimits.mealTitleMaxLength} characters.`);
  }
  const reminderId = input.reminder_id;
  if (reminderId !== undefined && (typeof reminderId !== "string" || !/^meal-[A-Za-z0-9_-]{1,64}$/.test(reminderId))) {
    throw new AccountInputError(`${label} has an invalid reminder identifier.`);
  }
  const rawNote = input.note;
  if (rawNote !== undefined && typeof rawNote !== "string") {
    throw new AccountInputError(`${label} has an invalid note.`);
  }
  const note = typeof rawNote === "string" ? rawNote.trim() : "";
  if (note.length > planDaysLimits.mealNoteMaxLength) {
    throw new AccountInputError(`${label} note must be up to ${planDaysLimits.mealNoteMaxLength} characters.`);
  }
  const time = input.time;
  if (time !== undefined && (typeof time !== "string" || time.length !== 5 || !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(time))) {
    throw new AccountInputError(`${label} needs a valid meal time (HH:mm).`);
  }
  const rawItems = input.items;
  if (rawItems !== undefined && (!Array.isArray(rawItems) || rawItems.length > planDaysLimits.maxItemsPerMeal)) {
    throw new AccountInputError(`${label} can have up to ${planDaysLimits.maxItemsPerMeal} foods.`);
  }
  const items = rawItems === undefined ? [] : parsePlanFoodSelections(rawItems);
  if (items.some(item => item.slot !== undefined)) {
    throw new AccountInputError(`${label} already determines the day and meal for its foods.`);
  }
  return { title, ...(reminderId === undefined ? {} : { reminder_id: reminderId }),
    ...(note ? { note } : {}), ...(time === undefined ? {} : { time }), items };
}

export type ParsePlanDaysOptions = {
  /** Drafts may leave days unfinished until the dietitian submits them. */
  allowEmptyDays?: boolean;
};

export function parsePlanDays(input: unknown, options: ParsePlanDaysOptions = {}): PlanDaySelection[] {
  const { allowEmptyDays = false } = options;
  if (!Array.isArray(input) || input.length === 0) {
    throw new AccountInputError("Add at least one day to the plan.");
  }
  if (input.length > planDaysLimits.maxDays) {
    throw new AccountInputError(`A plan can have up to ${planDaysLimits.maxDays} days.`);
  }
  requireContentSize(input);
  const days = input.map((day: unknown, dayIndex) => {
    const dayLabel = `Day ${dayIndex + 1}`;
    if (!isRecord(day) || Object.keys(day).length !== 1 || !Object.hasOwn(day, "meals")) {
      throw new AccountInputError(`${dayLabel} needs a list of meals.`);
    }
    const meals = day.meals;
    if (!Array.isArray(meals) || meals.length > planDaysLimits.maxMealsPerDay ||
        (!allowEmptyDays && meals.length === 0)) {
      throw new AccountInputError(`${dayLabel} needs between 1 and ${planDaysLimits.maxMealsPerDay} meals.`);
    }
    const parsed = meals.map((meal, mealIndex) => parseMeal(meal, `${dayLabel}, meal ${mealIndex + 1}`));
    if (new Set(parsed.map((meal, index) => meal.reminder_id ?? `meal-${index}`)).size !== parsed.length) {
      throw new AccountInputError(`${dayLabel} includes duplicate meal reminder identifiers.`);
    }
    return { meals: parsed };
  });
  if (days.every(day => day.meals.length === 0)) {
    throw new AccountInputError("Add at least one meal before saving.");
  }
  return days;
}

export function isCataloguePlanDays(input: unknown): input is PlanDay[] {
  return Array.isArray(input) && input.some(day => isRecord(day) && Array.isArray(day.meals) &&
    day.meals.some(meal => isRecord(meal) && (Object.hasOwn(meal, "title") || Object.hasOwn(meal, "items"))));
}

export function resolvePlanDays(
  days: readonly PlanDaySelection[],
  customFoods: ReadonlyMap<string, PlanFoodDetails> = new Map(),
  previous: readonly PlanFoodItem[] = [],
): PlanDay[] {
  const foods = resolvePlanFoodItems(planDaySelections(days), customFoods, previous);
  let offset = 0;
  const resolved = days.map(day => ({
    meals: day.meals.map(meal => {
      const items = foods.slice(offset, offset + meal.items.length);
      offset += meal.items.length;
      return { ...meal, items };
    }),
  }));
  requireContentSize(resolved);
  return resolved;
}

export function planDayFoodItems(days: readonly PlanDay[]): PlanFoodItem[] {
  return days.flatMap(day => day.meals.flatMap(meal => meal.items));
}

export function planDaySelections(days: readonly PlanDaySelection[]): PlanFoodSelection[] {
  return days.flatMap(day => day.meals.flatMap(meal => meal.items));
}
