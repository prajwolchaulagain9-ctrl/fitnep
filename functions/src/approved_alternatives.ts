import type { Firestore, Transaction } from "firebase-admin/firestore";
import { getCurrentAssignment } from "./account_service";
import { customFoodCollection } from "./custom_foods";
import { exchangeListCollection } from "./exchange_lists";
import { approvalScope, resolveFoodAlternativeApprovals } from "./food_alternative_approvals";
import { AlternativeRejection, alternativeSource, savedAlternativeFilter } from "./food_alternatives";
import { aliases, catalogueFoodById, isCatalogueFoodId, isCustomFoodId, planFoodDetails } from "./food_catalogue";
import type { FoodCatalogueEntry } from "./food_catalogue_seed";
import { caloriesPerUnit, matchServing } from "./food_swap_serving";

// Candidate membership alone grants nothing. Resolve the active assignment,
// audience and exclusions again in the transaction that commits the swap.
export async function approvedAlternatives(db: Firestore, tx: Transaction, client: string, source: string) {
  const assignment = await getCurrentAssignment(db, client, tx);
  if (!assignment || !isCatalogueFoodId(source)) return [];
  const owner = assignment.team.dietitianId;
  const [intake, pairs, lists] = await Promise.all([
    tx.get(db.doc("client_intakes/" + client)),
    tx.get(approvalScope(db, owner).records.where("original_food_id", "==", source)),
    tx.get(exchangeListCollection(db, owner).where("status", "==", "active").select("owner_id", "items")),
  ]);
  const screen = savedAlternativeFilter(client, intake.data());
  const ids = new Set<string>();
  for (const pair of pairs.docs) {
    const id = pair.get("alternative_food_id");
    if (pair.get("kind") === "food_approval" && pair.get("status") === "active" && isCatalogueFoodId(id)) ids.add(id);
  }
  for (const list of lists.docs) {
    const items = list.get("items");
    if (list.get("owner_id") !== owner || !Array.isArray(items) || !items.some(item => item?.food_id === source)) continue;
    for (const item of items) if (isCatalogueFoodId(item?.food_id)) ids.add(item.food_id);
  }
  ids.delete(source);
  const decisions = await resolveFoodAlternativeApprovals(db, tx, client, source, [...ids]);
  const custom = new Map<string, FoodCatalogueEntry>();
  const refs = [...ids].filter(id => isCustomFoodId(id) && decisions.get(id)?.approved)
    .map(id => customFoodCollection(db, owner).doc(id));
  if (refs.length) {
    for (const doc of await tx.getAll(...refs)) custom.set(doc.id, doc.data() as FoodCatalogueEntry);
  }
  const results = [];
  for (const [id, approval] of decisions) {
    if (!approval.approved) continue;
    const food = catalogueFoodById(id) ?? custom.get(id);
    if (!food) continue;
    const item = { food_id: id, amount: 1, ...planFoodDetails(food) };
    results.push({ assignment, approval, food, item, rejection: screen(food) });
  }
  return results;
}

export function alternativeScreeningMetadata(count: number, rejections: readonly AlternativeRejection[]):
  { restrictions_checked?: true; empty_reason?: AlternativeRejection } {
  if (count) return { restrictions_checked: true };
  if (!rejections.length) return {};
  return { empty_reason: rejections.includes("restriction-information-required")
    ? "restriction-information-required" : "restrictions-conflict" };
}

export async function discoverAlternatives(db: Firestore, tx: Transaction, client: string,
  name: string, portion: unknown, foodId: unknown) {
  const source = foodId === undefined ? alternativeSource(name)?.id : foodId;
  if (!isCatalogueFoodId(source)) return { group: "", foods: [] };
  const results = await approvedAlternatives(db, tx, client, source);
  const empty = { original_food_id: source, group: "Dietitian-approved alternatives", foods: [] };
  const assignment = results[0]?.assignment;
  if (!assignment) return empty;

  const planned = catalogueFoodById(source) ?? (isCustomFoodId(source)
    ? (await tx.get(customFoodCollection(db, assignment.team.dietitianId).doc(source))).data() as FoodCatalogueEntry
    : undefined);
  if (!planned) return empty;
  const quantity = typeof portion === "string"
    ? /^(-?(?:\d+(?:\.\d+)?|\.\d+))\s*(g|grams?|ml|pieces?|servings?)$/i.exec(portion.trim())
    : null;
  const unit = quantity?.[2]?.toLowerCase().replace(/^(grams?|g)$/, "g").replace(/s$/, "");
  const amount = quantity ? Number(quantity[1]) : undefined;
  if (amount !== undefined && (!Number.isFinite(amount) || amount <= 0 ||
      unit !== planned.standard_portion_unit || (unit === "g" && amount > 1000))) return empty;

  // Discovery's legacy payload represents whole grams. A scheduled swap can
  // use other units and always matches the published nutrition snapshot.
  const original = amount === undefined ? null : { food_id: source, amount, ...planFoodDetails(planned) };
  const rejections: AlternativeRejection[] = [];
  const foods = results.flatMap(({ food, item, rejection }) => {
    const rate = caloriesPerUnit(item);
    if (item.unit !== "g" || !Number.isFinite(rate) || rate <= 0) return [];
    const size = original ? matchServing(original, item, undefined, 0)?.replacement.amount
      : Math.round(food.standard_portion_size);
    if (size === undefined || size < 1 || size > 500) return [];
    if (rejection) {
      rejections.push(rejection);
      return [];
    }
    const { id, name, standard_portion_unit, standard_portion_size, calories_kcal, protein_g,
      carbohydrates_g, fat_g, allergen_tags, is_custom } = food;
    return [{ id, name, standard_portion_unit, standard_portion_size, calories_kcal, protein_g,
      carbohydrates_g, fat_g, allergen_tags, is_custom, aliases: aliases[id] ?? [], suggested_grams: size }];
  });
  return { ...empty, foods, ...alternativeScreeningMetadata(foods.length, rejections) };
}
