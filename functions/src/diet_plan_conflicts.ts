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
  ["milk", "dairy", "cow milk", "cow s milk"],
  ["soy", "soya", "soybean"],
  ["tree nut"],
  ["shellfish", "crustacean"],
];
const nonVegetarian = new Set(["meat", "poultry", "fish", "shellfish", "seafood",
  "chicken", "beef", "pork", "lamb", "mutton", "goat", "gelatin"]);
const nonVegan = new Set(["milk", "egg", "honey", "cheese", "yogurt", "butter", "whey"]);
const normalize = (value: string) => value.toLowerCase().replace(/[^\p{L}\p{N}\p{M}]+/gu, " ").trim();
const singular = (tag: string) => tag.replace(/([^aeiou])ies$/, "$1y").replace(/([^s])s$/, "$1");
const variants = (tag: string) => {
  const base = singular(tag);
  const plural = /[^aeiou]y$/.test(base) ? base.slice(0, -1) + "ies" : base + "s";
  return [tag, base, plural];
};
const hasPhrase = (text: string, phrase: string) => (" " + text + " ").includes(" " + phrase + " ");

export function dietPlanChecks(intake?: ClientIntakeRecord) {
  const allergies = intake?.allergies.map(normalize) ?? [];
  const restrictions = intake?.sections.flatMap(section => section.fields
    .filter(field => ["restrictions", "dietary restrictions"].includes(field.label.toLowerCase()) ||
      (section.title.toLowerCase() === "restrictions" &&
        !["food preferences", "dietary preferences"].includes(field.label.toLowerCase())))
    .map(field => normalize(field.value).replace(/\b(?:not|non) (?:vegan|vegetarian)\b/g, ""))) ?? [];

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
      if (allergies.some(allergy => names.some(name => name && hasPhrase(allergy, name)))) {
        conflicts.set("allergy:" + key, "Allergy conflict: " + (aliases?.[0] ?? rawTag));
      }
      if (restrictions.some(restriction => names.some(name => name && (
        restriction === name || ["no " + name, "avoid " + name, name + " free"]
          .some(phrase => hasPhrase(restriction, phrase))
      )))) {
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
