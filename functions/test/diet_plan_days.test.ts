import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { parsePlanFoodSelections, PlanFoodItem, resolvePlanFoodItems } from "../src/food_catalogue";
import { parsePlanDays, PlanDaySelection, planDayFoodItems, planDaySelections, resolvePlanDays } from "../src/diet_plan_days";
import { foodsMatchingReportedAllergies, typedAllergenMentions, typedTextMatchesReportedAllergies } from "../src/plan_food_allergies";
import { parseTemplateContent } from "../src/plan_templates";
import { catalogueFoodConflicts, planFoodReasons, publicDietPlan, structuredFoodAcknowledgements } from "../src/diet_plan_workflow";
import { dietPlanChecks } from "../src/diet_plan_conflicts";
import { ClientIntakeRecord } from "../src/client_intake_service";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import { readFileSync } from "node:fs";

it("gives clients the publication date of the visible plan, not the draft", () => {
  const createdAt = Timestamp.fromDate(new Date("2026-12-01T00:00:00Z"));
  const publishedAt = Timestamp.fromDate(new Date("2026-12-03T19:00:00Z"));
  const document = {
    status: "draft", title: "Unpublished revision",
    created_at: createdAt, published_at: publishedAt,
    published: { status: "published", title: "Published plan" },
  };
  const consultationCompletedAt = createdAt.toMillis();
  const plan = publicDietPlan("plan", document, true, consultationCompletedAt);
  assert.equal(plan?.title, "Published plan");
  assert.equal(plan?.created_at, createdAt.toDate().toISOString());
  assert.equal(plan && "published_at" in plan && plan.published_at, publishedAt.toDate().toISOString());
  const managed = publicDietPlan("plan", { ...document, status: "published" }, false, consultationCompletedAt);
  assert.equal(managed && "published_at" in managed && managed.published_at, publishedAt.toDate().toISOString());
  assert.equal(publicDietPlan("plan", { ...document, published: undefined }, true, consultationCompletedAt), null);
  assert.equal(publicDietPlan("plan", document, true, null), null);
});

it("preserves legacy publication dates and uses the visible snapshot's saved date", () => {
  const document = {
    status: "draft",
    created_at: "2026-12-01T00:00:00Z",
    published_at: "2026-12-03T06:00:00+05:45",
    published: { status: "published", title: "Published plan", created_at: "2026-12-02T00:00:00Z" },
  };
  const consultationCompletedAt = Date.parse(document.created_at);
  const plan = publicDietPlan("plan", document, true, consultationCompletedAt);
  assert.equal(plan && "published_at" in plan && plan.published_at, "2026-12-03T00:15:00.000Z");
  const legacy = publicDietPlan("plan", { ...document, published_at: undefined }, true, consultationCompletedAt);
  assert.equal(legacy?.created_at, "2026-12-02T00:00:00.000Z");
  assert.equal(legacy && "published_at" in legacy, false);
});

const planDaySelectionFoodIds = (days: readonly PlanDaySelection[]) => planDaySelections(days).map(food => food.food_id);

const riceNutrition = {
  standard_portion_size: 100, calories_kcal: 129, protein_g: 2.5, carbohydrates_g: 29.4, fat_g: 0.17,
};

const customFoodId = `custom-${"a".repeat(64)}`;
const customFoods: ReadonlyMap<string, PlanFoodItem> = new Map([[customFoodId, {
  food_id: customFoodId, name: "Custom porridge", unit: "g", amount: 100, allergen_tags: ["oats"],
}]]);

describe("plan food quantities", () => {
  it("keeps exact amounts exactly as before", () => {
    assert.deepEqual(parsePlanFoodSelections([{ food_id: "bhat-cooked", amount: 150.5 }]),
      [{ food_id: "bhat-cooked", amount: 150.5 }]);
    assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections([{ food_id: "bhat-cooked", amount: 150.5 }])), [
      { food_id: "bhat-cooked", amount: 150.5, name: "Bhat (cooked rice)", unit: "g", nutrition: riceNutrition },
    ]);
  });

  it("accepts and trims ranges and text without estimating a number", () => {
    for (const text of ["50–60 gms", "2–3 pcs", "  to taste  ", "1/2 bowl"]) {
      assert.deepEqual(parsePlanFoodSelections([{ food_id: "bhat-cooked", amount_text: text }]),
        [{ food_id: "bhat-cooked", amount_text: text.trim() }]);
    }
    assert.deepEqual(resolvePlanFoodItems(parsePlanFoodSelections([
      { food_id: "bhat-cooked", amount_text: "50–60 gms" },
    ])), [{ food_id: "bhat-cooked", amount_text: "50–60 gms", name: "Bhat (cooked rice)", unit: "g", nutrition: riceNutrition }]);
  });

  it("rejects missing, duplicate, empty, overlong and malformed quantities", () => {
    for (const invalid of [
      [{ food_id: "bhat-cooked" }],
      [{ food_id: "bhat-cooked", amount: 150, amount_text: "150 g" }],
      [{ food_id: "bhat-cooked", amount_text: "   " }],
      [{ food_id: "bhat-cooked", amount_text: "x".repeat(41) }],
      [{ food_id: "bhat-cooked", amount_text: "50\n60 gms" }],
      [{ food_id: "bhat-cooked", amount_text: 50 }],
    ]) assert.throws(() => parsePlanFoodSelections(invalid), AccountInputError);
  });

  it("does not leak a custom food's reference amount beside a text quantity", () => {
    const resolved = resolvePlanFoodItems(parsePlanFoodSelections([
      { food_id: customFoodId, amount_text: "80–100 g" },
    ]), customFoods);
    assert.deepEqual(resolved, [{
      food_id: customFoodId, amount_text: "80–100 g", name: "Custom porridge", unit: "g",
      allergen_tags: ["oats"],
    }]);
    assert(!("amount" in resolved[0]!));
  });
});

describe("day-wise plan content", () => {
  it("preserves meal reminder IDs and rejects duplicates within a day", () => {
    const breakfast = { title: "Breakfast", reminder_id: "meal-breakfast", items: [] };
    const lunch = { title: "Lunch", items: [] };
    const days = [{ meals: [breakfast, lunch] }];
    assert.deepEqual(resolvePlanDays(parsePlanDays(days)), days);
    assert.throws(() => parsePlanDays([{ meals: [breakfast, { ...lunch, reminder_id: breakfast.reminder_id }] }]),
      /duplicate meal reminder identifiers/);
    assert.throws(() => parsePlanDays([{ meals: [{ ...breakfast, reminder_id: "meal-1" }, lunch] }]),
      /duplicate meal reminder identifiers/);
  });

  it("preserves explicit meal times and rejects invalid clock values", () => {
    const days = parsePlanDays([{ meals: [{ title: "Breakfast", time: "08:10", items: [] }] }]);
    assert.equal(resolvePlanDays(days)[0]?.meals[0]?.time, "08:10");
    for (const time of ["24:00", "09:60", "8:10", "", null]) {
      assert.throws(() => parsePlanDays([{ meals: [{ title: "Breakfast", time, items: [] }] }]), AccountInputError);
    }
  });

  const sample = [
    { meals: [
      { title: "Early morning", note: "Oat porridge", items: [{ food_id: "oatmeal-cooked-water", amount: 50 }] },
      { title: "Breakfast", items: [
        { food_id: "chiura-taichin", amount_text: "50–60 gms" },
        { food_id: "dudh-cow", amount: 200 },
      ] },
    ] },
    { meals: [{ title: "Lunch", note: "Grilled chicken bowl", items: [] }] },
  ];

  it("preserves day, meal and food order and normalizes optional notes", () => {
    const parsed = parsePlanDays(sample);
    assert.deepEqual(parsed.map(day => day.meals.map(meal => meal.title)),
      [["Early morning", "Breakfast"], ["Lunch"]]);
    assert.deepEqual(parsed[1], { meals: [{ title: "Lunch", note: "Grilled chicken bowl", items: [] }] });
    assert.deepEqual(planDaySelectionFoodIds(parsed), ["oatmeal-cooked-water", "chiura-taichin", "dudh-cow"]);
    assert.deepEqual(planDaySelectionFoodIds(parsePlanDays([
      { meals: [{ title: "Meal", note: "   ", items: [{ food_id: "bhat-cooked", amount: 100 }] }] },
    ])), ["bhat-cooked"]);
  });

  it("resolves names and units inside every meal", () => {
    const resolved = resolvePlanDays(parsePlanDays(sample));
    assert.deepEqual(resolved[0]!.meals[1]!.items[0], {
      food_id: "chiura-taichin", amount_text: "50–60 gms", name: "Chiura (Taichin beaten rice)", unit: "g",
      nutrition: { standard_portion_size: 100, calories_kcal: 360, protein_g: 7.68, carbohydrates_g: 77.9, fat_g: 1.94 },
    });
    assert.deepEqual(planDayFoodItems(resolved).map(food => food.name), [
      "Oatmeal (cooked in water)", "Chiura (Taichin beaten rice)", "Dudh (cow's milk)",
    ]);
  });

  it("supports reusable custom foods in any meal", () => {
    const resolved = resolvePlanDays(parsePlanDays([
      { meals: [{ title: "Snack", items: [{ food_id: customFoodId, amount_text: "80–100 g" }] }] },
    ]), customFoods);
    assert.deepEqual(resolved[0]!.meals[0]!.items, [{
      food_id: customFoodId, amount_text: "80–100 g", name: "Custom porridge", unit: "g",
      allergen_tags: ["oats"],
    }]);
  });

  it("requires ordered days with named meals and bounded food lists", () => {
    const meal = (extra: Record<string, unknown> = {}) => ({ title: "Meal", ...extra });
    const invalid = [
      null, {}, [], "days",
      [null], [{}], [{ meals: [] }], [{ meals: null }],
      [{ meals: [{}] }], [{ meals: [{ title: "   " }] }], [{ meals: [{ title: "x".repeat(61) }] }],
      [{ meals: [meal({ note: "x".repeat(201) })] }], [{ meals: [meal({ unknown: true })] }],
      [{ day: 1, meals: [meal()] }], [{ meals: [meal({ items: "food" })] }],
      [{ meals: [meal({ items: [null] })] }],
      Array.from({ length: 61 }, () => ({ meals: [meal()] })),
      [{ meals: Array.from({ length: 21 }, () => meal()) }],
      [{ meals: [meal({ items: Array.from({ length: 51 }, () => ({ food_id: "bhat-cooked", amount: 100 })) })] }],
      [{ meals: [meal({ items: [{ food_id: "bhat-cooked", amount: 0 }] })] }],
    ];
    for (const input of invalid) assert.throws(() => parsePlanDays(input), AccountInputError, JSON.stringify(input));
  });

  it("allows unfinished days in drafts but still requires at least one meal", () => {
    const days = parsePlanDays([
      { meals: [{ title: "Breakfast", items: [{ food_id: "bhat-cooked", amount: 100 }] }] },
      { meals: [] },
    ], { allowEmptyDays: true });
    assert.equal(days.length, 2);
    assert.deepEqual(days[1], { meals: [] });
    assert.throws(() => parsePlanDays([{ meals: [] }], { allowEmptyDays: true }),
      /Add at least one meal before saving/);
  });

  it("accepts a long but realistic plan", () => {
    const days = Array.from({ length: 15 }, (_, index) => ({
      meals: ["Early morning", "Breakfast", "Lunch", "Dinner"].map(title => ({
        title,
        note: title === "Breakfast" ? "Oat porridge" : undefined,
        items: [
          { food_id: "bhat-cooked", amount: 100 + index },
          { food_id: "dudh-cow", amount_text: "150–200 ml" },
        ],
      })),
    }));
    const parsed = parsePlanDays(days);
    assert.equal(parsed.length, 15);
    assert.equal(planDaySelectionFoodIds(parsed).length, 120);
    assert.equal(resolvePlanDays(parsed).length, 15);
  });
});

describe("manually added foods (Phase 1, 2026-12-18)", () => {
  const manual = {
    food_id: "manual-porridge01", source: "manual", name: "  Homemade millet porridge ", unit: "bowl", amount: 1,
    preparation: " Cooked with water, no added sugar. ", allergen_tags: ["Millet", "millet", " Oats "],
    entered_nutrition: { calories_kcal: 210, protein_g: 6 },
  };
  const day = (items: unknown[]) => [{ meals: [{ title: "Breakfast", items }] }];

  it("stores a typed food as a food in the meal with only the details entered", () => {
    const days = resolvePlanDays(parsePlanDays(day([
      manual,
      { food_id: "manual-tea0000001", name: "Ginger tea", unit: "cup", amount_text: "1 small cup" },
      { food_id: "chiura-taichin", amount_text: "50–60 gms", preparation: "Soaked for 10 minutes" },
    ])));
    const [porridge, tea, chiura] = days[0]!.meals[0]!.items;
    assert.deepEqual(porridge, {
      food_id: "manual-porridge01", source: "manual", name: "Homemade millet porridge", unit: "bowl", amount: 1,
      preparation: "Cooked with water, no added sugar.", allergen_tags: ["Millet", "Oats"],
      entered_nutrition: { calories_kcal: 210, protein_g: 6 },
    });
    // Nothing is estimated: no catalogue nutrition and no tags or values the dietitian did not enter.
    assert.deepEqual(tea, { food_id: "manual-tea0000001", source: "manual", name: "Ginger tea", unit: "cup",
      amount_text: "1 small cup" });
    assert.equal(chiura!.preparation, "Soaked for 10 minutes");
    assert.equal(chiura!.name, resolvePlanDays(parsePlanDays(day([
      { food_id: "chiura-taichin", amount_text: "50–60 gms" }])))[0]!.meals[0]!.items[0]!.name);
    // Manual foods never reach the catalogue or custom-food lookup.
    assert.deepEqual(planDaySelections(parsePlanDays(day([manual,
      { food_id: "chiura-taichin", amount: 50, preparation: "Soaked" }]))), [{ food_id: "chiura-taichin", amount: 50 }]);
  });

  it("leaves catalogue foods exactly as before when no preparation is given", () => {
    const selection = { food_id: "dudh-cow", amount: 150 };
    const [before] = resolvePlanFoodItems(parsePlanFoodSelections([selection]));
    assert.deepEqual(resolvePlanDays(parsePlanDays(day([selection])))[0]!.meals[0]!.items[0], before);
    assert(!("preparation" in before!));
  });

  it("keeps saved details when an editor sends only the ID and quantity", () => {
    const saved = resolvePlanDays(parsePlanDays(day([manual])));
    const previous = planDayFoodItems(saved);
    const [kept] = resolvePlanDays(parsePlanDays(day([{ food_id: "manual-porridge01", amount: 2 }])),
      new Map(), previous)[0]!.meals[0]!.items;
    assert.deepEqual(kept, { ...saved[0]!.meals[0]!.items[0], amount: 2 });
    // An unknown reference is refused rather than stored without a name.
    assert.throws(() => resolvePlanDays(parsePlanDays(day([{ food_id: "manual-unknown01", amount: 1 }]))),
      /Enter the name and unit for each manually added food/);
    // Full details replace the saved ones, so tags and nutrition can be removed.
    const [edited] = resolvePlanDays(parsePlanDays(day([{ food_id: "manual-porridge01", name: "Porridge",
      unit: "bowl", amount: 1 }])), new Map(), previous)[0]!.meals[0]!.items;
    assert.deepEqual(edited, { food_id: "manual-porridge01", source: "manual", name: "Porridge", unit: "bowl", amount: 1 });
  });

  it("rejects malformed manual foods and preparation notes", () => {
    for (const [item, message] of [
      [{ ...manual, food_id: "manual-x" }, /invalid identifier/],
      [{ ...manual, food_id: "manual-UPPERCASE1" }, /invalid identifier/],
      [{ ...manual, calories: 3 }, /unsupported field/],
      [{ ...manual, source: "catalogue" }, /invalid source/],
      [{ ...manual, name: " " }, /food name of up to 80/],
      [{ ...manual, name: "x".repeat(81) }, /food name of up to 80/],
      [{ ...manual, unit: undefined }, /unit of up to 30/],
      [{ ...manual, amount: 0 }, /positive amount/],
      [{ ...manual, amount_text: "1 bowl" }, /either an amount or a quantity description/],
      [{ ...manual, preparation: "x".repeat(201) }, /preparation must be up to 200/],
      [{ ...manual, allergen_tags: "Millet" }, /up to 12 ingredient/],
      [{ ...manual, allergen_tags: Array.from({ length: 13 }, (_, i) => `tag ${i}`) }, /up to 12 ingredient/],
      [{ ...manual, allergen_tags: [""] }, /up to 40 characters/],
      [{ ...manual, entered_nutrition: {} }, /calories, protein, carbohydrates and fat only/],
      [{ ...manual, entered_nutrition: { fibre_g: 2 } }, /calories, protein, carbohydrates and fat only/],
      [{ ...manual, entered_nutrition: { calories_kcal: -1 } }, /from 0 to 10000/],
      [{ ...manual, entered_nutrition: { fat_g: 1001 } }, /from 0 to 1000/],
      [{ food_id: "dudh-cow", amount: 1, preparation: 7 }, /preparation must be up to 200/],
      [{ food_id: "dudh-cow", amount: 1, name: "Milk" }, /catalogue ID and an amount/],
    ] as const) {
      assert.throws(() => parsePlanDays(day([item])), (error: unknown) =>
        error instanceof AccountInputError && (message as RegExp).test(error.message), JSON.stringify(item));
    }
  });

  it("checks typed foods against the client's allergies by tag, name and preparation", () => {
    const foods = (items: unknown[]) => planDayFoodItems(resolvePlanDays(parsePlanDays(day(items))));
    const typed = (name: string, extra: Record<string, unknown> = {}) =>
      ({ food_id: "manual-check0001", name, unit: "serving", amount: 1, ...extra });
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Peanut butter toast")]), ["Peanuts"]),
      ["Peanut butter toast"]);
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Toast", { allergen_tags: ["groundnut"] })]),
      ["Peanuts"]), ["Toast"]);
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Toast", { preparation: "Spread with peanut butter" })]),
      ["Peanuts"]), ["Toast"]);
    // An allergy outside the known ingredient list still matches the typed name.
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Strawberry smoothie")]), ["Strawberry"]),
      ["Strawberry smoothie"]);
    // A catalogue food is checked by its tags, plus a preparation note when one is given.
    assert.deepEqual(foodsMatchingReportedAllergies(foods([{ food_id: "chiura-taichin", amount: 50,
      preparation: "Fried in groundnut oil" }]), ["Peanuts"]).length, 1);
    assert.deepEqual(foodsMatchingReportedAllergies(foods([{ food_id: "chiura-taichin", amount: 50 }]), ["Peanuts"]), []);
    // No false match inside another word, and nothing to match without allergies.
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Coconut water")]), ["Nuts"]), []);
    assert.deepEqual(foodsMatchingReportedAllergies(foods([typed("Peanut butter toast")]), []), []);
  });

  it("names typed allergens for the plan's acknowledgeable conflict checks", () => {
    const [manualToast, cataloguePrep, catalogue] = planDayFoodItems(resolvePlanDays(parsePlanDays(day([
      { food_id: "manual-check0002", name: "Peanut butter toast", unit: "slice", amount: 1,
        allergen_tags: ["Wheat"] },
      { food_id: "chiura-taichin", amount: 50, preparation: "Fried in groundnut oil" },
      { food_id: "chiura-taichin", amount: 50 },
    ]))));
    // Typed text only: a manual food's name and any preparation note, never catalogue tags.
    assert.deepEqual(typedAllergenMentions(manualToast!), ["peanut"]);
    assert.deepEqual(typedAllergenMentions(cataloguePrep!), ["groundnut"]);
    assert.deepEqual(typedAllergenMentions(catalogue!), []);
    // A whole written allergy answer found in typed text counts as well.
    const smoothie = planDayFoodItems(resolvePlanDays(parsePlanDays(day([
      { food_id: "manual-check0003", name: "Strawberry smoothie", unit: "glass", amount: 1 },
    ]))))[0]!;
    assert.equal(typedTextMatchesReportedAllergies(smoothie, ["Strawberry"]), true);
    assert.equal(typedTextMatchesReportedAllergies(smoothie, ["Peanuts"]), false);
    assert.equal(typedTextMatchesReportedAllergies(catalogue!, ["Peanuts"]), false);
    // Tags alone never count as typed text.
    const tagged = planDayFoodItems(resolvePlanDays(parsePlanDays(day([
      { food_id: "manual-check0004", name: "Toast", unit: "slice", amount: 1, allergen_tags: ["groundnut"] },
    ]))))[0]!;
    assert.equal(typedTextMatchesReportedAllergies(tagged, ["Peanuts"]), false);
  });

  it("builds the conflict IDs shared with the Flutter editors, in English, Nepali and romanised names", () => {
    const fixture = JSON.parse(readFileSync("test/fixtures/allergy_conflict_ids.json", "utf8")) as {
      cases: { name: string; allergies: string[]; food: PlanFoodItem & { allergen_tags?: string[] };
        conflicts: string[] }[];
    };
    assert(fixture.cases.length >= 10);
    for (const { name, allergies, food, conflicts } of fixture.cases) {
      // Catalogue foods in the fixture carry the catalogue's own tags.
      const seed = foodCatalogueSeed.find(entry => entry.id === food.food_id);
      if (seed) assert.deepEqual(food.allergen_tags ?? [], [...seed.allergen_tags], name);
      const intake = { clientId: "client", allergies, medicalConditions: [], sections: [],
        submittedAt: null, updatedAt: null } as unknown as ClientIntakeRecord;
      const found = catalogueFoodConflicts(food, dietPlanChecks(intake), allergies);
      assert.deepEqual([...found.keys()].sort(), [...conflicts].sort(), name);
    }
  });

  it("uses saved reasons only while the food list is untouched", () => {
    const milk = { conflict: "allergy:milk", reason: "Agreed earlier." };
    const saved = [{ food_id: "paneer-plain", acknowledgements: [milk] }, { food_id: "paneer-plain" },
      { food_id: "manual-paneer01", acknowledgements: [milk] }] as unknown as PlanFoodItem[];
    const sent = (entries: unknown[]) => structuredFoodAcknowledgements(entries);

    // Submitting, publishing or a title-only save.
    const untouched = planFoodReasons(sent([]), saved, false);
    assert.equal(untouched("paneer-plain", "allergy:milk"), milk.reason);
    assert.equal(untouched("manual-paneer01", "allergy:milk"), milk.reason);
    assert.equal(untouched("paneer-plain", "allergy:peanut"), undefined);
    assert.equal(untouched("paneer-other", "allergy:milk"), undefined);

    // Foods were sent without reasons: nothing is filled in from the last save.
    const resent = planFoodReasons(structuredFoodAcknowledgements(undefined), saved, true);
    for (const id of ["paneer-plain", "manual-paneer01"]) assert.equal(resent(id, "allergy:milk"), undefined, id);

    // Sent reasons stay tied to their exact food ID and conflict.
    const custom = `custom-${"a".repeat(64)}`;
    const written = planFoodReasons(sent([{ food_id: custom, ...milk },
      { food_id: "paneer-plain", conflict: "allergy:peanut", reason: "Peanut-free oil." }]), saved, true);
    assert.equal(written(custom, "allergy:milk"), milk.reason);
    assert.equal(written("paneer-plain", "allergy:peanut"), "Peanut-free oil.");
    assert.equal(written("paneer-plain", "allergy:milk"), undefined);
    assert.equal(written("manual-paneer01", "allergy:milk"), undefined);
  });

  it("keeps manual foods out of shared templates", () => {
    const template = (items: unknown[]) => ({ title: "Template", description: "", days: day(items) });
    assert.throws(() => parseTemplateContent(template([manual])),
      /Shared templates can use FitNep catalogue foods only. Remove manually added foods before saving./);
    assert.throws(() => parseTemplateContent(template([{ food_id: "dudh-cow", amount: 1,
      preparation: "Call 9800000000 first" }])), /preparation/);
    const content = parseTemplateContent(template([{ food_id: "dudh-cow", amount: 1, preparation: "Serve warm" }]));
    assert.equal(content.days[0]!.meals[0]!.items[0]!.preparation, "Serve warm");
  });
});
