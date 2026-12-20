import { AccountInputError } from "./account_service";
import { parsePlanFoodSelections, PlanFoodDetails, PlanFoodItem, PlanFoodSelection, planQuantityTextMaxLength,
  resolvePlanFoodItems } from "./food_catalogue";

// Day order is array order and meal sections are free text, so a plan can cover
// any number of days and any meal structure a dietitian uses.
export const planDaysLimits = {
  maxDays: 60,
  maxMealsPerDay: 20,
  maxItemsPerMeal: 50,
  mealTitleMaxLength: 60,
  mealNoteMaxLength: 200,
  preparationMaxLength: 200,
  manualNameMaxLength: 80,
  manualUnitMaxLength: 30,
  manualTagsMax: 12,
  manualTagMaxLength: 40,
  // Firestore documents are limited to 1 MiB. Leave room for the plan's other
  // fields and document overhead.
  maxContentBytes: 700_000,
} as const;

// A dietitian may type a food that is not in the catalogue. It is stored as a
// food in the meal (never as a note), with only the details the dietitian
// entered: FitNep never estimates its nutrition. Its identifier is chosen by
// the app and is unique within the meal list it came from.
export const manualFoodIdPattern = /^manual-[a-z0-9]{8,64}$/;
export const enteredNutrientLimits = {
  calories_kcal: 10_000, protein_g: 1_000, carbohydrates_g: 1_000, fat_g: 1_000,
} as const;
export type EnteredNutrition = Partial<Record<keyof typeof enteredNutrientLimits, number>>;
type Quantity = { amount: number; amount_text?: never } | { amount?: never; amount_text: string };
export type ManualFoodDetails = {
  name: string;
  unit: string;
  allergen_tags?: string[];
  entered_nutrition?: EnteredNutrition;
};
// Without a name, the selection keeps the details saved for the same food ID
// in this plan, so an editor that sends only IDs and amounts loses nothing.
export type ManualFoodSelection = { food_id: string; preparation?: string } & Quantity & Partial<ManualFoodDetails>;
export type ManualPlanFood = { food_id: string; source: "manual"; preparation?: string } & Quantity & ManualFoodDetails;
export type CataloguePlanFoodSelection = PlanFoodSelection & { preparation?: string };
export type CataloguePlanFood = PlanFoodItem & { preparation?: string };
export type PlanItemSelection = CataloguePlanFoodSelection | ManualFoodSelection;
export type PlanDayFood = CataloguePlanFood | ManualPlanFood;

export type PlanMealSelection = {
  title: string;
  reminder_id?: string;
  note?: string;
  time?: string;
  items: PlanItemSelection[];
};
export type PlanDaySelection = { meals: PlanMealSelection[] };
export type PlanMeal = Omit<PlanMealSelection, "items"> & { items: PlanDayFood[] };
export type PlanDay = { meals: PlanMeal[] };

export function isManualFoodId(id: unknown): boolean {
  return typeof id === "string" && id.startsWith("manual-");
}

export function isManualPlanFood(item: { food_id: string }): item is ManualPlanFood | ManualFoodSelection {
  return isManualFoodId(item.food_id);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function plainText(value: unknown, maxLength: number): string | undefined {
  if (typeof value !== "string") return undefined;
  const text = value.trim();
  return text.length > 0 && text.length <= maxLength && !/[\u0000-\u001f\u007f]/.test(text) ? text : undefined;
}

function parsePreparation(value: unknown, label: string): { preparation?: string } {
  if (value === undefined) return {};
  const text = plainText(value, planDaysLimits.preparationMaxLength);
  if (text === undefined) {
    throw new AccountInputError(`${label}: preparation must be up to ${planDaysLimits.preparationMaxLength} characters.`);
  }
  return { preparation: text };
}

function parseQuantity(item: Record<string, unknown>, label: string): Quantity {
  const { amount, amount_text: amountText } = item;
  if ((amount === undefined) === (amountText === undefined)) {
    throw new AccountInputError(`${label}: enter either an amount or a quantity description for each food.`);
  }
  if (amount !== undefined) {
    if (typeof amount !== "number" || !Number.isFinite(amount) || amount <= 0) {
      throw new AccountInputError(`${label}: enter a positive amount for each food.`);
    }
    return { amount };
  }
  const text = plainText(amountText, planQuantityTextMaxLength);
  if (text === undefined) {
    throw new AccountInputError(`${label}: enter a quantity description of up to ${planQuantityTextMaxLength} characters.`);
  }
  return { amount_text: text };
}

function parseManualFood(item: Record<string, unknown>, label: string): ManualFoodSelection {
  const allowed = ["food_id", "source", "name", "unit", "amount", "amount_text", "preparation",
    "allergen_tags", "entered_nutrition"];
  if (Object.keys(item).some(key => !allowed.includes(key))) {
    throw new AccountInputError(`${label}: a manually added food includes an unsupported field.`);
  }
  if (typeof item.food_id !== "string" || !manualFoodIdPattern.test(item.food_id)) {
    throw new AccountInputError(`${label}: a manually added food has an invalid identifier.`);
  }
  if (item.source !== undefined && item.source !== "manual") {
    throw new AccountInputError(`${label}: a manually added food has an invalid source.`);
  }
  const selection: ManualFoodSelection = { food_id: item.food_id, ...parseQuantity(item, label),
    ...parsePreparation(item.preparation, label) };
  const hasDetails = ["name", "unit", "allergen_tags", "entered_nutrition"].some(key => item[key] !== undefined);
  if (!hasDetails) return selection;
  const name = plainText(item.name, planDaysLimits.manualNameMaxLength);
  if (name === undefined) {
    throw new AccountInputError(`${label}: enter a food name of up to ${planDaysLimits.manualNameMaxLength} characters.`);
  }
  const unit = plainText(item.unit, planDaysLimits.manualUnitMaxLength);
  if (unit === undefined) {
    throw new AccountInputError(`${label}: enter a unit of up to ${planDaysLimits.manualUnitMaxLength} characters for ${name}.`);
  }
  return { ...selection, name, unit, ...parseManualTags(item.allergen_tags, label),
    ...parseEnteredNutrition(item.entered_nutrition, label) };
}

function parseManualTags(value: unknown, label: string): { allergen_tags?: string[] } {
  if (value === undefined) return {};
  if (!Array.isArray(value) || value.length > planDaysLimits.manualTagsMax) {
    throw new AccountInputError(`${label}: enter up to ${planDaysLimits.manualTagsMax} ingredient or allergen tags.`);
  }
  const tags: string[] = [];
  for (const entry of value) {
    const tag = plainText(entry, planDaysLimits.manualTagMaxLength);
    if (tag === undefined) {
      throw new AccountInputError(`${label}: each ingredient or allergen tag must be up to ${planDaysLimits.manualTagMaxLength} characters.`);
    }
    if (!tags.some(existing => existing.toLowerCase() === tag.toLowerCase())) tags.push(tag);
  }
  return tags.length ? { allergen_tags: tags } : {};
}

function parseEnteredNutrition(value: unknown, label: string): { entered_nutrition?: EnteredNutrition } {
  if (value === undefined) return {};
  const keys = Object.keys(enteredNutrientLimits) as (keyof typeof enteredNutrientLimits)[];
  if (!isRecord(value) || Object.keys(value).length === 0 ||
      Object.keys(value).some(key => !(keys as string[]).includes(key))) {
    throw new AccountInputError(`${label}: entered nutrition supports calories, protein, carbohydrates and fat only.`);
  }
  const nutrition: EnteredNutrition = {};
  for (const key of keys) {
    const amount = value[key];
    if (amount === undefined) continue;
    if (typeof amount !== "number" || !Number.isFinite(amount) || amount < 0 || amount > enteredNutrientLimits[key]) {
      throw new AccountInputError(`${label}: enter a nutrition value from 0 to ${enteredNutrientLimits[key]}.`);
    }
    nutrition[key] = amount;
  }
  return { entered_nutrition: nutrition };
}

function parseItem(item: unknown, label: string): PlanItemSelection {
  if (isRecord(item) && isManualFoodId(item.food_id)) return parseManualFood(item, label);
  if (!isRecord(item)) return parsePlanFoodSelections([item])[0]!;
  const { preparation, ...catalogue } = item;
  const [selection] = parsePlanFoodSelections([catalogue]);
  return { ...selection!, ...parsePreparation(preparation, label) };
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
  const items = rawItems === undefined ? [] : (rawItems as unknown[]).map(item => parseItem(item, label));
  if (items.some(item => "slot" in item && item.slot !== undefined)) {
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
  const catalogue = resolvePlanFoodItems(planDaySelections(days), customFoods, previous.filter(item =>
    !isManualFoodId(item.food_id)));
  const savedManual = new Map(previous.filter(item => isManualFoodId(item.food_id))
    .map(item => [item.food_id, item as unknown as ManualPlanFood]));
  let offset = 0;
  const resolved = days.map(day => ({
    meals: day.meals.map(meal => {
      const items = meal.items.map((item): PlanDayFood => {
        if (isManualPlanFood(item)) return resolveManualFood(item, savedManual.get(item.food_id));
        const food = catalogue[offset++]!;
        const { preparation } = item as CataloguePlanFoodSelection;
        return preparation === undefined ? food : { ...food, preparation };
      });
      return { ...meal, items };
    }),
  }));
  requireContentSize(resolved);
  return resolved;
}

function resolveManualFood(selection: ManualFoodSelection, saved: ManualPlanFood | undefined): ManualPlanFood {
  const { food_id, amount, amount_text, preparation } = selection;
  const quantity = (amount === undefined ? { amount_text } : { amount }) as Quantity;
  if (selection.name === undefined) {
    if (!saved) throw new AccountInputError("Enter the name and unit for each manually added food.");
    const { name, unit, allergen_tags, entered_nutrition } = saved;
    const kept = preparation ?? saved.preparation;
    return { food_id, source: "manual", name, unit, ...quantity, ...(kept === undefined ? {} : { preparation: kept }),
      ...(allergen_tags?.length ? { allergen_tags: [...allergen_tags] } : {}),
      ...(entered_nutrition === undefined ? {} : { entered_nutrition: { ...entered_nutrition } }) };
  }
  const { name, unit = "", allergen_tags, entered_nutrition } = selection;
  return { food_id, source: "manual", name, unit, ...quantity,
    ...(preparation === undefined ? {} : { preparation }),
    ...(allergen_tags?.length ? { allergen_tags } : {}),
    ...(entered_nutrition === undefined ? {} : { entered_nutrition }) };
}

export function planDayFoodItems(days: readonly PlanDay[]): PlanFoodItem[] {
  return days.flatMap(day => day.meals.flatMap(meal => meal.items as PlanFoodItem[]));
}

/** Catalogue and custom-food selections only: manual foods need no lookup. */
export function planDaySelections(days: readonly PlanDaySelection[]): PlanFoodSelection[] {
  return days.flatMap(day => day.meals.flatMap(meal => meal.items.filter(item => !isManualPlanFood(item))
    .map(item => {
      const { preparation: _preparation, ...selection } = item as CataloguePlanFoodSelection;
      return selection;
    })));
}
