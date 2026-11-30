import { DocumentSnapshot, Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, identifier } from "./account_service";
import { ClientIntakeError } from "./client_intake_service";

export const foodCatalog = "food_catalog";
type PlanFood = { id: string; name: string };

export function planFoodIds(value: unknown): string[] {
  if (!Array.isArray(value) || value.length > 50 || new Set(value).size !== value.length) {
    throw new AccountInputError("Choose up to 50 different foods from the catalog.");
  }
  return value.map(identifier);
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
  ids: string[]): Promise<PlanFood[]> {
  if (ids.length === 0) return [];
  const [allergies, foods] = await Promise.all([
    clientAllergies(db, transaction, clientId),
    transaction.getAll(...ids.map(id => db.collection(foodCatalog).doc(id))),
  ]);
  return foods.map(doc => {
    const food = foodOption(doc, allergies);
    if (!food) throw new AccountInputError("A selected food has no verified catalog record. Remove or replace it.");
    if (food.conflicts.length) {
      throw new AccountInputError(`Allergy conflict detected: ${food.name} contains ${food.conflicts.join(", ")}. Remove or replace it.`);
    }
    return { id: food.id, name: food.name };
  });
}

function normalizeAllergen(value: string) {
  return value.normalize("NFKC").trim().replace(/\s+/g, " ").toLowerCase();
}
