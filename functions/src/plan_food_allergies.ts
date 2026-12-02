import { normalizeFoodName, PlanFoodItem, planFoodAllergenTags } from "./food_catalogue";

// Ingredient names from catalogue tags and common wording in intake answers.
// https://www.fda.gov/food/buy-store-serve-safe-food/food-allergies-what-you-need-know
const names = [
  ["milk", "dairy", "whey", "casein", "dudh", "दूध"],
  ["egg", "eggs", "अण्डा", "अन्डा"],
  ["peanut", "peanuts", "groundnut", "groundnuts", "मुम्फली", "भुइँ बदाम"],
  ["tree nut", "tree nuts"],
  ["almond", "almonds", "बदाम"],
  ["walnut", "walnuts", "ओखर"],
  ["cashew", "cashews", "काजु"],
  ["pistachio", "pistachios", "पिस्ता"],
  ["fish", "माछा"],
  ["salmon"], ["tuna"], ["trout"], ["rohu", "rahu", "रहु"],
  ["crustacean", "crustaceans", "shellfish"],
  ["prawn", "prawns", "shrimp", "झिँगे माछा"],
  ["wheat", "गहुँ"],
  ["barley", "जौ", "उवा"],
  ["soy", "soya", "soybean", "soybeans", "soy beans", "soya beans", "भटमास"],
  ["sesame", "तिल"], ["mustard", "तोरी"], ["buckwheat", "फापर"],
  ["oat", "oats", "ओट्स"], ["lentil", "lentils", "मसुरो"],
  ["chickpea", "chickpeas", "चना"], ["mung bean", "mung beans", "मुग"],
  ["kiwi", "kiwifruit", "किवी"],
];

const aliases = new Map(names.flatMap(group => group.map(name => [normalizeFoodName(name), group] as const)));
const categories = new Map(Object.entries({
  almond: "tree nut", walnut: "tree nut", cashew: "tree nut", pistachio: "tree nut",
  salmon: "fish", tuna: "fish", trout: "fish", rohu: "fish", prawn: "crustacean",
}));

export function foodsMatchingReportedAllergies(foods: readonly PlanFoodItem[], reported: unknown): string[] {
  const answers = (Array.isArray(reported) ? reported : [reported])
    .filter((answer): answer is string => typeof answer === "string")
    .map(answer => ` ${normalizeFoodName(answer)} `);

  return [...new Set(foods.filter(food => planFoodAllergenTags(food).some(tag => {
    const normalized = normalizeFoodName(tag);
    if (!normalized) return false;
    const synonyms = aliases.get(normalized) ?? [normalized];
    const category = categories.get(synonyms[0]!);
    const phrases = category ? [...synonyms, ...aliases.get(category)!] : synonyms;
    return phrases.some(name => answers.some(answer => answer.includes(` ${normalizeFoodName(name)} `)));
  })).map(food => food.name))];
}
