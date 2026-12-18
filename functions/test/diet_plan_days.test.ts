import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { parsePlanFoodSelections, PlanFoodItem, resolvePlanFoodItems } from "../src/food_catalogue";
import { parsePlanDays, PlanDaySelection, planDayFoodItems, planDaySelections, resolvePlanDays } from "../src/diet_plan_days";
import { publicDietPlan } from "../src/diet_plan_workflow";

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
