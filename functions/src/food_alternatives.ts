import type { ClientIntakeRecord } from "./client_intake_service";
import { isObject } from "./client_intake_answers";
import { intakeIsComplete } from "./client_intake_service";
import { dietPlanAllergenKey } from "./diet_plan_conflicts";
import { readableIntakeStatus } from "./firestore_client_intake_repository";
import { aliases, normalizeFoodName, planFoodDietaryTag } from "./food_catalogue";
import { foodCatalogueSeed, FoodCatalogueEntry } from "./food_catalogue_seed";
import { foodsMatchingReportedAllergies, reportedAllergenKey, typedAllergenMentions } from "./plan_food_allergies";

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
  gluten: /\b(wheat|barley|oatmeal|oats?|bulgur)\b/,
  seafood: /\b(fish|prawn|rohu|salmon|trout|tuna)\b/,
  meat: /\b(chicken|turkey|goat|fish|prawn|rohu|salmon|trout|tuna)\b/,
  poultry: /\b(chicken|turkey)\b/,
  legumes: /\b(legumes|pulses|beans|peanuts|soy)\b/,
  beans: /\b(beans?|legumes|pulses|soy)\b/,
  peas: /\bpeas?\b/,
  rice: /\b(rice|chiura|bhat)\b/,
  corn: /\bmaize\b/,
  nuts: /\b(nut|nuts|peanuts|walnut|almonds|cashews|pistachios)\b/,
  pulses: /\b(legumes|pulses|beans|peanuts|soy)\b/,
  dal: /\b(legumes|pulses)\b/,
  rajma: /\b(kidney|rajma)\b/,
  chana: /\b(chana|chickpea|chickpeas)\b/,
  maize: /\b(maize|corn)\b/,
  chilli: /\b(chilli|khursani)\b/,
  seeds: /\b(seeds?|flaxseeds|sunflower)\b/,
};

const knownTerms = new Set(foodCatalogueSeed.flatMap(food =>
  [...names(food), ...food.allergen_tags]));
// These catalogue aliases name a specific allergen ingredient. Aliases for
// dishes such as momos stay food-specific even when the dish carries that tag.
const catalogueAllergenAliases = new Map(Object.entries({
  "dudh-cow": "milk", "milk-buffalo": "milk", "dahi-plain": "milk",
  "gahu-whole-flour": "wheat", "phapar-flour": "buckwheat",
  "uwa-white-dry": "barley", "pearl-barley-cooked": "barley",
  "oatmeal-dry": "oat", "oatmeal-cooked-water": "oat",
  "chana-dal-dry": "chickpea", "chickpeas-boiled": "chickpea", "mung-dal-dry": "mung bean",
  "lentils-dry": "lentil", "lentils-boiled": "lentil", "bhatmas-black-dry": "soy", "tofu-plain": "soy",
  "egg-hard-boiled": "egg", "white-sesame-seeds": "sesame",
}).flatMap(([id, key]) => (aliases[id] ?? []).map(alias => [normalizeFoodName(alias), key] as const)));

// A declared catalogue ingredient can identify an allergen. Mixed recipes and
// entries without allergen tags cannot establish what a custom food contains.
const broadAllergens = new Set(["tree nut", "fish", "crustacean"]);
const catalogueIngredientAllergens = new Map(foodCatalogueSeed.flatMap(food => {
  if (food.id.startsWith("momo-")) return [];
  const keys = food.allergen_tags.map(reportedAllergenKey).filter(key => key && !broadAllergens.has(key));
  if (keys.length !== 1) return [];
  const ingredientNames = [...names(food), normalizeFoodName(food.name.split(" (")[0]!),
    normalizeFoodName(food.id), ...Object.keys(commonNames).filter(name => commonNames[name] === food.id)];
  return ingredientNames.map(name => [name, keys[0]!] as const);
}));
const diets = new Set(["vegetarian", "vegan"]);
const nonRestrictivePreferences = new Set(["non vegetarian", "nonvegetarian"]);
const ingredientTerms = new Set(["chicken", "turkey", "goat", "apple", "banana", "mango",
  "orange", "guava", "papaya", "tomato", "potato", "carrot", "mushroom", "spinach",
  "broccoli", "cauliflower", "cabbage", "pumpkin", "cucumber", "quinoa", "tofu", "oats",
  "paneer", "nuts", "peanuts", "lentils", "chickpeas", "almonds", "walnuts", "cashews",
  "dairy", "lactose", "tree nuts", "tree nut", "shellfish", "soya", "soybeans", "eggs",
  "peanut", "groundnuts", "whey", "casein", "seafood", "pork", "beef"]);

export type AlternativeRejection = "restrictions-conflict" | "restriction-information-required";

const splitTerms = (value: string) => value.split(/[,;/\n]|\band\b/i).map(normalizeFoodName).filter(Boolean);
const noAllergies = new Set(["none", "nil", "no allergies", "no known allergies", "no food allergies"]);
const noRestrictions = new Set(["none", "nil", "no restrictions", "no dietary restrictions"]);
const informationRequired = "restriction-information-required";
const cannotScreen = (): typeof informationRequired => informationRequired;

function recordedTerms(value: unknown, emptyDeclarations: ReadonlySet<string>) {
  const entries = typeof value === "string" ? [value] : value;
  if (!Array.isArray(entries) || entries.some(entry => typeof entry !== "string" || !splitTerms(entry).length)) {
    return null;
  }
  return entries.flatMap(splitTerms).filter(term => !emptyDeclarations.has(term));
}

function preferenceDiet(term: string) {
  const diet = term.replace(/ diet$/, "");
  return diets.has(diet) ? [diet] : [];
}

function alternativeTerm(term: string) {
  return term.replace(/^(no |avoid |allergic to |strict )/, "")
    .replace(/ (free|allergy|intolerant|intolerance|diet)$/, "");
}

function allergenKey(term: string) {
  return reportedAllergenKey(term) ?? catalogueAllergenAliases.get(normalizeFoodName(term)) ??
    (dietPlanAllergenKey(term) === "milk" ? "milk" : undefined);
}

function knownTerm(term: string) {
  return knownTerms.has(term) || ingredientTerms.has(term) || !!allergenKey(term) ||
    Object.hasOwn(exclusions, term);
}

/** Only the current submitted intake can establish restrictions for a self-service swap. */
export function savedAlternativeFilter(clientId: string, intake: Record<string, unknown> | undefined) {
  if (!intake) return cannotScreen;
  // The plan workflow also recognizes undated clinical records created before
  // status was stored. They still need explicit allergy and restriction fields.
  const legacy = intake.status == null && intake.answers === undefined && intake.submitted_at == null;
  if (!intakeIsComplete(readableIntakeStatus(clientId, legacy ? { ...intake, status: "submitted" } : intake))) {
    return cannotScreen;
  }

  const saved = intake.restrictions;
  const fields = isObject(saved) ? saved : undefined;
  if (fields && Object.keys(fields).some(key =>
    !["dietary_restrictions", "restrictions", "food_preferences", "dietary_preferences"].includes(key))) {
    return cannotScreen;
  }
  let restrictions = intake.dietary_restrictions;
  if (fields) {
    if (Object.hasOwn(fields, "dietary_restrictions")) restrictions = fields.dietary_restrictions;
    else if (Object.hasOwn(fields, "restrictions")) restrictions = fields.restrictions;
  } else if (saved !== undefined) {
    restrictions = saved;
  }
  const allergies = intake.allergies === undefined ? intake.food_allergies : intake.allergies;
  const answers = intake.answers;
  if (answers !== undefined && !isObject(answers)) return cannotScreen;
  const preference = answers ? answers.dietary_preference : intake.dietary_preference;
  const responses = isObject(intake.responses) ? intake.responses : {};
  const preferences = [responses.food_preferences ?? intake.food_preferences, fields?.food_preferences,
    fields?.dietary_preferences, intake.dietary_preferences];
  return alternativeFilter(allergies, restrictions, preference, preferences);
}

export function alternativeSource(name: string) {
  const key = normalizeFoodName(name);
  const matches = foodCatalogueSeed.filter(food => food.id === commonNames[key] || names(food).includes(key));
  return matches.length === 1 ? matches[0] : undefined;
}

function alternativeFilter(rawAllergies: unknown, rawRestrictions: unknown,
  preference: unknown, preferences: readonly unknown[] = []): (food: FoodCatalogueEntry) => AlternativeRejection | undefined {
  const reportedAllergies = recordedTerms(rawAllergies, noAllergies);
  const reportedRestrictions = recordedTerms(rawRestrictions, noRestrictions);
  if (!reportedAllergies || !reportedRestrictions) return cannotScreen;

  const allergies = reportedAllergies.map(alternativeTerm);
  const restrictions = reportedRestrictions.map(alternativeTerm)
    .filter(term => !nonRestrictivePreferences.has(term));
  const selectedDiet = typeof preference === "string" ? normalizeFoodName(preference).replace(/ diet$/, "") : "";
  if ((preference !== undefined && !diets.has(selectedDiet) && !nonRestrictivePreferences.has(selectedDiet)) ||
      allergies.some(term => !knownTerm(term)) ||
      restrictions.some(term => !knownTerm(term) && !diets.has(term))) return cannotScreen;

  const dietTerms = new Set([
    ...restrictions.filter(term => diets.has(term)),
    ...preferenceDiet(selectedDiet),
    ...preferences.flatMap(value => (recordedTerms(value, noRestrictions) ?? []).flatMap(preferenceDiet)),
  ]);
  const avoid = [...new Set([...allergies, ...restrictions.filter(term => !diets.has(term))])];
  const allergenTerms: string[] = [];
  const foodTerms: string[] = [];
  for (const term of avoid) {
    const key = allergenKey(term);
    if (key) allergenTerms.push(key);
    else foodTerms.push(term);
  }

  return (food) => {
    if (!Array.isArray(food.allergen_tags) ||
        food.allergen_tags.some(tag => typeof tag !== "string" || !normalizeFoodName(tag))) return informationRequired;

    const declared = food.allergen_tags.map(normalizeFoodName);
    const tags = declared.map(tag => allergenKey(tag) ?? catalogueIngredientAllergens.get(tag) ?? tag);
    const item = { food_id: food.id, name: food.name, unit: food.standard_portion_unit,
      amount: 1, allergen_tags: tags };
    const diet = dietTerms.size ? planFoodDietaryTag(food.is_custom ? { ...item, name: "" } : item) : undefined;
    if ((diet && dietTerms.has("vegan")) ||
        (dietTerms.has("vegetarian") && (diet === "non_vegetarian" || tags.includes("egg"))) ||
        foodsMatchingReportedAllergies([item], allergenTerms).length) return "restrictions-conflict";

    const ingredients = [...declared, ...tags];
    if (!food.is_custom) ingredients.push(normalizeFoodName(food.id), ...names(food));
    if (groups["Prepared legumes"].includes(food.id) || groups["Dry pulses"].includes(food.id)) ingredients.push("legumes");
    if (foodTerms.some(term => ingredients.some(entry => (Object.hasOwn(exclusions, term) && exclusions[term]!.test(entry)) ||
        (` ${entry} `).includes(` ${term} `)))) return "restrictions-conflict";

    // These recipes and custom entries do not have full ingredient or diet metadata.
    // Custom allergen tags are a dietitian declaration, including an explicit empty list.
    if (food.is_custom && (avoid.length || dietTerms.size)) {
      const named = typedAllergenMentions({ ...item, source: "manual" });
      // A generic tag (e.g. tree nut) or an allergen in the name without a
      // matching tag leaves a specific allergy unresolved.
      if (dietTerms.size || foodTerms.length || tags.some(tag => !allergenKey(tag)) ||
          foodsMatchingReportedAllergies([{ ...item, allergen_tags: named }], allergenTerms).length ||
          foodsMatchingReportedAllergies(allergenTerms.map(term => ({ ...item, allergen_tags: [term] })), tags).length) {
        return informationRequired;
      }
    }
    if (((avoid.length || dietTerms.size) && (food.id === "dal-cooked" || food.id.startsWith("momo-"))) ||
        (foodTerms.includes("lactose") && tags.includes("milk"))) return informationRequired;
    return undefined;
  };
}

export function foodAlternatives(name: string, portion: unknown, intake?: ClientIntakeRecord, preference?: unknown) {
  const empty = { group: "", foods: [] };
  if (!intake) return empty;
  const planned = alternativeSource(name);
  const group = Object.entries(groups).find(([, ids]) => planned && ids.includes(planned.id));
  if (!planned || !group) return empty;
  const restrictions = intake.sections.flatMap(section => section.fields.filter(field =>
    section.title === "Restrictions" || /^(dietary )?restrictions?$/i.test(field.label)).map(field => field.value));
  const screen = alternativeFilter(intake.allergies, restrictions, preference);
  const grams = typeof portion === "string" ? Number(/^(\d+(?:\.\d+)?)\s*(?:g|grams?)$/i.exec(portion.trim())?.[1]) : NaN;
  const foods = foodCatalogueSeed.filter(food => {
    if (!group[1].includes(food.id) || food.id === planned.id) return false;
    return screen(food) === undefined;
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
