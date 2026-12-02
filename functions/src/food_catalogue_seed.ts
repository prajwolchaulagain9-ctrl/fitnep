type NutritionPerPortion = Readonly<{
  calories_kcal: number;
  protein_g: number;
  carbohydrates_g: number;
  fat_g: number;
}>;

export type FoodCatalogueEntry = NutritionPerPortion & Readonly<{
  id: string;
  name: string;
  standard_portion_size: number;
  standard_portion_unit: string;
  allergen_tags: readonly string[];
  is_custom: boolean;
}>;

function foodPer100Grams(
  id: string,
  name: string,
  nutrition: NutritionPerPortion,
  allergenTags: readonly string[] = [],
): FoodCatalogueEntry {
  return {
    id,
    name,
    standard_portion_size: 100,
    standard_portion_unit: "g",
    ...nutrition,
    allergen_tags: allergenTags,
    is_custom: false,
  } as const;
}

// DFTQC, Food Composition Table for Nepal (2012), sections A, B, M and P.
// https://www.fao.org/fileadmin/templates/food_composition/documents/regional/Nepal_Food_Composition_table_2012.pdf
// Use the source's 100 g edible portion for each preparation. Tags describe
// ingredients in the listed food. An empty list makes no cross-contact claim.
export const foodCatalogueSeed = [
  foodPer100Grams("bhat-cooked", "Bhat (cooked rice)", {
    calories_kcal: 129, protein_g: 2.5, carbohydrates_g: 29.4, fat_g: 0.17,
  }),
  foodPer100Grams("dal-cooked", "Dal (cooked pulses)", {
    calories_kcal: 48.7, protein_g: 3.3, carbohydrates_g: 7.4, fat_g: 0.6,
  }),
  foodPer100Grams("dhindo-maize-cooked", "Dhindo (cooked maize)", {
    calories_kcal: 111, protein_g: 2.8, carbohydrates_g: 22.2, fat_g: 1.2,
  }),
  foodPer100Grams("chiura-taichin", "Chiura (Taichin beaten rice)", {
    calories_kcal: 360, protein_g: 7.68, carbohydrates_g: 77.9, fat_g: 1.94,
  }),
  foodPer100Grams("chamal-milled-raw", "Chamal (raw milled rice)", {
    calories_kcal: 345, protein_g: 6.8, carbohydrates_g: 78.2, fat_g: 0.5,
  }),
  foodPer100Grams("gahu-whole-flour", "Gahu (whole wheat flour)", {
    calories_kcal: 341, protein_g: 12.1, carbohydrates_g: 69.4, fat_g: 1.7,
  }, ["wheat"]),
  foodPer100Grams("mas-dry-whole", "Mas (dry whole black gram)", {
    calories_kcal: 344, protein_g: 21, carbohydrates_g: 58.8, fat_g: 1.6,
  }),
  foodPer100Grams("dahi-plain", "Dahi (plain curd)", {
    calories_kcal: 60, protein_g: 3.1, carbohydrates_g: 3, fat_g: 4,
  }, ["milk"]),
  foodPer100Grams("dudh-cow", "Dudh (cow's milk)", {
    calories_kcal: 67, protein_g: 3.2, carbohydrates_g: 4.4, fat_g: 4.1,
  }, ["milk"]),
  foodPer100Grams("paneer-plain", "Paneer", {
    calories_kcal: 331, protein_g: 23.7, carbohydrates_g: 0.6, fat_g: 26,
  }, ["milk"]),
  // Millets in Nepal (National Genebank, 2023), Table 1, citing DFTQC 2012.
  // https://giwmscdnone.gov.np/media/app/public/75/posts/1705905493_27.pdf#page=89
  foodPer100Grams("kodo-finger-millet", "Kodo (dry finger millet)", {
    calories_kcal: 322, protein_g: 7.7, carbohydrates_g: 70.1, fat_g: 1.2,
  }),
  foodPer100Grams("phapar-flour", "Phapar (buckwheat flour)", {
    calories_kcal: 313, protein_g: 6.1, carbohydrates_g: 69.2, fat_g: 1.3,
  }, ["buckwheat"]),

  // Additional foods from the DFTQC table above.
  // Cereals and cereal products, section A.
  foodPer100Grams("amaranth-seed-dry", "Latte (dry amaranth seed)", {
    calories_kcal: 375, protein_g: 9.4, carbohydrates_g: 68.1, fat_g: 7.17,
  }),
  foodPer100Grams("bajra-dry", "Bajra (dry pearl millet)", {
    calories_kcal: 361, protein_g: 11.6, carbohydrates_g: 67.5, fat_g: 5,
  }),
  foodPer100Grams("foxtail-millet-dry", "Kaguno (dry foxtail millet)", {
    calories_kcal: 331, protein_g: 12.3, carbohydrates_g: 60.9, fat_g: 4.3,
  }),
  foodPer100Grams("proso-millet-dry", "Chino (dry proso millet)", {
    calories_kcal: 378, protein_g: 11, carbohydrates_g: 72.9, fat_g: 4.22,
  }),
  foodPer100Grams("maize-flour-yellow", "Makai ko pitho (yellow maize flour)", {
    calories_kcal: 360, protein_g: 9.2, carbohydrates_g: 72.1, fat_g: 3.9,
  }),
  foodPer100Grams("uwa-white-dry", "Uwa (dry white naked barley)", {
    calories_kcal: 346, protein_g: 12.6, carbohydrates_g: 70.5, fat_g: 1.6,
  }, ["barley"]),
  foodPer100Grams("oatmeal-dry", "Oatmeal (dry oats)", {
    calories_kcal: 374, protein_g: 13.6, carbohydrates_g: 62.8, fat_g: 7.6,
  }, ["oats"]),

  // Pulses and legumes, section B.
  foodPer100Grams("chana-dal-dry", "Chana dal (dry split chickpeas)", {
    calories_kcal: 372, protein_g: 20.8, carbohydrates_g: 59.8, fat_g: 5.6,
  }, ["chickpea"]),
  foodPer100Grams("simi-fieldbean-dry", "Simi (dry field beans)", {
    calories_kcal: 347, protein_g: 24.9, carbohydrates_g: 60.1, fat_g: 1.3,
  }),
  foodPer100Grams("mung-dal-dry", "Mung dal (dry green gram)", {
    calories_kcal: 348, protein_g: 24.5, carbohydrates_g: 59.9, fat_g: 1.2,
  }, ["mung bean"]),
  foodPer100Grams("gahat-dry", "Gahat (dry black horse gram)", {
    calories_kcal: 321, protein_g: 22, carbohydrates_g: 57.2, fat_g: 0.5,
  }),
  foodPer100Grams("lentils-dry", "Masoor (dry lentils)", {
    calories_kcal: 343, protein_g: 25.1, carbohydrates_g: 59, fat_g: 0.7,
  }, ["lentil"]),
  foodPer100Grams("rajma-dry", "Rajma (dry kidney beans)", {
    calories_kcal: 346, protein_g: 22.9, carbohydrates_g: 60.6, fat_g: 1.3,
  }),
  foodPer100Grams("bhatmas-black-dry", "Bhatmas (dry black soybeans)", {
    calories_kcal: 393, protein_g: 33.3, carbohydrates_g: 31.3, fat_g: 15,
  }, ["soy"]),
  foodPer100Grams("tofu-plain", "Plain tofu", {
    calories_kcal: 75, protein_g: 16.5, carbohydrates_g: 1.6, fat_g: 0.3,
  }, ["soy"]),

  // Vegetables, roots and tubers, sections C, D and E.
  foodPer100Grams("koiralo-saag-raw", "Koiralo saag (raw greens)", {
    calories_kcal: 62, protein_g: 3.6, carbohydrates_g: 9.7, fat_g: 1,
  }),
  foodPer100Grams("pumpkin-leaves-raw", "Farsi ko munta (raw pumpkin leaves)", {
    calories_kcal: 53, protein_g: 4.6, carbohydrates_g: 6.9, fat_g: 0.8,
  }),
  foodPer100Grams("sisnu-leaves-raw", "Sisnu (raw stinging nettle leaves)", {
    calories_kcal: 53, protein_g: 6.9, carbohydrates_g: 5, fat_g: 0.2,
  }),
  foodPer100Grams("spinach-raw", "Palungo (raw spinach)", {
    calories_kcal: 26, protein_g: 2, carbohydrates_g: 2.9, fat_g: 0.7,
  }),
  foodPer100Grams("akabare-chilli-fresh", "Akabare khursani (fresh chilli)", {
    calories_kcal: 53.42, protein_g: 3.81, carbohydrates_g: 8.2, fat_g: 0.62,
  }),
  foodPer100Grams("oyster-mushroom-raw", "Kanne chyau (raw oyster mushroom)", {
    calories_kcal: 37, protein_g: 3, carbohydrates_g: 5.8, fat_g: 0.2,
  }),
  foodPer100Grams("tomato-red-raw", "Golbheda (raw red tomato)", {
    calories_kcal: 21, protein_g: 1.3, carbohydrates_g: 3.9, fat_g: 0.1,
  }),
  foodPer100Grams("carrot-raw", "Gajar (raw carrot)", {
    calories_kcal: 47.8, protein_g: 0.9, carbohydrates_g: 10.6, fat_g: 0.2,
  }),
  foodPer100Grams("potato-boiled-peeled", "Aalu (boiled potato, peeled)", {
    calories_kcal: 72, protein_g: 1.9, carbohydrates_g: 16.3, fat_g: 0.1,
  }),
  foodPer100Grams("sweet-potato-boiled", "Sakharkhanda (boiled sweet potato)", {
    calories_kcal: 114, protein_g: 1, carbohydrates_g: 27.4, fat_g: 0.1,
  }),

  // Fruits, section G.
  foodPer100Grams("apple-raw", "Syau (fresh apple)", {
    calories_kcal: 59, protein_g: 0.2, carbohydrates_g: 13.4, fat_g: 0.5,
  }),
  foodPer100Grams("banana-ripe", "Kera (ripe banana)", {
    calories_kcal: 116, protein_g: 1.2, carbohydrates_g: 27.2, fat_g: 0.3,
  }),
  foodPer100Grams("guava-country-raw", "Amba (fresh country guava)", {
    calories_kcal: 51, protein_g: 0.9, carbohydrates_g: 11.2, fat_g: 0.3,
  }),
  foodPer100Grams("lychee-raw", "Litchi (fresh lychee)", {
    calories_kcal: 61, protein_g: 1.1, carbohydrates_g: 13.6, fat_g: 0.2,
  }),
  foodPer100Grams("mango-ripe", "Aap (ripe mango)", {
    calories_kcal: 74, protein_g: 0.6, carbohydrates_g: 16.9, fat_g: 0.4,
  }),
  foodPer100Grams("orange-raw", "Suntala (fresh orange)", {
    calories_kcal: 48, protein_g: 0.7, carbohydrates_g: 10.9, fat_g: 0.2,
  }),
  foodPer100Grams("papaya-ripe", "Mewa (ripe papaya)", {
    calories_kcal: 32, protein_g: 0.6, carbohydrates_g: 7.2, fat_g: 0.1,
  }),

  // Nuts and seeds, sections I and O.
  foodPer100Grams("peanuts-roasted", "Bhuin badam (roasted peanuts)", {
    calories_kcal: 570, protein_g: 26.2, carbohydrates_g: 26.7, fat_g: 39.8,
  }, ["peanut"]),
  foodPer100Grams("walnut-kernels", "Okhar (walnut kernels)", {
    calories_kcal: 687, protein_g: 15.6, carbohydrates_g: 11, fat_g: 64.5,
  }, ["walnut", "tree nut"]),
  foodPer100Grams("mustard-seeds-dry", "Tori (dry mustard seeds)", {
    calories_kcal: 541, protein_g: 20, carbohydrates_g: 23.8, fat_g: 39.7,
  }, ["mustard"]),
  foodPer100Grams("white-sesame-seeds", "Seto til (white sesame seeds)", {
    calories_kcal: 599, protein_g: 25.9, carbohydrates_g: 12.4, fat_g: 49.57,
  }, ["sesame"]),
  foodPer100Grams("pumpkin-seed-kernels", "Farsi ko biu (pumpkin seed kernels)", {
    calories_kcal: 584, protein_g: 24.3, carbohydrates_g: 15.6, fat_g: 47.2,
  }),

  // Meat, seafood and dairy, sections J, L and M.
  foodPer100Grams("goat-lean-raw", "Khasi ko masu (raw lean goat)", {
    calories_kcal: 118, protein_g: 21.4, carbohydrates_g: 0, fat_g: 3.6,
  }),
  foodPer100Grams("prawn-raw", "Jhinge machha (raw prawn)", {
    calories_kcal: 89, protein_g: 19.1, carbohydrates_g: 0.8, fat_g: 1,
  }, ["prawn", "crustacean"]),
  foodPer100Grams("rohu-raw", "Rahu machha (raw rohu)", {
    calories_kcal: 97, protein_g: 16.7, carbohydrates_g: 4.4, fat_g: 1.4,
  }, ["fish", "rohu"]),
  foodPer100Grams("milk-buffalo", "Bhainsi ko dudh (buffalo milk)", {
    calories_kcal: 105, protein_g: 4.3, carbohydrates_g: 7.4, fat_g: 6.5,
  }, ["milk"]),
  foodPer100Grams("buttermilk", "Mohi (plain buttermilk)", {
    calories_kcal: 15, protein_g: 0.8, carbohydrates_g: 0.5, fat_g: 1.1,
  }, ["milk"]),

  // Prepared foods, section P. These entries use wheat wrappers.
  foodPer100Grams("momo-chicken-cooked", "Chicken momo (wheat wrapper)", {
    calories_kcal: 206, protein_g: 9.8, carbohydrates_g: 23.6, fat_g: 8.06,
  }, ["wheat"]),
  foodPer100Grams("momo-paneer-cooked", "Paneer momo (wheat wrapper)", {
    calories_kcal: 256, protein_g: 9.3, carbohydrates_g: 28.1, fat_g: 11.7,
  }, ["milk", "wheat"]),

  // USDA FoodData Central, SR Legacy (April 2018), per 100 g edible portion.
  // https://fdc.nal.usda.gov/download-datasets/
  // Look up each FDC ID at https://fdc.nal.usda.gov/.

  // Grains and cereals.
  foodPer100Grams("brown-rice-long-grain-cooked", "Brown rice (long-grain, cooked)", {
    calories_kcal: 123, protein_g: 2.74, carbohydrates_g: 25.58, fat_g: 0.97,
  }), // FDC 169704
  foodPer100Grams("quinoa-cooked", "Quinoa (cooked)", {
    calories_kcal: 120, protein_g: 4.4, carbohydrates_g: 21.3, fat_g: 1.92,
  }), // FDC 168917
  foodPer100Grams("pearl-barley-cooked", "Pearl barley (cooked)", {
    calories_kcal: 123, protein_g: 2.26, carbohydrates_g: 28.22, fat_g: 0.44,
  }, ["barley"]), // FDC 170285
  foodPer100Grams("bulgur-cooked", "Bulgur wheat (cooked)", {
    calories_kcal: 83, protein_g: 3.08, carbohydrates_g: 18.58, fat_g: 0.24,
  }, ["wheat"]), // FDC 170287
  foodPer100Grams("whole-wheat-pasta-cooked", "Whole-wheat pasta (cooked)", {
    calories_kcal: 149, protein_g: 5.99, carbohydrates_g: 30.07, fat_g: 1.71,
  }, ["wheat"]), // FDC 168910
  foodPer100Grams("oatmeal-cooked-water", "Oatmeal (cooked in water)", {
    calories_kcal: 71, protein_g: 2.54, carbohydrates_g: 12, fat_g: 1.52,
  }, ["oats"]), // FDC 173905

  // Legumes.
  foodPer100Grams("lentils-boiled", "Lentils (boiled)", {
    calories_kcal: 116, protein_g: 9.02, carbohydrates_g: 20.13, fat_g: 0.38,
  }, ["lentil"]), // FDC 172421
  foodPer100Grams("chickpeas-boiled", "Chickpeas (boiled)", {
    calories_kcal: 164, protein_g: 8.86, carbohydrates_g: 27.42, fat_g: 2.59,
  }, ["chickpea"]), // FDC 173757
  foodPer100Grams("red-kidney-beans-boiled", "Red kidney beans (boiled)", {
    calories_kcal: 127, protein_g: 8.67, carbohydrates_g: 22.8, fat_g: 0.5,
  }), // FDC 175194
  foodPer100Grams("black-beans-boiled", "Black beans (boiled)", {
    calories_kcal: 132, protein_g: 8.86, carbohydrates_g: 23.71, fat_g: 0.54,
  }), // FDC 173735
  foodPer100Grams("edamame-prepared", "Edamame (prepared)", {
    calories_kcal: 121, protein_g: 11.91, carbohydrates_g: 8.91, fat_g: 5.2,
  }, ["soy"]), // FDC 168411
  foodPer100Grams("green-peas-boiled", "Green peas (boiled)", {
    calories_kcal: 84, protein_g: 5.36, carbohydrates_g: 15.63, fat_g: 0.22,
  }), // FDC 170420
  foodPer100Grams("split-peas-boiled", "Split peas (boiled)", {
    calories_kcal: 118, protein_g: 8.34, carbohydrates_g: 21.1, fat_g: 0.39,
  }), // FDC 172429

  // Eggs, meat, fish and dairy.
  foodPer100Grams("egg-hard-boiled", "Whole egg (hard-boiled)", {
    calories_kcal: 155, protein_g: 12.58, carbohydrates_g: 1.12, fat_g: 10.61,
  }, ["egg"]), // FDC 173424
  foodPer100Grams("chicken-breast-roasted", "Chicken breast (roasted, skinless)", {
    calories_kcal: 165, protein_g: 31.02, carbohydrates_g: 0, fat_g: 3.57,
  }), // FDC 171477
  foodPer100Grams("turkey-breast-roasted", "Turkey breast (roasted, skinless)", {
    calories_kcal: 147, protein_g: 30.13, carbohydrates_g: 0, fat_g: 2.08,
  }), // FDC 171496
  foodPer100Grams("atlantic-salmon-cooked", "Atlantic salmon (farmed, cooked)", {
    calories_kcal: 206, protein_g: 22.1, carbohydrates_g: 0, fat_g: 12.35,
  }, ["fish", "salmon"]), // FDC 175168
  foodPer100Grams("light-tuna-canned-water", "Light tuna (canned in water, drained, no added salt)", {
    calories_kcal: 116, protein_g: 25.51, carbohydrates_g: 0, fat_g: 0.82,
  }, ["fish", "tuna"]), // FDC 171986
  foodPer100Grams("rainbow-trout-cooked", "Rainbow trout (farmed, cooked)", {
    calories_kcal: 168, protein_g: 23.8, carbohydrates_g: 0, fat_g: 7.38,
  }, ["fish", "trout"]), // FDC 173718
  foodPer100Grams("greek-yogurt-plain-nonfat", "Greek yogurt (plain, nonfat)", {
    calories_kcal: 59, protein_g: 10.19, carbohydrates_g: 3.6, fat_g: 0.39,
  }, ["milk"]), // FDC 170894
  foodPer100Grams("cottage-cheese-2-percent", "Cottage cheese (2% milkfat)", {
    calories_kcal: 81, protein_g: 10.45, carbohydrates_g: 4.76, fat_g: 2.27,
  }, ["milk"]), // FDC 172182

  // Vegetables.
  foodPer100Grams("broccoli-boiled", "Broccoli (boiled, drained)", {
    calories_kcal: 35, protein_g: 2.38, carbohydrates_g: 7.18, fat_g: 0.41,
  }), // FDC 169967
  foodPer100Grams("cauliflower-boiled", "Cauliflower (boiled, drained)", {
    calories_kcal: 23, protein_g: 1.84, carbohydrates_g: 4.11, fat_g: 0.45,
  }), // FDC 170397
  foodPer100Grams("cabbage-raw", "Cabbage (raw)", {
    calories_kcal: 25, protein_g: 1.28, carbohydrates_g: 5.8, fat_g: 0.1,
  }), // FDC 169975
  foodPer100Grams("green-beans-boiled", "Green beans (boiled, drained)", {
    calories_kcal: 35, protein_g: 1.89, carbohydrates_g: 7.88, fat_g: 0.28,
  }), // FDC 169141
  foodPer100Grams("pumpkin-boiled", "Pumpkin (boiled, drained)", {
    calories_kcal: 20, protein_g: 0.72, carbohydrates_g: 4.9, fat_g: 0.07,
  }), // FDC 168449
  foodPer100Grams("cucumber-raw-with-peel", "Cucumber (raw, with peel)", {
    calories_kcal: 15, protein_g: 0.65, carbohydrates_g: 3.63, fat_g: 0.11,
  }), // FDC 168409
  foodPer100Grams("red-bell-pepper-raw", "Red bell pepper (raw)", {
    calories_kcal: 26, protein_g: 0.99, carbohydrates_g: 6.03, fat_g: 0.3,
  }), // FDC 170108
  foodPer100Grams("zucchini-boiled-with-skin", "Zucchini (boiled, with skin)", {
    calories_kcal: 15, protein_g: 1.14, carbohydrates_g: 2.69, fat_g: 0.36,
  }), // FDC 169292
  foodPer100Grams("asparagus-boiled", "Asparagus (boiled, drained)", {
    calories_kcal: 22, protein_g: 2.4, carbohydrates_g: 4.11, fat_g: 0.22,
  }), // FDC 168390

  // Fruits.
  foodPer100Grams("avocado-raw", "Avocado (raw)", {
    calories_kcal: 160, protein_g: 2, carbohydrates_g: 8.53, fat_g: 14.66,
  }), // FDC 171705
  foodPer100Grams("blueberries-raw", "Blueberries (raw)", {
    calories_kcal: 57, protein_g: 0.74, carbohydrates_g: 14.49, fat_g: 0.33,
  }), // FDC 171711
  foodPer100Grams("strawberries-raw", "Strawberries (raw)", {
    calories_kcal: 32, protein_g: 0.67, carbohydrates_g: 7.68, fat_g: 0.3,
  }), // FDC 167762
  foodPer100Grams("green-kiwi-raw", "Green kiwifruit (raw)", {
    calories_kcal: 61, protein_g: 1.14, carbohydrates_g: 14.66, fat_g: 0.52,
  }, ["kiwi"]), // FDC 168153
  foodPer100Grams("pineapple-raw", "Pineapple (raw)", {
    calories_kcal: 50, protein_g: 0.54, carbohydrates_g: 13.12, fat_g: 0.12,
  }), // FDC 169124
  foodPer100Grams("watermelon-raw", "Watermelon (raw)", {
    calories_kcal: 30, protein_g: 0.61, carbohydrates_g: 7.55, fat_g: 0.15,
  }), // FDC 167765
  foodPer100Grams("pomegranate-raw", "Pomegranate (raw)", {
    calories_kcal: 83, protein_g: 1.67, carbohydrates_g: 18.7, fat_g: 1.17,
  }), // FDC 169134

  // Nuts, seeds and oils.
  foodPer100Grams("almonds-plain", "Almonds (plain)", {
    calories_kcal: 579, protein_g: 21.15, carbohydrates_g: 21.55, fat_g: 49.93,
  }, ["almond", "tree nut"]), // FDC 170567
  foodPer100Grams("cashews-raw", "Cashews (raw)", {
    calories_kcal: 553, protein_g: 18.22, carbohydrates_g: 30.19, fat_g: 43.85,
  }, ["cashew", "tree nut"]), // FDC 170162
  foodPer100Grams("pistachios-raw", "Pistachios (raw)", {
    calories_kcal: 560, protein_g: 20.16, carbohydrates_g: 27.17, fat_g: 45.32,
  }, ["pistachio", "tree nut"]), // FDC 170184
  foodPer100Grams("chia-seeds-dry", "Chia seeds (dried)", {
    calories_kcal: 486, protein_g: 16.54, carbohydrates_g: 42.12, fat_g: 30.74,
  }), // FDC 170554
  foodPer100Grams("flaxseeds", "Flaxseeds", {
    calories_kcal: 534, protein_g: 18.29, carbohydrates_g: 28.88, fat_g: 42.16,
  }), // FDC 169414
  foodPer100Grams("sunflower-seeds-roasted-unsalted", "Sunflower kernels (dry-roasted, unsalted)", {
    calories_kcal: 582, protein_g: 19.33, carbohydrates_g: 24.07, fat_g: 49.8,
  }), // FDC 170563
  foodPer100Grams("olive-oil", "Olive oil", {
    calories_kcal: 884, protein_g: 0, carbohydrates_g: 0, fat_g: 100,
  }), // FDC 171413
] as const;
