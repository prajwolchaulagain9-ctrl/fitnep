import { normalizeFoodName, PlanFoodItem, planFoodAllergenTags } from "./food_catalogue";

// Ingredient names from catalogue tags and common wording in intake answers.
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

export function foodsMatchingReportedAllergies(foods: readonly PlanFoodItem[], reported: unknown): string[] {
  const answers = (Array.isArray(reported) ? reported : [reported])
    .filter((answer): answer is string => typeof answer === "string")
    .map(normalizeFoodName).filter(Boolean).map(answer => ` ${answer} `);
  if (!answers.length) return [];

  const allergens = new Set(answers.flatMap(answer => [...answer.matchAll(mentions)].map(match => aliases.get(match[0])!)));
  const hasReportedNut = [...allergens].some(allergen => allergen === "peanut" ||
    allergen === "tree nut" || categories.get(allergen) === "tree nut");

  const matches = foods.filter(food => planFoodAllergenTags(food).some(tag => {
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
