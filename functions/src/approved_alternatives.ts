import type { Firestore, Transaction } from "firebase-admin/firestore";
import { getCurrentAssignment } from "./account_service";
import { customFoodCollection } from "./custom_foods";
import { dietPlanChecks } from "./diet_plan_conflicts";
import { catalogueFoodConflicts } from "./diet_plan_workflow";
import { exchangeListCollection } from "./exchange_lists";
import { parseIntake } from "./firestore_client_intake_repository";
import { approvalScope, resolveFoodAlternativeApprovals } from "./food_alternative_approvals";
import { alternativeFilter, alternativeSource } from "./food_alternatives";
import { aliases, catalogueFoodById, isCatalogueFoodId, isCustomFoodId, planFoodDetails } from "./food_catalogue";
import type { FoodCatalogueEntry } from "./food_catalogue_seed";

// Candidate membership alone grants nothing. Resolve the active assignment,
// audience and exclusions again in the transaction that commits the swap.
export async function approvedAlternatives(db: Firestore, tx: Transaction, client: string, source: string) {
  const owner = (await getCurrentAssignment(db, client, tx))?.team.dietitianId;
  if (!owner || !isCatalogueFoodId(source)) return [];
  const [intake, pairs, lists] = await Promise.all([
    tx.get(db.doc("client_intakes/" + client)),
    tx.get(approvalScope(db, owner).records.where("original_food_id", "==", source)),
    tx.get(exchangeListCollection(db, owner).where("status", "==", "active").select("owner_id", "items")),
  ]);
  const raw = intake.data();
  if (!raw || raw.status === "draft") return [];
  const profile = parseIntake(client, raw);
  const allowed = alternativeFilter(profile, raw.answers?.dietary_preference);
  const checks = dietPlanChecks(profile);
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
    if (!food || !allowed(food)) continue;
    const item = { food_id: id, amount: 1, ...planFoodDetails(food) };
    if (catalogueFoodConflicts(item, checks, raw.allergies ?? raw.food_allergies).size) continue;
    results.push({ owner, approval, food, item });
  }
  return results;
}

export async function discoverAlternatives(db: Firestore, tx: Transaction, client: string,
  name: string, portion: unknown, foodId: unknown) {
  const source = foodId === undefined ? alternativeSource(name)?.id : foodId;
  if (!isCatalogueFoodId(source)) return { group: "", foods: [] };
  const options = await approvedAlternatives(db, tx, client, source);
  const planned = catalogueFoodById(source);
  const grams = typeof portion === "string" ? Number(/^(\d+(?:\.\d+)?)\s*(?:g|grams?)$/i.exec(portion.trim())?.[1]) : NaN;
  const foods = options.flatMap(({ food }) => {
    if (food.standard_portion_unit !== "g" || !(food.calories_kcal > 0)) return [];
    const size = planned && grams > 0 && grams <= 1000
      ? Math.round(grams * planned.calories_kcal / planned.standard_portion_size *
        food.standard_portion_size / food.calories_kcal) : Math.round(food.standard_portion_size);
    if (size < 1 || size > 500) return [];
    const { id, name, standard_portion_unit, standard_portion_size, calories_kcal, protein_g,
      carbohydrates_g, fat_g, allergen_tags, is_custom } = food;
    return [{ id, name, standard_portion_unit, standard_portion_size, calories_kcal, protein_g,
      carbohydrates_g, fat_g, allergen_tags, is_custom, aliases: aliases[id] ?? [], suggested_grams: size }];
  });
  return { original_food_id: source, group: "Dietitian-approved alternatives", foods };
}
