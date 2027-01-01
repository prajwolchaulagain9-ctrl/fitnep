import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { catalogueFoodById, resolvePlanFoodItems } from "../src/food_catalogue";
import { alternativeSource, savedAlternativeFilter } from "../src/food_alternatives";
import { matchServing } from "../src/food_swap_serving";

const food = (food_id: string, amount = 100) => resolvePlanFoodItems([{ food_id, amount }])[0]!;
const rice = food("bhat-cooked", 200);
const quinoa = food("quinoa-cooked");

it("Given a Nepal catalogue portion, when USDA nutrition is matched, then the rounded serving is checked", () => {
  const match = matchServing(rice, quinoa, 0)!;
  assert.equal(match.original.kcal, 258);
  assert.equal(match.replacement.amount, 215);
  assert.equal(match.replacement.kcal, 258);
  assert.equal(matchServing(rice, rice), null);
  assert.equal(matchServing(rice, { ...quinoa, nutrition: undefined }), null);
  assert.equal(matchServing(food("bhat-cooked", 0.01), quinoa, 5), null);
  assert.ok(matchServing(food("bhat-cooked", 0.01), quinoa, 10));
});

it("Given different display precisions, when callers compare servings, then tolerance follows displayed precision", () => {
  const small = food("bhat-cooked", 1.4);
  assert.equal(matchServing(small, quinoa, 5)?.replacement.amount, 1.51);
  assert.equal(matchServing(small, quinoa, 5, 0), null);
  const invalid = { ...quinoa, nutrition: { ...quinoa.nutrition!, standard_portion_size: Infinity } };
  assert.equal(matchServing(rice, invalid), null);
  assert.equal(matchServing(food(rice.food_id, 0), quinoa), null);
});

it("Given legacy food names, when aliases resolve, then only unique matches survive", () => {
  assert.equal(alternativeSource("Rice")?.id, rice.food_id);
  assert.equal(alternativeSource("ओट्स"), undefined);
  assert.equal(alternativeSource("Unknown food"), undefined);
});

// An unsafe swap must never be offered, and an unclear answer never counts as safe.
describe("Given dietary declarations, when alternatives are screened, then allergens and restrictions are respected", () => {
  const saved = { client_id: "client", status: "submitted", allergies: [],
    restrictions: { dietary_restrictions: "None" } };
  const check = (id: string, data: Record<string, unknown> | undefined) =>
    savedAlternativeFilter("client", data)(catalogueFoodById(id)!);

  it("Given persisted declarations, when screening runs, then unusable data fails while explicit none and legacy records pass", () => {
    const rice = "bhat-cooked";
    for (const data of [undefined, { ...saved, status: "draft" }, { ...saved, status: "information_requested" },
      { ...saved, client_id: "another-client" }, { ...saved, allergies: undefined },
      { ...saved, restrictions: undefined }, { ...saved, allergies: ["  "] },
      { ...saved, allergies: [false] }, { ...saved, restrictions: {} },
      { ...saved, restrictions: { dietary_restrictions: false } },
      { ...saved, restrictions: "Pescatarian" }, { ...saved, allergies: ["unknown ingredient"] }]) {
      assert.equal(check(rice, data), "restriction-information-required", JSON.stringify(data));
    }
    assert.equal(check(rice, saved), undefined);
    assert.equal(check("dahi-plain", { food_allergies: " No known allergies ", dietary_restrictions: [] }), undefined);
    assert.equal(check("dahi-plain", { food_allergies: " दूध ", dietary_restrictions: "None" }), "restrictions-conflict");
  });

  it("Given catalogue allergens, when foods are screened, then specific identities remain distinct", () => {
    const examples = [
      ["  दूध  ", "dahi-plain", "bhat-cooked"],
      ["Doodh", "milk-buffalo", "bhat-cooked"],
      ["  EGGS  ", "egg-hard-boiled", "bhat-cooked"],
      ["भुइँ बदाम", "peanuts-roasted", "almonds-plain"],
      ["Tree nuts", "walnut-kernels", "peanuts-roasted"],
      ["Cashews", "cashews-raw", "almonds-plain"],
      ["Wheat", "whole-wheat-pasta-cooked", "pearl-barley-cooked"],
      ["गहुँको पिठो", "whole-wheat-pasta-cooked", "pearl-barley-cooked"],
      ["Soya", "tofu-plain", "lentils-boiled"],
      ["माछा", "rohu-raw", "prawn-raw"],
      ["Shellfish", "prawn-raw", "rohu-raw"],
      ["तिल", "white-sesame-seeds", "mustard-seeds-dry"],
      ["तोरी", "mustard-seeds-dry", "white-sesame-seeds"],
      ["चना", "chickpeas-boiled", "lentils-boiled"],
      ["Garbanzo beans", "chana-dal-dry", "lentils-boiled"],
    ] as const;
    for (const [allergen, conflict, compatible] of examples) {
      const data = { ...saved, allergies: [allergen] };
      assert.equal(check(conflict, data), "restrictions-conflict", allergen);
      assert.equal(check(compatible, data), undefined, allergen);
    }
    assert.equal(check("momo-paneer-cooked", { ...saved, allergies: ["soy; Milk and WHEAT"] }), "restrictions-conflict");
  });

  it("Given diet markers and exclusions, when foods are screened, then ordinary preferences and dislikes stay optional", () => {
    const submitted = { ...saved, submitted_at: "2026-01-01T00:00:00Z" };
    const data = { ...submitted, allergies: ["milk"], restrictions: "No sesame; Gluten-free",
      answers: { dietary_preference: "Vegetarian", disliked_foods: "Quinoa" },
      responses: { food_preferences: "Rice, vegetarian meals" } };
    for (const food of ["dahi-plain", "chicken-breast-roasted", "egg-hard-boiled",
      "white-sesame-seeds", "pearl-barley-cooked"]) {
      assert.equal(check(food, data), "restrictions-conflict", food);
    }
    assert.equal(check("quinoa-cooked", data), undefined);
    assert.equal(check("dahi-plain", { ...saved, restrictions: "Strict vegan" }), "restrictions-conflict");
    assert.equal(check("dal-cooked", { ...saved, restrictions: "Vegan" }), "restriction-information-required");
    assert.equal(check("dahi-plain", { ...submitted, food_preferences: "Vegan", answers: { dietary_preference: "Non-vegetarian" } }),
      "restrictions-conflict");
    const nonVegetarian = { ...submitted, answers: { dietary_preference: "Non-vegetarian" },
      responses: { food_preferences: "Vegan meals, allergic to milk" } };
    assert.equal(check("dahi-plain", nonVegetarian), undefined);
    assert.equal(check("quinoa-cooked", nonVegetarian), undefined);
    assert.equal(check("dahi-plain", { ...saved, restrictions: "Lactose intolerance" }), "restriction-information-required");
    assert.equal(check("quinoa-cooked", { ...saved, restrictions: "Lactose intolerance" }), undefined);
  });

  it("Given single-ingredient aliases, when foods are screened, then allergen identities stay separate", () => {
    const custom = { ...catalogueFoodById("bhat-cooked")!, id: "custom-" + "a".repeat(64),
      name: "Snack", is_custom: true };
    const screen = (allergy: string, tag: string) =>
      savedAlternativeFilter("client", { ...saved, allergies: [allergy] })({ ...custom, allergen_tags: [tag] });

    for (const [tag, conflict, compatible] of [
      ["paneer", "milk", "soy"], ["  PANIR  ", "milk", "soy"], ["पनीर", "milk", "soy"], ["मोही", "milk", "egg"],
      ["buttermilk", "milk", "soy"], ["Greek yoghurt", "milk", "egg"], ["Cottage cheese (2% milkfat)", "milk", "egg"],
      ["Bhatmas", "soy", "milk"], ["Plain tofu", "soy", "milk"], ["Edamame (prepared)", "soy", "milk"],
      ["Gahu", "wheat", "barley"], ["Bulgur wheat", "wheat", "barley"], ["Oatmeal", "oat", "wheat"],
      ["Bhuin badam", "peanut", "almond"], ["Okhar (walnut kernels)", "walnut", "cashew"],
      ["Atlantic salmon (farmed, cooked)", "fish", "tuna"], ["Jhinge machha (raw prawn)", "crustacean", "fish"],
      ["Tori", "mustard", "sesame"], ["Seto til", "sesame", "mustard"], ["Green kiwifruit", "kiwi", "milk"],
    ] as const) {
      assert.equal(screen(conflict, tag), "restrictions-conflict", tag);
      assert.equal(screen(compatible, tag), undefined, tag);
    }
    for (const tag of ["almond milk", "soy milk", "oat milk"]) {
      assert.equal(screen("milk", tag), undefined, tag);
    }
  });

  it("Given unresolved tags, when declarations are checked, then missing information differs from explicit empty values", () => {
    const custom = { ...catalogueFoodById("bhat-cooked")!, id: "custom-" + "a".repeat(64),
      name: "Snack", is_custom: true };
    const milk = savedAlternativeFilter("client", { ...saved, allergies: ["milk"] });
    for (const tag of ["Brown rice", "Chicken momo", "Paneer momo", "lactose"]) {
      assert.equal(milk({ ...custom, allergen_tags: [tag] }), "restriction-information-required", tag);
    }
    assert.equal(milk({ ...custom, allergen_tags: [] }), undefined);
    assert.equal(savedAlternativeFilter("client", saved)({ ...custom, allergen_tags: ["Brown rice"] }), undefined);
    const lactose = savedAlternativeFilter("client", { ...saved, restrictions: "Lactose intolerance" });
    assert.equal(lactose({ ...custom, allergen_tags: ["panir"] }), "restriction-information-required");
    assert.equal(check("quinoa-cooked", { ...saved, restrictions: "Lactose intolerance" }), undefined);
    const gluten = savedAlternativeFilter("client", { ...saved, restrictions: "Gluten-free" });
    assert.equal(gluten({ ...custom, allergen_tags: ["पकाएको जौ"] }), "restrictions-conflict");
    assert.equal(gluten({ ...custom, allergen_tags: ["oat porridge"] }), "restrictions-conflict");
    assert.equal(check("dahi-plain", { ...saved, restrictions: "No paneer" }), undefined);
    assert.equal(savedAlternativeFilter("client", { ...saved, restrictions: "No paneer" })(
      { ...custom, allergen_tags: ["paneer"] }), "restrictions-conflict");
  });

  it("Given a custom food with a catalogue namesake, when screening runs, then only custom declarations apply", () => {
    const rice = catalogueFoodById("bhat-cooked")!;
    const custom = { ...rice, id: "custom-" + "a".repeat(64), is_custom: true };
    const screen = savedAlternativeFilter("client", { ...saved, allergies: ["dairy", "cashew"] });
    assert.equal(screen(rice), undefined);
    assert.equal(screen({ ...custom, allergen_tags: ["sesame"] }), undefined);
    assert.equal(screen({ ...custom, allergen_tags: ["  दही  ", " Peanuts "] }), "restrictions-conflict");
    assert.equal(screen({ ...custom, allergen_tags: ["Tree nut"] }), "restriction-information-required");
    assert.equal(savedAlternativeFilter("client", { ...saved, allergies: ["Wheat"] })(
      { ...custom, allergen_tags: ["gluten"] }), "restriction-information-required");
    assert.equal(screen({ ...custom, name: "Milk rice" }), "restriction-information-required");
    assert.equal(screen({ ...custom, allergen_tags: ["Other allergen"] }), "restriction-information-required");
    for (const tags of [undefined, "milk", [2], ["   "]]) {
      assert.equal(screen({ ...custom, allergen_tags: tags as string[] }), "restriction-information-required");
    }
    assert.equal(savedAlternativeFilter("client", { ...saved, restrictions: "Vegan" })(custom),
      "restriction-information-required");
  });
});
