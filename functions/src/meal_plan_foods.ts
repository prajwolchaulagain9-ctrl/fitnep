import { DocumentSnapshot, Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, identifier } from "./account_service";
import { ClientIntakeError } from "./client_intake_service";

export const foodCatalog = "food_catalog";
export type PlanFood = { id: string; name: string; acknowledgement?: { dietitian_id: string; allergens: string[] } };
type FoodAcknowledgement = { allergens: string[]; reason: string };

export function planFoodIds(value: unknown): string[] {
  if (!Array.isArray(value) || value.length > 50 || new Set(value).size !== value.length) {
    throw new AccountInputError("Choose up to 50 different foods from the catalog.");
  }
  return value.map(identifier);
}

export function planFoodAcknowledgements(value: unknown) {
  const acknowledgements = new Map<string, FoodAcknowledgement>();
  if (value === undefined) return acknowledgements;
  if (!Array.isArray(value) || value.length > 50) {
    throw new AccountInputError("Supply acknowledgements for up to 50 foods.");
  }
  for (const entry of value) {
    if (!entry || typeof entry !== "object" || Array.isArray(entry) ||
        Object.keys(entry).some(key => !["food_id", "allergens", "reason"].includes(key)) ||
        !Array.isArray(entry.allergens) || !entry.allergens.length ||
        !entry.allergens.every((tag: unknown) => typeof tag === "string" && tag.trim()) ||
        typeof entry.reason !== "string" || !entry.reason.trim() || entry.reason.trim().length > 500) {
      throw new AccountInputError("Enter a written reason of up to 500 characters to acknowledge each allergy warning.");
    }
    const id = identifier(entry.food_id);
    if (acknowledgements.has(id)) throw new AccountInputError("Acknowledge each food only once.");
    acknowledgements.set(id, { allergens: entry.allergens, reason: entry.reason.trim() });
  }
  return acknowledgements;
}

export async function clientAllergies(db: Firestore, transaction: Transaction, clientId: string) {
  const intake = await transaction.get(db.doc(`client_intakes/${clientId}`));
  const owner = intake.get("client_id");
  const raw = intake.get("allergies") ?? intake.get("food_allergies");
  const entries = typeof raw === "string" ? [raw] : raw;
  if (!intake.exists || intake.get("status") === "draft" || (owner !== undefined && owner !== clientId) ||
      !Array.isArray(entries) || !entries.every(entry => typeof entry === "string" && entry.trim())) {
    throw new ClientIntakeError(400, "Allergy check unavailable: the client needs a submitted food allergy record.");
  }
  return new Set(entries.flatMap((entry: string) => entry.split(/[,;\n]/).map(normalizeAllergen)).filter(Boolean));
}

export function foodOption(doc: DocumentSnapshot, allergies: ReadonlySet<string>) {
  const name = doc.get("name");
  const allergens = doc.get("allergens");
  if (typeof name !== "string" || !name.trim() || !Array.isArray(allergens) ||
      !allergens.every(tag => typeof tag === "string" && tag.trim())) return null;
  const conflicts = [...new Set((allergens as string[]).map(tag => tag.trim())
    .filter(tag => allergies.has(normalizeAllergen(tag))))];
  return { id: doc.id, name: name.trim(), conflicts };
}

export async function checkedPlanFoods(db: Firestore, transaction: Transaction, clientId: string,
  ids: string[], dietitianId: string, previous: PlanFood[], requested: ReadonlyMap<string, FoodAcknowledgement>) {
  if ([...requested.keys()].some(id => !ids.includes(id))) {
    throw new AccountInputError("Only selected foods can have allergy warnings acknowledged.");
  }
  const acknowledged: { foodId: string; reason: string }[] = [];
  if (ids.length === 0) return { foods: [], acknowledged };
  const [allergies, foods] = await Promise.all([
    clientAllergies(db, transaction, clientId),
    transaction.getAll(...ids.map(id => db.collection(foodCatalog).doc(id))),
  ]);
  const checked: PlanFood[] = foods.map(doc => {
    const food = foodOption(doc, allergies);
    if (!food) throw new AccountInputError("A selected food has no verified catalog record. Remove or replace it.");
    const selected = { id: food.id, name: food.name };
    if (!food.conflicts.length) return selected;
    const existing = previous.find(entry => entry.id === food.id)?.acknowledgement;
    const supplied = requested.get(food.id);
    const allergens = supplied?.allergens ?? (existing?.dietitian_id === dietitianId ? existing.allergens : []);
    if (allergens.length !== food.conflicts.length || !food.conflicts.every(tag => allergens.includes(tag))) {
      throw new AccountInputError(`Allergy conflict detected: ${food.name} contains ${food.conflicts.join(", ")}. Edit the draft to remove the food or acknowledge the warning.`);
    }
    if (supplied) acknowledged.push({ foodId: food.id, reason: supplied.reason });
    return { ...selected, acknowledgement: { dietitian_id: dietitianId, allergens: food.conflicts } };
  });
  return { foods: checked, acknowledged };
}

function normalizeAllergen(value: string) {
  return value.normalize("NFKC").trim().replace(/\s+/g, " ").toLowerCase();
}
