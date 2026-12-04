import { DocumentSnapshot, Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, identifier } from "./account_service";
import { ClientIntakeError } from "./client_intake_service";

export const foodCatalog = "food_catalog";
type ConflictTags = { allergens: string[]; restrictions?: string[] };
export type PlanFood = { id: string; name: string; acknowledgement?: ConflictTags & { dietitian_id: string } };
type FoodAcknowledgement = ConflictTags & { reason: string };
const meatTags = ["contains-meat", "contains-fish"];
const dietRules = [
  { diet: "vegetarian", name: "Vegetarian", compatible: ["vegetarian", "vegan"], incompatible: meatTags },
  { diet: "vegan", name: "Vegan", compatible: ["vegan"],
    incompatible: [...meatTags, "contains-dairy", "contains-eggs", "contains-other-animal-products"] },
];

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
        Object.keys(entry).some(key => !["food_id", "allergens", "restrictions", "reason"].includes(key)) ||
        !tagList(entry.allergens) || (entry.restrictions !== undefined && !tagList(entry.restrictions)) ||
        (!entry.allergens.length && !entry.restrictions?.length) ||
        typeof entry.reason !== "string" || !entry.reason.trim() || entry.reason.trim().length > 500) {
      throw new AccountInputError("Enter a written reason of up to 500 characters to acknowledge each food warning.");
    }
    const id = identifier(entry.food_id);
    if (acknowledgements.has(id)) throw new AccountInputError("Acknowledge each food only once.");
    acknowledgements.set(id, { allergens: entry.allergens, restrictions: entry.restrictions, reason: entry.reason.trim() });
  }
  return acknowledgements;
}

export async function clientFoodRestrictions(db: Firestore, transaction: Transaction, clientId: string) {
  const intake = await transaction.get(db.doc(`client_intakes/${clientId}`));
  const owner = intake.get("client_id");
  const allergies = intakeTags(intake.get("allergies") ?? intake.get("food_allergies"));
  const reportedRestrictions = intakeTags(intake.get("restrictions.dietary_restrictions") ??
    intake.get("dietary_restrictions") ?? intake.get("restrictions"));
  if (!intake.exists || intake.get("status") === "draft" || (owner !== undefined && owner !== clientId) || !allergies || !reportedRestrictions) {
    throw new ClientIntakeError(400, "Food conflict check unavailable: the client needs submitted allergy and dietary restriction records.");
  }
  const restrictions = new Set([...reportedRestrictions].map(normalizeRestriction));
  const preferences = intakeTags(intake.get("responses.food_preferences") ?? intake.get("food_preferences"));
  for (const { diet } of dietRules) {
    if (preferences?.has(diet) || preferences?.has(`${diet} diet`)) restrictions.add(diet);
  }
  return { allergies, restrictions };
}

export function foodOption(doc: DocumentSnapshot, intake: Awaited<ReturnType<typeof clientFoodRestrictions>>) {
  const name = doc.get("name");
  const allergens = doc.get("allergens");
  const restrictions = doc.get("restriction_conflicts");
  const rawDietaryTags = doc.get("dietary_tags");
  if (typeof name !== "string" || !name.trim() || !tagList(allergens) || !tagList(restrictions) ||
      (rawDietaryTags !== undefined && !tagList(rawDietaryTags))) return null;
  const tags = new Set((rawDietaryTags ?? []).map((tag: string) => normalizeTag(tag).replace(/[ _]+/g, "-")));
  const matches = (labels: string[], reported: ReadonlySet<string>, normalize = normalizeTag) =>
    [...new Set(labels.map(label => label.trim()).filter(label => reported.has(normalize(label))))];
  const restrictionConflicts = new Set(matches(restrictions, intake.restrictions, normalizeRestriction));
  for (const rule of dietRules) {
    if (!intake.restrictions.has(rule.diet)) continue;
    const explicit = [...restrictionConflicts].filter(label => normalizeRestriction(label) === rule.diet);
    const conflictingTags = rule.incompatible.filter(tag => tags.has(tag));
    if (conflictingTags.length) {
      for (const label of explicit) restrictionConflicts.delete(label);
      restrictionConflicts.add(`${rule.name} (${conflictingTags.map(tag => tag.replaceAll("-", " ")).join(", ")})`);
    } else if (!explicit.length && !rule.compatible.some(tag => tags.has(tag))) {
      restrictionConflicts.add(`${rule.name} (compatibility not verified)`);
    }
  }
  return { id: doc.id, name: name.trim(), conflicts: matches(allergens, intake.allergies),
    restriction_conflicts: [...restrictionConflicts] };
}

export async function checkedPlanFoods(db: Firestore, transaction: Transaction, clientId: string,
  ids: string[], dietitianId: string, previous: PlanFood[], requested: ReadonlyMap<string, FoodAcknowledgement>) {
  if ([...requested.keys()].some(id => !ids.includes(id))) {
    throw new AccountInputError("Only selected foods can have warnings acknowledged.");
  }
  const acknowledged: { foodId: string; reason: string; includesRestriction: boolean }[] = [];
  if (ids.length === 0) return { foods: [], acknowledged };
  const [intake, foods] = await Promise.all([
    clientFoodRestrictions(db, transaction, clientId),
    transaction.getAll(...ids.map(id => db.collection(foodCatalog).doc(id))),
  ]);
  const issues: string[] = [];
  const checked: PlanFood[] = [];
  for (const doc of foods) {
    const priorFood = previous.find(entry => entry.id === doc.id);
    const food = foodOption(doc, intake);
    if (!food) {
      issues.push(`${priorFood?.name ?? doc.id} has no complete, verified food catalog record.`);
      continue;
    }
    const selected: PlanFood = { id: food.id, name: food.name };
    const allergens = food.conflicts;
    const restrictions = food.restriction_conflicts;
    if (!allergens.length && !restrictions.length) {
      checked.push(selected);
      continue;
    }
    const existing = priorFood?.acknowledgement;
    const supplied = requested.get(food.id);
    const accepted = supplied ?? (existing?.dietitian_id === dietitianId ? existing : undefined);
    if (!sameTags(allergens, accepted?.allergens) || !sameTags(restrictions, accepted?.restrictions)) {
      if (allergens.length) issues.push(`Allergy conflict detected: ${food.name} contains ${allergens.join(", ")}.`);
      if (restrictions.length) issues.push(`Dietary restriction conflict: ${food.name} conflicts with ${restrictions.join(", ")}.`);
      continue;
    }
    if (supplied) acknowledged.push({ foodId: food.id, reason: supplied.reason, includesRestriction: restrictions.length > 0 });
    checked.push({ ...selected, acknowledgement: { dietitian_id: dietitianId, allergens,
      ...(restrictions.length ? { restrictions } : {}) } });
  }
  if (issues.length) throw new AccountInputError(`${issues.join("\n")}\nEdit the draft to remove or replace unchecked foods, or acknowledge each conflict.`);
  return { foods: checked, acknowledged };
}

function tagList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every(tag => typeof tag === "string" && tag.trim());
}

function intakeTags(value: unknown) {
  const entries = typeof value === "string" ? [value] : value;
  if (!tagList(entries)) return null;
  return new Set(entries.flatMap(entry => entry.split(/[,;\n]/).map(normalizeTag)).filter(tag => tag && tag !== "none"));
}

function sameTags(current: string[], accepted: string[] = []) {
  return current.length === accepted.length && current.every(tag => accepted.includes(tag));
}

function normalizeTag(value: string) {
  return value.normalize("NFKC").trim().replace(/\s+/g, " ").toLowerCase();
}

function normalizeRestriction(value: string) {
  return normalizeTag(value).replace(/^(vegetarian|vegan) diet$/, "$1");
}
