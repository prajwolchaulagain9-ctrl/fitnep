import { AccountInputError } from "./account_service";
import { isObject } from "./client_intake_answers";
import { FoodCatalogueEntry, foodCatalogueSeed } from "./food_catalogue_seed";

export const aliases: Readonly<Record<string, readonly string[]>> = {
  "bhat-cooked": ["bhaat", "cooked rice", "भात", "पकाएको भात"],
  "dal-cooked": ["daal", "cooked dal", "दाल", "पकाएको दाल"],
  "dhindo-maize-cooked": ["dhido", "dhedo", "ढिँडो", "ढिडो", "मकैको ढिँडो"],
  "chiura-taichin": ["chiwra", "chura", "beaten rice", "flattened rice", "चिउरा", "ताइचिन चिउरा"],
  "chamal-milled-raw": ["chaamal", "uncooked rice", "चामल"],
  "gahu-whole-flour": ["atta", "गहुँको पिठो", "गहुँको पीठो", "आटा"],
  "mas-dry-whole": ["maas", "urad", "मास", "उडद"],
  "dahi-plain": ["yogurt", "yoghurt", "दही", "दहि"],
  "dudh-cow": ["doodh", "cow milk", "दूध", "गाईको दूध"],
  "paneer-plain": ["panir", "पनीर", "पनिर"],
  "kodo-finger-millet": ["ragi", "कोदो", "रागी"],
  "phapar-flour": ["fapar", "फापर", "फापरको पिठो"],
  "amaranth-seed-dry": ["लट्टे"],
  "bajra-dry": ["बाजरा"],
  "foxtail-millet-dry": ["कागुनो"],
  "proso-millet-dry": ["चिनो"],
  "maize-flour-yellow": ["corn flour", "मकैको पिठो"],
  "uwa-white-dry": ["उवा"],
  "oatmeal-dry": ["ओट्स", "सुक्खा ओट्स"],
  "chana-dal-dry": ["चना दाल"],
  "simi-fieldbean-dry": ["simi beans", "सिमी"],
  "mung-dal-dry": ["moong", "mung beans", "मुग", "मूँग दाल"],
  "gahat-dry": ["गहत"],
  "lentils-dry": ["masur", "मसुरो", "मसुरोको दाल"],
  "rajma-dry": ["rajmah", "राजमा"],
  "bhatmas-black-dry": ["black soya beans", "कालो भटमास"],
  "tofu-plain": ["टोफु", "टोफू"],
  "koiralo-saag-raw": ["कोइरालो साग"],
  "pumpkin-leaves-raw": ["फर्सीको मुन्टा"],
  "sisnu-leaves-raw": ["sishnu", "सिस्नु"],
  "spinach-raw": ["पालुङ्गो", "पालुंगो", "पालक"],
  "akabare-chilli-fresh": ["akabare chili", "अकबरे खुर्सानी", "डल्ले खुर्सानी"],
  "oyster-mushroom-raw": ["कन्ये च्याउ"],
  "tomato-red-raw": ["golveda", "गोलभेडा", "गोलभेँडा"],
  "carrot-raw": ["गाजर"],
  "potato-boiled-peeled": ["alu", "boiled potato", "आलु", "उसिनेको आलु"],
  "sweet-potato-boiled": ["सखरखण्ड", "उसिनेको सखरखण्ड"],
  "apple-raw": ["syau", "स्याउ"],
  "banana-ripe": ["केरा"],
  "guava-country-raw": ["अम्बा"],
  "lychee-raw": ["litchi", "लिची"],
  "mango-ripe": ["आँप"],
  "orange-raw": ["सुन्तला"],
  "papaya-ripe": ["मेवा"],
  "peanuts-roasted": ["groundnut", "मुम्फली", "भुइँ बदाम"],
  "walnut-kernels": ["ओखर"],
  "mustard-seeds-dry": ["तोरी"],
  "white-sesame-seeds": ["सेतो तिल", "तिल"],
  "pumpkin-seed-kernels": ["फर्सीको बिउ"],
  "goat-lean-raw": ["खसीको मासु"],
  "prawn-raw": ["shrimp", "झिँगे माछा"],
  "rohu-raw": ["रहु माछा"],
  "milk-buffalo": ["भैँसीको दूध", "भैंसीको दूध"],
  "buttermilk": ["मोही"],
  "momo-chicken-cooked": ["chicken momo", "चिकेन मम", "चिकेन मोमो", "कुखुराको मम"],
  "momo-paneer-cooked": ["paneer momo", "पनीर मम", "पनीर मोमो"],
  "brown-rice-long-grain-cooked": ["brown rice", "ब्राउन राइस"],
  "quinoa-cooked": ["किनोआ", "क्विनोआ"],
  "pearl-barley-cooked": ["जौ", "पकाएको जौ"],
  "oatmeal-cooked-water": ["oat porridge", "ओट्स", "पकाएको ओट्स"],
  "lentils-boiled": ["cooked lentils", "उसिनेको मसुरो"],
  "chickpeas-boiled": ["garbanzo beans", "boiled chana", "चना", "उसिनेको चना"],
  "red-kidney-beans-boiled": ["boiled rajma", "उसिनेको राजमा"],
  "green-peas-boiled": ["हरियो केराउ", "उसिनेको केराउ"],
  "egg-hard-boiled": ["boiled egg", "अण्डा", "अन्डा", "उसिनेको अण्डा"],
  "chicken-breast-roasted": ["कुखुराको छातीको मासु"],
  "greek-yogurt-plain-nonfat": ["greek yogurt", "greek yoghurt", "ग्रीक दही"],
  "broccoli-boiled": ["ब्रोकाउली", "ब्रोकली"],
  "cauliflower-boiled": ["काउली"],
  "cabbage-raw": ["बन्दा", "बन्दाकोबी"],
  "pumpkin-boiled": ["फर्सी", "उसिनेको फर्सी"],
  "cucumber-raw-with-peel": ["काँक्रो", "काक्रो"],
  "red-bell-pepper-raw": ["red capsicum", "रातो भेडे खुर्सानी"],
  "avocado-raw": ["एभोकाडो", "एभोकाडो फल"],
  "green-kiwi-raw": ["kiwi", "किवी"],
  "pineapple-raw": ["भुइँकटहर"],
  "watermelon-raw": ["तरबुजा", "खर्बुजा"],
  "pomegranate-raw": ["अनार"],
  "almonds-plain": ["बदाम"],
  "cashews-raw": ["काजु"],
  "pistachios-raw": ["पिस्ता"],
  "chia-seeds-dry": ["चिया सिड्स"],
  "flaxseeds": ["linseed", "आलस"],
  "sunflower-seeds-roasted-unsalted": ["sunflower seeds", "सूर्यमुखीको बिउ"],
  "olive-oil": ["जैतुनको तेल", "जैतूनको तेल"],
};

export function normalizeFoodName(value: string): string {
  return value.normalize("NFKC").toLowerCase()
    .replace(/[\u200C\u200D]/g, "")
    .replace(/[^\p{L}\p{M}\p{N}]+/gu, " ")
    .trim();
}

function indexFood(food: FoodCatalogueEntry) {
  const names = [food.name, ...(aliases[food.id] ?? [])].map(normalizeFoodName);
  return { food, names, words: names.flatMap(name => name.split(" ")) };
}

const catalogue = foodCatalogueSeed.map(indexFood);

const foodsById = new Map(foodCatalogueSeed.map(food => [food.id, food]));

export function catalogueFoodById(id: string): FoodCatalogueEntry | undefined {
  return foodsById.get(id);
}

export function isCatalogueFoodId(value: unknown): value is string {
  return typeof value === "string" && /^[a-z0-9-]{1,120}$/.test(value);
}

export function isCustomFoodId(id: string): boolean {
  return /^custom-[a-f0-9]{64}$/.test(id);
}

const mealSlots = ["breakfast", "lunch", "dinner", "snack"] as const;
type PlanFoodSlot = { day: number; meal: (typeof mealSlots)[number] };
type PlanFoodQuantity =
  | { amount: number; amount_text?: never }
  | { amount?: never; amount_text: string };
type PlanFoodPortion = { food_id: string; slot?: PlanFoodSlot } & PlanFoodQuantity;
export type PlanFoodSelection = PlanFoodPortion & { refresh_nutrition?: true };
export type PlanFoodItem = PlanFoodPortion & {
  name: string;
  unit: string;
  allergen_tags?: readonly string[];
  acknowledgements?: readonly { conflict: string; reason: string }[];
  nutrition?: {
    standard_portion_size: number;
    calories_kcal: number | null;
    protein_g: number | null;
    carbohydrates_g: number | null;
    fat_g: number | null;
  };
};
export type PlanFoodDetails = Omit<PlanFoodItem, keyof PlanFoodSelection>;

export const planQuantityTextMaxLength = 40;

function isValidAmountText(value: string): boolean {
  const text = value.trim();
  return text.length > 0 && text.length <= planQuantityTextMaxLength &&
    !/[\u0000-\u001f\u007f]/.test(text);
}

export function parsePlanFoodSelections(input: unknown): PlanFoodSelection[] {
  if (!Array.isArray(input)) throw new AccountInputError("Supply a list of food portions.");
  return input.map((item: unknown) => {
    if (!isObject(item) || Object.keys(item).some(key => !["food_id", "amount", "amount_text", "slot", "refresh_nutrition"].includes(key))) {
      throw new AccountInputError("Each food needs a catalogue ID and an amount.");
    }
    const { food_id, amount, amount_text: amountText, slot, refresh_nutrition } = item;
    if (!isCatalogueFoodId(food_id)) {
      throw new AccountInputError("Choose a food from the catalogue.");
    }
    if ((amount === undefined) === (amountText === undefined)) {
      throw new AccountInputError("Enter either an amount or a quantity description for each food.");
    }
    if (refresh_nutrition !== undefined && refresh_nutrition !== true) {
      throw new AccountInputError("Choose whether to use updated nutrition for this food.");
    }
    let quantity: PlanFoodQuantity;
    if (amount !== undefined) {
      if (typeof amount !== "number" || !Number.isFinite(amount) || amount <= 0) {
        throw new AccountInputError("Enter a positive amount for each food.");
      }
      quantity = { amount };
    } else {
      if (typeof amountText !== "string" || !isValidAmountText(amountText)) {
        throw new AccountInputError("Enter a quantity description of up to 40 characters.");
      }
      quantity = { amount_text: amountText.trim() };
    }
    const selection: PlanFoodSelection = { food_id, ...quantity,
      ...(refresh_nutrition === true ? { refresh_nutrition } : {}) };
    if (slot === undefined) return selection;
    if (!isObject(slot) || Object.keys(slot).length !== 2 ||
        typeof slot.day !== "number" || !Number.isInteger(slot.day) || slot.day < 1 || slot.day > 15) {
      throw new AccountInputError("Choose a plan day from 1 to 15 and a meal.");
    }
    const meal = mealSlots.find(option => option === slot.meal);
    if (!meal) throw new AccountInputError("Choose a plan day from 1 to 15 and a meal.");
    return { ...selection, slot: { day: slot.day, meal } };
  });
}

export function planFoodDetails(food: FoodCatalogueEntry): PlanFoodDetails {
  const size = food.standard_portion_size;
  const nutrient = (value: unknown) => typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : null;
  return {
    name: food.name,
    unit: food.standard_portion_unit,
    ...(food.is_custom || food.allergen_tags?.length ? { allergen_tags: food.allergen_tags ?? [] } : {}),
    ...(Number.isFinite(size) && size > 0 ? { nutrition: {
      standard_portion_size: size,
      calories_kcal: nutrient(food.calories_kcal),
      protein_g: nutrient(food.protein_g),
      carbohydrates_g: nutrient(food.carbohydrates_g),
      fat_g: nutrient(food.fat_g),
    } } : {}),
  };
}

export function resolvePlanFoodItems(
  selections: readonly PlanFoodSelection[], customFoods: ReadonlyMap<string, PlanFoodDetails> = new Map(),
  previous: readonly PlanFoodItem[] = [],
): PlanFoodItem[] {
  const previousById = new Map(previous.map(food => [food.food_id, food]));
  const refreshIds = new Set(selections.filter(food => food.refresh_nutrition).map(food => food.food_id));
  return selections.map(({ food_id, amount, amount_text, slot }) => {
    const saved = previousById.get(food_id);
    const food = foodsById.get(food_id);
    const current = food ? planFoodDetails(food) : customFoods.get(food_id);
    const refresh = refreshIds.has(food_id);
    if (refresh && (!saved || completeNutrition(saved.nutrition) || !current ||
        current.unit !== saved.unit || !completeNutrition(current.nutrition))) {
      throw new AccountInputError("Reload the plan and choose a food with complete nutrition in the same unit.");
    }
    // Revised amounts retain a saved reference unless incomplete nutrition is explicitly replaced.
    const details = !refresh && saved && (saved.nutrition || current?.unit !== saved.unit) ? saved : current;
    if (!details) throw new AccountInputError("Choose a food from your catalogue.");
    const { name, unit, nutrition, allergen_tags } = details;
    const quantity: PlanFoodQuantity = amount === undefined ? { amount_text } : { amount };
    return { food_id, ...quantity, ...(slot === undefined ? {} : { slot }), name, unit,
      ...(nutrition === undefined ? {} : { nutrition }),
      ...(allergen_tags === undefined ? {} : { allergen_tags }) };
  });
}

function completeNutrition(nutrition: PlanFoodItem["nutrition"]): boolean {
  return nutrition != null && Number.isFinite(nutrition.standard_portion_size) &&
    nutrition.standard_portion_size > 0 &&
    [nutrition.calories_kcal, nutrition.protein_g, nutrition.carbohydrates_g, nutrition.fat_g]
      .every(value => typeof value === "number" && Number.isFinite(value) && value >= 0);
}

export function planFoodAllergenTags(item: PlanFoodItem): readonly string[] {
  return foodsById.get(item.food_id)?.allergen_tags ?? item.allergen_tags ?? [];
}

const meatFoodWords = new Set([
  "meat", "poultry", "fish", "shellfish", "seafood", "crustacean",
  "chicken", "beef", "pork", "lamb", "mutton", "goat", "gelatin",
  "prawn", "prawns", "shrimp", "salmon", "tuna", "trout", "rohu", "rahu",
  "turkey", "masu", "machha", "khasi", "kukhura", "sukuti", "crab", "lobster",
  "sausage", "ham", "bacon", "keema", "duck",
]);
const animalProductWords = new Set([
  "milk", "egg", "eggs", "honey", "cheese", "yogurt", "yoghurt", "butter",
  "whey", "curd", "dahi", "paneer", "ghee", "cream", "casein", "dudh", "mohi",
]);

function foodNameWords(...values: string[]): Set<string> {
  return new Set(values.flatMap(value => normalizeFoodName(value).split(" ")).filter(Boolean));
}

/**
 * Catalogue entries carry allergen tags but not dietary tags. Infer whether a
 * food is meat-based or otherwise non-vegan so vegetarian and vegan client
 * restrictions are enforced for every plan layout.
 */
export function planFoodDietaryTag(item: PlanFoodItem): "vegetarian" | "non_vegetarian" | undefined {
  const seed = foodsById.get(item.food_id);
  const tags = planFoodAllergenTags(item);
  const words = foodNameWords(seed?.name ?? "", item.name, item.food_id);
  const tagWords = foodNameWords(...tags);
  const has = (terms: ReadonlySet<string>) => [...words, ...tagWords].some(word => terms.has(word));
  if (has(meatFoodWords)) return "non_vegetarian";
  if (has(animalProductWords)) return "vegetarian";
  return undefined;
}

export function searchFoodCatalogue(query: Record<string, unknown>, customFoods: readonly FoodCatalogueEntry[] = []) {
  const { search } = query;
  if (Object.keys(query).some(key => key !== "search") ||
      (search !== undefined && (typeof search !== "string" || search.length > 120))) {
    throw new AccountInputError("Use a food name or alias of up to 120 characters.");
  }

  const entries = [...catalogue, ...customFoods.map(indexFood)]
    .sort((a, b) => a.food.name.localeCompare(b.food.name, "en"));
  const searchText = typeof search === "string" ? search.trim() : "";
  if (!searchText) return entries.map(({ food }) => food);
  const name = normalizeFoodName(searchText);
  if (!name) return [];

  const terms = name.split(" ");
  return entries.map(entry => ({ food: entry.food, rank: matchRank(entry, name, terms) }))
    .filter(({ rank }) => Number.isFinite(rank))
    .sort((a, b) => a.rank - b.rank)
    .map(({ food }) => food);
}

function matchRank(entry: typeof catalogue[number], name: string, terms: string[]): number {
  if (entry.names.includes(name)) return 0;
  if (entry.names.some(alias => alias.startsWith(name))) return 1;
  if (terms.every(term => entry.words.some(word => word.startsWith(term)))) return 2;
  return Infinity;
}
