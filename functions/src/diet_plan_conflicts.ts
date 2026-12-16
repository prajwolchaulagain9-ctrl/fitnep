import { ClientIntakeRecord } from "./client_intake_service";

export const dietaryTags = ["vegan", "vegetarian", "non_vegetarian"] as const;
export type DietaryTag = (typeof dietaryTags)[number];

export interface PlanFood {
  name: string;
  portion: string;
  allergen_tags?: string[];
  dietary_tag?: DietaryTag;
  acknowledgements?: { conflict: string; reason: string }[];
}

// Flutter mirrors these rules for warnings while editing.
const allergenAliases = [
  ["peanut", "groundnut"],
  ["milk", "dairy", "cow milk", "cow s milk", "curd", "dahi", "yogurt", "yoghurt", "whey", "casein"],
  ["egg", "eggs"],
  ["soy", "soya", "soybean"],
  ["tree nut", "tree nuts", "almond", "walnut", "cashew", "pistachio"],
  ["shellfish", "crustacean", "prawn", "shrimp"],
  ["fish", "salmon", "tuna", "trout", "rohu", "rahu"],
  ["wheat", "gluten"],
];
const nonVegetarian = new Set(["meat", "poultry", "fish", "shellfish", "seafood",
  "chicken", "beef", "pork", "lamb", "mutton", "goat", "gelatin", "crustacean",
  "prawn", "prawns", "shrimp", "salmon", "tuna", "trout", "rohu", "rahu",
  "turkey", "masu", "machha", "khasi", "kukhura", "sukuti", "crab", "lobster",
  "sausage", "ham", "bacon", "keema", "duck"]);
const nonVegan = new Set(["milk", "egg", "eggs", "honey", "cheese", "yogurt", "yoghurt", "butter", "whey",
  "curd", "dahi", "paneer", "ghee", "cream", "casein", "dudh", "mohi"]);
const normalize = (value: string) => value.toLowerCase().replace(/[^\p{L}\p{N}\p{M}]+/gu, " ").trim();
const singular = (tag: string) => tag.replace(/([^aeiou])ies$/, "$1y").replace(/([^s])s$/, "$1");
const variants = (tag: string) => {
  const base = singular(tag);
  const plural = /[^aeiou]y$/.test(base) ? base.slice(0, -1) + "ies" : base + "s";
  return [tag, base, plural];
};
const hasPhrase = (text: string, phrase: string) => (" " + text + " ").includes(" " + phrase + " ");
const canonicalAllergen = (value: string) => {
  const tag = normalize(value);
  if (!tag) return "";
  const group = allergenAliases.find(group => group.some(alias =>
    variants(alias).includes(tag) || variants(alias).includes(singular(tag))));
  return group?.[0] ?? singular(tag);
};
const aliasGroup = (canonical: string) =>
  allergenAliases.find(group => group[0] === canonical) ?? [canonical];
const avoidPhrases = (name: string) => ["no " + name, "avoid " + name, name + " free", "low " + name];

/** Canonical allergen/ingredient key used in structured plan acknowledgements. */
export function dietPlanAllergenKey(tag: string): string {
  return canonicalAllergen(tag);
}

export function dietPlanChecks(intake?: ClientIntakeRecord) {
  const allergies = intake?.allergies.map(normalize) ?? [];
  const reportedRestrictions = intake?.sections.flatMap(section => section.fields
    .filter(field => ["restrictions", "dietary restrictions"].includes(field.label.toLowerCase()) ||
      (section.title.toLowerCase() === "restrictions" &&
        !["food preferences", "dietary preferences"].includes(field.label.toLowerCase())))
    .flatMap(field => field.value.split(/[,;\n]/))
    .map(value => normalize(value).replace(/\b(?:not|non) (?:vegan|vegetarian)\b/g, ""))) ?? [];
  // Standalone vegetarian/vegan labels in food preferences are dietary markers,
  // matching the catalogue conflict system.
  const preferenceDiets = intake?.sections.flatMap(section => section.fields
    .filter(field => ["food preferences", "most enjoyed foods"].includes(field.label.toLowerCase()))
    .flatMap(field => field.value.split(/[,;\n]/))
    .map(normalize)
    .filter(value => /^(?:vegetarian|vegan)(?: diet)?$/.test(value))
    .map(value => value.replace(/ diet$/, ""))) ?? [];
  const restrictions = [...reportedRestrictions, ...preferenceDiets];
  const genericNutAllergy = allergies.some(allergy =>
    (hasPhrase(allergy, "nut") || hasPhrase(allergy, "nuts")) &&
    !hasPhrase(allergy, "tree nut") && !hasPhrase(allergy, "tree nuts"));

  return (food: PlanFood) => {
    const conflicts = new Map<string, string>();
    const ingredients = new Set<string>();
    for (const rawTag of food.allergen_tags ?? []) {
      const tag = normalize(rawTag);
      if (!tag) continue;
      const aliases = allergenAliases.find(group => group.some(alias => variants(alias).includes(tag)));
      const key = aliases?.[0] ?? singular(tag);
      const names = (aliases ?? [tag]).flatMap(variants);
      ingredients.add(key);
      const allergyConflict = allergies.some(allergy => names.some(name => name && hasPhrase(allergy, name))) ||
        ((key === "peanut" || key === "tree nut") && genericNutAllergy);
      if (allergyConflict) {
        conflicts.set("allergy:" + key, "Allergy conflict: " + (aliases?.[0] ?? rawTag));
      }
      const restrictionNames = aliasGroup(key).flatMap(variants);
      const restrictionConflict = restrictions.some(restriction =>
        restrictionNames.some(name => name && (restriction === name ||
          avoidPhrases(name).some(phrase => hasPhrase(restriction, phrase)))) ||
        ((key === "peanut" || key === "tree nut") && restrictions.some(restriction =>
          ["no nuts", "avoid nuts", "nut free", "nuts free"]
            .some(phrase => hasPhrase(restriction, phrase)))));
      if (restrictionConflict) {
        conflicts.set("restriction:avoid:" + key, "Dietary restriction: " + (aliases?.[0] ?? rawTag));
      }
    }
    const containsMeat = food.dietary_tag === "non_vegetarian" ||
      [...ingredients].some(tag => nonVegetarian.has(tag));
    const containsAnimalProducts = containsMeat || food.dietary_tag === "vegetarian" ||
      [...ingredients].some(tag => nonVegan.has(tag));
    if (containsAnimalProducts && restrictions.some(value => hasPhrase(value, "vegan"))) {
      conflicts.set("restriction:vegan", "Conflicts with the client's vegan diet");
    } else if (containsMeat && restrictions.some(value => hasPhrase(value, "vegetarian"))) {
      conflicts.set("restriction:vegetarian", "Conflicts with the client's vegetarian diet");
    }
    return conflicts;
  };
}

/** Matches a catalogue-style written acknowledgement tag list to a conflict key. */
export function dietPlanConflictMatches(conflictKey: string, tags: readonly string[]): boolean {
  const normalizedTags = tags.map(normalize).filter(Boolean);
  if (!normalizedTags.length) return false;
  const normalizedKey = normalize(conflictKey);
  if (normalizedTags.some(tag => tag === normalizedKey)) return true;
  const allergyPrefix = "allergy:";
  const avoidPrefix = "restriction:avoid:";
  if (conflictKey.startsWith(allergyPrefix) || conflictKey.startsWith(avoidPrefix)) {
    const rawKey = conflictKey.slice(conflictKey.startsWith(allergyPrefix)
      ? allergyPrefix.length : avoidPrefix.length);
    const canonical = canonicalAllergen(rawKey);
    const names = [...new Set(aliasGroup(canonical).flatMap(variants))].filter(Boolean);
    const allergenTag = conflictKey.startsWith(allergyPrefix);
    const ingredientMatch = normalizedTags.some(tag => {
      if (allergenTag) {
        if (canonicalAllergen(tag) === canonical) return true;
        return (canonical === "peanut" || canonical === "tree nut") &&
          (hasPhrase(tag, "nut") || hasPhrase(tag, "nuts")) &&
          !hasPhrase(tag, "tree nut") && !hasPhrase(tag, "tree nuts");
      }
      return names.some(name => tag === name ||
        avoidPhrases(name).some(phrase => hasPhrase(tag, phrase))) ||
        ((canonical === "peanut" || canonical === "tree nut") &&
          ["no nuts", "avoid nuts", "nut free", "nuts free"]
            .some(phrase => hasPhrase(tag, phrase)));
    });
    if (ingredientMatch) return true;
    return canonical === "tree nut" &&
      normalizedTags.some(tag => hasPhrase(tag, "tree nut") || hasPhrase(tag, "tree nuts"));
  }
  if (conflictKey.startsWith("restriction:")) {
    const diet = normalize(conflictKey.slice("restriction:".length));
    return normalizedTags.some(tag => tag === diet || hasPhrase(tag, diet));
  }
  return normalizedTags.some(tag => tag.includes(normalizedKey) || normalizedKey.includes(tag));
}
