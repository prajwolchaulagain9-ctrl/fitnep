import assert from "node:assert/strict";
import { it } from "node:test";
import { resolvePlanFoodItems } from "../src/food_catalogue";
import { alternativeSource } from "../src/food_alternatives";
import { matchServing } from "../src/food_swap_serving";

const food = (food_id: string, amount = 100) => resolvePlanFoodItems([{ food_id, amount }])[0]!;
const rice = food("bhat-cooked", 200);
const quinoa = food("quinoa-cooked");

it("matches a Nepal catalogue portion against USDA nutrition and checks the rounded amount", () => {
  const match = matchServing(rice, quinoa, 0)!;
  assert.equal(match.original.kcal, 258);
  assert.equal(match.replacement.amount, 215);
  assert.equal(match.replacement.kcal, 258);
  assert.equal(matchServing(rice, rice), null);
  assert.equal(matchServing(rice, { ...quinoa, nutrition: undefined }), null);
  assert.equal(matchServing(food("bhat-cooked", 0.01), quinoa, 5), null);
  assert.ok(matchServing(food("bhat-cooked", 0.01), quinoa, 10));
});

it("checks tolerance at the precision each caller can display", () => {
  const small = food("bhat-cooked", 1.4);
  assert.equal(matchServing(small, quinoa, 5)?.replacement.amount, 1.51);
  assert.equal(matchServing(small, quinoa, 5, 0), null);
  const invalid = { ...quinoa, nutrition: { ...quinoa.nutrition!, standard_portion_size: Infinity } };
  assert.equal(matchServing(rice, invalid), null);
  assert.equal(matchServing(food(rice.food_id, 0), quinoa), null);
});

it("keeps unique legacy names and declines ambiguous or unknown aliases", () => {
  assert.equal(alternativeSource("Rice")?.id, rice.food_id);
  assert.equal(alternativeSource("ओट्स"), undefined);
  assert.equal(alternativeSource("Unknown food"), undefined);
});
