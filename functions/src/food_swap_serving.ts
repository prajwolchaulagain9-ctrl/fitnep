import type { PlanFoodItem } from "./food_catalogue";

export function caloriesPerUnit(food: PlanFoodItem) {
  const n = food.nutrition;
  if (!n || typeof n.calories_kcal !== "number" || !Number.isFinite(n.calories_kcal) || n.calories_kcal <= 0 ||
      !Number.isFinite(n.standard_portion_size) || n.standard_portion_size <= 0) return NaN;
  return n.calories_kcal / n.standard_portion_size;
}

export function matchServing(original: PlanFoodItem, alternative: PlanFoodItem,
  tolerance = Number(process.env.FOOD_SWAP_TOLERANCE_PERCENT ?? 5), decimalPlaces = 2) {
  const portion = original.amount;
  if (portion === undefined || !Number.isFinite(portion) || portion <= 0) return null;
  const target = caloriesPerUnit(original) * portion;
  const rate = caloriesPerUnit(alternative);
  const precision = 10 ** decimalPlaces;
  const amount = Math.round(target / rate * precision) / precision;
  const calories = amount * rate;
  if (original.food_id === alternative.food_id || !Number.isFinite(target) || target <= 0 ||
      !Number.isFinite(calories) || amount <= 0 || !Number.isFinite(tolerance) || tolerance < 0 || tolerance > 100 ||
      Math.abs(calories - target) > target * tolerance / 100 + Number.EPSILON * target) return null;
  const { amount_text, slot, acknowledgements, ...food } = alternative;
  return { original: { ...original, kcal: target }, replacement: { ...food, amount, kcal: calories } };
}
