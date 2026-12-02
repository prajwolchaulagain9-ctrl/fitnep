import { AccountInputError } from "./account_service";
import { foodCatalogueSeed } from "./food_catalogue_seed";

const aliases: Readonly<Record<string, readonly string[]>> = {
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

function normalizeName(value: string): string {
  return value.normalize("NFKC").toLowerCase()
    .replace(/[\u200C\u200D]/g, "")
    .replace(/[^\p{L}\p{M}\p{N}]+/gu, " ")
    .trim();
}

const catalogue = foodCatalogueSeed.map(food => {
  const names = [food.name, ...(aliases[food.id] ?? [])].map(normalizeName);
  return { food, names, words: names.flatMap(name => name.split(" ")) };
}).sort((a, b) => a.food.name.localeCompare(b.food.name, "en"));

const foodsById = new Map(foodCatalogueSeed.map(food => [food.id, food]));

export function resolvePlanFoodItems(input: unknown) {
  if (!Array.isArray(input)) throw new AccountInputError("Supply a list of food portions.");
  return input.map((item: unknown) => {
    if (!item || typeof item !== "object" || Array.isArray(item) || Object.keys(item).length !== 2) {
      throw new AccountInputError("Each food needs a catalogue ID and an amount.");
    }
    const { food_id, amount } = item as Record<string, unknown>;
    const food = typeof food_id === "string" ? foodsById.get(food_id) : undefined;
    if (!food) throw new AccountInputError("Choose a food from the catalogue.");
    if (typeof amount !== "number" || !Number.isFinite(amount) || amount <= 0) {
      throw new AccountInputError("Enter a positive amount for each food.");
    }
    return { food_id: food.id, name: food.name, amount, unit: food.standard_portion_unit };
  });
}

export function searchFoodCatalogue(query: Record<string, unknown>) {
  const { search } = query;
  if (Object.keys(query).some(key => key !== "search") ||
      (search !== undefined && (typeof search !== "string" || search.length > 120))) {
    throw new AccountInputError("Use a food name or alias of up to 120 characters.");
  }

  const searchText = typeof search === "string" ? search.trim() : "";
  if (!searchText) return catalogue.map(({ food }) => food);
  const name = normalizeName(searchText);
  if (!name) return [];

  const terms = name.split(" ");
  return catalogue.map(entry => ({ food: entry.food, rank: matchRank(entry, name, terms) }))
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
