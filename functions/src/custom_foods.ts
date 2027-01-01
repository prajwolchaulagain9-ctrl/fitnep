import { createHash } from "node:crypto";
import { Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { isCustomFoodId, normalizeFoodName, planFoodDetails, PlanFoodDetails, PlanFoodItem,
  PlanFoodSelection } from "./food_catalogue";
import { FoodCatalogueEntry } from "./food_catalogue_seed";

export const customFoodCollection = (db: Firestore, uid: string) => db.collection(`users/${uid}/custom_foods`);

export async function createCustomFood(db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>) {
  const details = customFoodDetails(input);
  // Retrying an identical save returns the same food, scoped to its creator.
  const key = createHash("sha256").update(JSON.stringify([actor.uid, details])).digest("hex");
  const food: FoodCatalogueEntry = { id: `custom-${key}`, ...details, is_custom: true };
  await db.runTransaction(async transaction => {
    const account = accountFrom(actor.uid, (await transaction.get(db.doc(`users/${actor.uid}`))).data());
    if (actor.role !== "dietitian" || !accountMatchesActor(account, actor)) throw new PermissionDeniedError();
    transaction.set(customFoodCollection(db, actor.uid).doc(food.id), food);
  });
  return food;
}

export async function listCustomFoods(db: Firestore, uid: string): Promise<FoodCatalogueEntry[]> {
  return (await customFoodCollection(db, uid).get()).docs.map(doc => doc.data() as FoodCatalogueEntry);
}

export async function customFoodsForPlan(db: Firestore, transaction: Transaction, uid: string,
  selections: readonly PlanFoodSelection[], previous: readonly PlanFoodItem[],
  { activeOnly = false } = {},
): Promise<ReadonlyMap<string, PlanFoodDetails>> {
  const foods = new Map<string, PlanFoodDetails>();
  const saved = new Set(previous.filter(item => item.nutrition).map(item => item.food_id));
  const ids = [...new Set(selections
    .filter(item => isCustomFoodId(item.food_id) && (item.refresh_nutrition || !saved.has(item.food_id)))
    .map(item => item.food_id))];
  if (ids.length === 0) return foods;
  const refs = ids.map(id => customFoodCollection(db, uid).doc(id));
  for (const snapshot of await transaction.getAll(...refs)) {
    const food = snapshot.data() as FoodCatalogueEntry | undefined;
    const status = snapshot.get("status");
    if (!food || (activeOnly && status !== undefined && status !== "active")) continue;
    foods.set(snapshot.id, planFoodDetails(food));
  }
  return foods;
}

function customFoodDetails(input: Record<string, unknown>): Omit<FoodCatalogueEntry, "id" | "is_custom"> {
  const { name, standard_portion_size: portion, standard_portion_unit: unit, allergen_tags: tags } = input;
  const allowed = ["name", "standard_portion_size", "standard_portion_unit", "calories_kcal",
    "protein_g", "carbohydrates_g", "fat_g", "allergen_tags"];
  if (Object.keys(input).some(key => !allowed.includes(key))) throw new AccountInputError("Supply only food details.");
  if (typeof name !== "string" || name.trim().length > 120 || !normalizeFoodName(name)) {
    throw new AccountInputError("Enter a food name of up to 120 characters.");
  }
  if (typeof portion !== "number" || !Number.isFinite(portion) || portion <= 0 ||
      typeof unit !== "string" || !["g", "ml", "piece", "serving"].includes(unit)) {
    throw new AccountInputError("Enter a positive standard portion and choose a unit.");
  }
  if (!Array.isArray(tags) || tags.length > 30 ||
      tags.some(tag => typeof tag !== "string" || tag.length > 60 || !normalizeFoodName(tag))) {
    throw new AccountInputError("Enter up to 30 allergen tags of up to 60 characters each.");
  }
  function nutrient(key: string): number {
    const value = input[key];
    if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
      throw new AccountInputError("Enter calories, protein, carbs and fat for the standard portion.");
    }
    return value;
  }
  return { name: name.trim(), standard_portion_size: portion, standard_portion_unit: unit,
    calories_kcal: nutrient("calories_kcal"), protein_g: nutrient("protein_g"),
    carbohydrates_g: nutrient("carbohydrates_g"), fat_g: nutrient("fat_g"),
    allergen_tags: [...new Set((tags as string[]).map(normalizeFoodName)
      .filter(tag => !["none", "no known allergens", "n a"].includes(tag)))].sort() };
}
