import { normalizeFoodName, PlanFoodItem, planFoodAllergenTags } from "./food_catalogue";

// Ingredient names from catalogue tags and common wording in intake answers.
// Parity requirement: the Flutter builder mirrors this table, `categories` and
// the matching below in lib/nutrition/models/day_plan_food_checks.dart, so its
// conflict IDs equal the server's. Change both together.
// https://www.fda.gov/food/buy-store-serve-safe-food/food-allergies-what-you-need-know
const names = [
  ["milk", "dairy", "whey", "casein", "dudh", "दूध", "dahi", "दही", "curd", "yogurt", "yoghurt"],
  ["egg", "eggs", "अण्डा", "अन्डा"],
  ["peanut", "peanuts", "groundnut", "groundnuts", "मुम्फली", "भुइँ बदाम"],
  ["tree nut", "tree nuts", "treenut", "treenuts"],
  ["nut", "nuts"],
  ["almond", "almonds", "almond milk", "बदाम"],
  ["walnut", "walnuts", "ओखर"],
  ["cashew", "cashews", "काजु"],
  ["pistachio", "pistachios", "पिस्ता"],
  ["fish", "माछा"],
  ["salmon"], ["tuna"], ["trout"], ["rohu", "rahu", "रहु", "रहु माछा", "rahu machha"],
  ["crustacean", "crustaceans", "shellfish"],
  ["prawn", "prawns", "shrimp", "झिँगे माछा"],
  ["wheat", "गहुँ"],
  ["barley", "जौ", "उवा"],
  ["soy", "soya", "soybean", "soybeans", "soy beans", "soya beans", "soy milk", "soya milk", "भटमास"],
  ["sesame", "तिल"], ["mustard", "तोरी"], ["buckwheat", "फापर"],
  ["oat", "oats", "oat milk", "ओट्स"], ["lentil", "lentils", "मसुरो"],
  ["chickpea", "chickpeas", "चना"], ["mung bean", "mung beans", "मुग"],
  ["kiwi", "kiwifruit", "किवी"],
];

const aliases = new Map(names.flatMap(([canonical, ...variants]) =>
  [canonical!, ...variants].map(name => [normalizeFoodName(name), canonical!] as const)));
const categories = new Map(Object.entries({
  almond: "tree nut", walnut: "tree nut", cashew: "tree nut", pistachio: "tree nut",
  salmon: "fish", tuna: "fish", trout: "fish", rohu: "fish", prawn: "crustacean",
}));
// Prefer a complete phrase over a shorter name inside it, such as भुइँ बदाम over बदाम.
const phrases = [...aliases.keys()].sort((a, b) => b.length - a.length).join("|");
const mentions = new RegExp(`(?<!\\S)(?:${phrases})(?!\\S)`, "gu");

export function reportedAllergenKey(value: string): string | undefined {
  return aliases.get(normalizeFoodName(value));
}

export function foodsMatchingReportedAllergies(foods: readonly PlanFoodItem[], reported: unknown): string[] {
  const answers = (Array.isArray(reported) ? reported : [reported])
    .filter((answer): answer is string => typeof answer === "string")
    .map(normalizeFoodName).filter(Boolean).map(answer => ` ${answer} `);
  if (!answers.length) return [];

  const allergens = new Set(answers.flatMap(answer => [...answer.matchAll(mentions)].map(match => aliases.get(match[0])!)));
  const hasReportedNut = [...allergens].some(allergen => allergen === "peanut" ||
    allergen === "tree nut" || categories.get(allergen) === "tree nut");

  const matches = foods.filter(food => typedText(food).some(text => answers.some(answer => text.includes(answer))) ||
    allergyTerms(food).some(tag => {
      const normalized = normalizeFoodName(tag);
      if (!normalized) return false;
      const allergen = aliases.get(normalized);
      if (!allergen) return answers.some(answer => answer.includes(` ${normalized} `));
      const category = categories.get(allergen) ?? allergen;
      return allergens.has(allergen) || allergens.has(category) ||
        (allergens.has("nut") && (category === "tree nut" || allergen === "peanut")) ||
        (allergen === "nut" && hasReportedNut);
    }));
  return [...new Set(matches.map(food => food.name))];
}

/**
 * What a food is checked against: its allergen tags, plus any allergen named
 * in a manually typed food's name or in a preparation note ("cooked with
 * milk"). A catalogue food without a preparation note is checked exactly as
 * before: by its catalogue tags only.
 */
function allergyTerms(food: TypedFood): string[] {
  return [...planFoodAllergenTags(food), ...typedAllergenMentions(food)];
}

type TypedFood = PlanFoodItem & { source?: unknown; preparation?: unknown };

/**
 * Allergen names written in a manual food's name or a preparation note
 * ("cooked with milk"), as typed. Catalogue tags are not included.
 */
export function typedAllergenMentions(food: TypedFood): string[] {
  return typedText(food).flatMap(text => [...text.matchAll(mentions)].map(match => match[0].trim()));
}

/**
 * True when the typed text alone (a manual food's name or a preparation
 * note) matches a reported allergy, including a whole written answer such
 * as "mushroom" in "Mushroom soup".
 */
export function typedTextMatchesReportedAllergies(food: TypedFood, reported: unknown): boolean {
  if (!typedText(food).length) return false;
  return foodsMatchingReportedAllergies([{ ...food, food_id: "typed-text-check", allergen_tags: [] }], reported).length > 0;
}

/** Typed text, normalized and padded: a manual food's name and any preparation note. */
function typedText(food: TypedFood): string[] {
  return [
    ...(food.source === "manual" ? [food.name] : []),
    ...(typeof food.preparation === "string" ? [food.preparation] : []),
  ].map(text => ` ${normalizeFoodName(text)} `);
}
