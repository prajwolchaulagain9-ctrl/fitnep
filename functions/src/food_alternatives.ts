import type { ClientIntakeRecord } from "./client_intake_service";
import { dietPlanChecks } from "./diet_plan_conflicts";
import { aliases, normalizeFoodName, planFoodDietaryTag } from "./food_catalogue";
import { foodCatalogueSeed, FoodCatalogueEntry } from "./food_catalogue_seed";
import { foodsMatchingReportedAllergies } from "./plan_food_allergies";

// Separate dry weights from ready-to-eat portions. Mixed dishes with
// incomplete ingredient lists cannot be screened as alternatives.
const groups = {
  "Prepared grains": ["bhat-cooked", "dhindo-maize-cooked", "chiura-taichin", "brown-rice-long-grain-cooked",
    "quinoa-cooked", "pearl-barley-cooked", "bulgur-cooked", "whole-wheat-pasta-cooked", "oatmeal-cooked-water"],
  "Dry grains": ["chamal-milled-raw", "kodo-finger-millet", "amaranth-seed-dry", "bajra-dry",
    "foxtail-millet-dry", "proso-millet-dry", "uwa-white-dry", "oatmeal-dry"],
  "Flours": ["gahu-whole-flour", "phapar-flour", "maize-flour-yellow"],
  "Dry pulses": ["mas-dry-whole", "chana-dal-dry", "simi-fieldbean-dry", "mung-dal-dry",
    "gahat-dry", "lentils-dry", "rajma-dry", "bhatmas-black-dry"],
  "Prepared legumes": ["dal-cooked", "tofu-plain", "lentils-boiled", "chickpeas-boiled",
    "red-kidney-beans-boiled", "black-beans-boiled", "edamame-prepared", "green-peas-boiled", "split-peas-boiled"],
  "Dairy": ["dahi-plain", "dudh-cow", "paneer-plain", "milk-buffalo", "buttermilk",
    "greek-yogurt-plain-nonfat", "cottage-cheese-2-percent"],
  "Meat and seafood (weighed raw)": ["goat-lean-raw", "prawn-raw", "rohu-raw"],
  "Meat, fish and eggs": ["egg-hard-boiled",
    "chicken-breast-roasted", "turkey-breast-roasted", "atlantic-salmon-cooked",
    "light-tuna-canned-water", "rainbow-trout-cooked"],
  "Vegetables": ["koiralo-saag-raw", "pumpkin-leaves-raw", "sisnu-leaves-raw", "spinach-raw",
    "oyster-mushroom-raw", "tomato-red-raw", "carrot-raw", "broccoli-boiled", "cauliflower-boiled",
    "cabbage-raw", "green-beans-boiled", "pumpkin-boiled", "cucumber-raw-with-peel", "red-bell-pepper-raw",
    "zucchini-boiled-with-skin", "asparagus-boiled"],
  "Starchy vegetables": ["potato-boiled-peeled", "sweet-potato-boiled"],
  "Fruit": ["apple-raw", "banana-ripe", "guava-country-raw", "lychee-raw", "mango-ripe",
    "orange-raw", "papaya-ripe", "avocado-raw", "blueberries-raw", "strawberries-raw",
    "green-kiwi-raw", "pineapple-raw", "watermelon-raw", "pomegranate-raw"],
  "Nuts and seeds": ["peanuts-roasted", "walnut-kernels", "white-sesame-seeds",
    "pumpkin-seed-kernels", "almonds-plain", "cashews-raw", "pistachios-raw", "chia-seeds-dry",
    "flaxseeds", "sunflower-seeds-roasted-unsalted"],
};

const commonNames: Record<string, string> = {
  rice: "bhat-cooked", bhat: "bhat-cooked", dal: "dal-cooked", chicken: "chicken-breast-roasted",
  egg: "egg-hard-boiled", eggs: "egg-hard-boiled", milk: "dudh-cow", curd: "dahi-plain",
  oats: "oatmeal-dry", tofu: "tofu-plain", banana: "banana-ripe", apple: "apple-raw",
};

function names(food: FoodCatalogueEntry) {
  return [food.name, ...(aliases[food.id] ?? [])].map(normalizeFoodName);
}

// Only accept restrictions that can be screened from catalogue metadata.
// Nutrient limits and ambiguous prose need a dietitian's judgement.
const exclusions: Record<string, RegExp> = {
  gluten: /\b(wheat|barley|oatmeal|oats|bulgur)\b/,
  lactose: /\bmilk\b/,
  seafood: /\b(fish|prawn|rohu|salmon|trout|tuna)\b/,
  meat: /\b(chicken|turkey|goat|fish|prawn|rohu|salmon|trout|tuna)\b/,
  poultry: /\b(chicken|turkey)\b/,
  legumes: /\b(legumes|pulses|beans|peanuts|soy)\b/,
  beans: /\b(beans?|legumes|pulses|soy)\b/,
  peas: /\b(peas|chickpeas)\b/,
  rice: /\b(rice|chiura|bhat)\b/,
  wheat: /\b(wheat|bulgur)\b/,
  corn: /\bmaize\b/,
  nuts: /\b(nut|nuts|peanuts|walnut|almonds|cashews|pistachios)\b/,
  pulses: /\b(legumes|pulses|beans|peanuts|soy)\b/,
  dal: /\b(legumes|pulses)\b/,
  rajma: /\b(kidney|rajma)\b/,
  chana: /\b(chana|chickpea|chickpeas)\b/,
  maize: /\b(maize|corn)\b/,
  chilli: /\b(chilli|pepper)\b/,
  seeds: /\b(seeds?|flaxseeds|sunflower)\b/,
};

function ingredients(food: FoodCatalogueEntry) {
  return normalizeFoodName([food.id, ...names(food), ...food.allergen_tags].join(" "));
}

const knownTerms = new Set(foodCatalogueSeed.flatMap(food =>
  [...names(food), ...food.allergen_tags]));
const dietTerms = new Set(["vegetarian", "vegan", "non vegetarian", "nonvegetarian"]);
const ingredientTerms = new Set(["chicken", "turkey", "goat", "apple", "banana", "mango",
  "orange", "guava", "papaya", "tomato", "potato", "carrot", "mushroom", "spinach",
  "broccoli", "cauliflower", "cabbage", "pumpkin", "cucumber", "quinoa", "tofu", "oats",
  "paneer", "nuts", "peanuts", "lentils", "chickpeas", "almonds", "walnuts", "cashews",
  "dairy", "lactose", "tree nuts", "tree nut", "shellfish", "soya", "soybeans", "eggs",
  "peanut", "groundnuts", "whey", "casein", "seafood", "pork", "beef"]);

function restrictionTerms(intake: ClientIntakeRecord, preference: unknown) {
  const values = intake.sections.flatMap(section => section.fields.filter(field =>
    section.title === "Restrictions" || /^(dietary )?restrictions?$/i.test(field.label) ||
    (/^(food|dietary) preferences?$/i.test(field.label) && /vegetarian|vegan/i.test(field.value)))
    .map(field => field.value));
  if (typeof preference === "string") values.push(preference);
  return [...intake.allergies, ...values].flatMap(value => value.split(/[,;/\n]|\band\b/i))
    .map(normalizeFoodName)
    .map(term => term.replace(/^(no |avoid |allergic to |strict )/, "")
      .replace(/ (free|allergy|intolerant|intolerance|diet)$/, ""))
    .filter(term => term && !["none", "no restrictions", "no allergies", "nil", "restrictions", "allergies"].includes(term));
}

export function alternativeSource(name: string) {
  const key = normalizeFoodName(name);
  const matches = foodCatalogueSeed.filter(food => food.id === commonNames[key] || names(food).includes(key));
  return matches.length === 1 ? matches[0] : undefined;
}

export function alternativeFilter(intake: ClientIntakeRecord, preference: unknown) {
  const terms = restrictionTerms(intake, preference);
  if (terms.some(term => !knownTerms.has(term) && !dietTerms.has(term) &&
      !ingredientTerms.has(term) && !Object.hasOwn(exclusions, term))) return () => false;

  const check = dietPlanChecks(intake);
  return (food: FoodCatalogueEntry) => {
    const item = { food_id: food.id, name: food.name, unit: "g", amount: 100 };
    const diet = planFoodDietaryTag(item);
    if (diet && terms.includes("vegan")) return false;
    if ((diet === "non_vegetarian" || food.id === "egg-hard-boiled") && terms.includes("vegetarian")) return false;
    if (check({ name: food.name, portion: "100 g", dietary_tag: diet, allergen_tags: [...food.allergen_tags] }).size ||
        foodsMatchingReportedAllergies([item], terms).length) return false;
    const text = ingredients(food) + (groups["Prepared legumes"].includes(food.id) || groups["Dry pulses"].includes(food.id) ? " legumes" : "");
    if (food.id === "dal-cooked" && terms.some(term => !dietTerms.has(term))) return false;
    return !terms.some(term => exclusions[term]?.test(text) ||
      (" " + text + " ").includes(" " + term + " "));
  };
}

export function foodAlternatives(name: string, portion: unknown, intake?: ClientIntakeRecord, preference?: unknown) {
  const empty = { group: "", foods: [] };
  if (!intake) return empty;
  const planned = alternativeSource(name);
  const group = Object.entries(groups).find(([, ids]) => planned && ids.includes(planned.id));
  if (!planned || !group) return empty;
  const allowed = alternativeFilter(intake, preference);
  const grams = typeof portion === "string" ? Number(/^(\d+(?:\.\d+)?)\s*(?:g|grams?)$/i.exec(portion.trim())?.[1]) : NaN;
  const foods = foodCatalogueSeed.filter(food => {
    if (!group[1].includes(food.id) || food.id === planned.id) return false;
    return allowed(food);
  }).flatMap(food => {
    const size = grams > 0 && grams <= 1000
      ? Math.max(1, Math.round(grams * planned.calories_kcal / food.calories_kcal))
      : group[0] === "Nuts and seeds" ? 30 : 100;
    // Omit impractically large servings of less energy-dense foods.
    if (size > 500) return [];
    return [{ ...food, suggested_grams: size, aliases: aliases[food.id] ?? [] }];
  });
  return { group: group[0], foods };
}
