import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { foodAlternatives } from "../src/food_alternatives";
import { parseIntake } from "../src/firestore_client_intake_repository";
import {
  createExchangeList, ExchangeListError, exchangeListLimits, foodGroups, parseExchangeListContent,
  parseExchangeListId, parseExchangeListQuery, publicExchangeList, setExchangeListStatus, updateExchangeList,
} from "../src/exchange_lists";

describe("client food alternatives", () => {
  const intake = (allergies: string[], restrictions = "None") =>
    parseIntake("client", { status: "submitted", allergies, restrictions });

  it("matches energy within the food group and screens wheat, barley and oats", () => {
    const result = foodAlternatives("Bhat (cooked rice)", "200 g", intake([], "Gluten-free"));
    assert.equal(result.group, "Prepared grains");
    assert.deepEqual(result.foods.map(food => food.id), [
      "dhindo-maize-cooked", "chiura-taichin", "brown-rice-long-grain-cooked", "quinoa-cooked",
    ]);
    assert.equal(result.foods.find(food => food.id === "quinoa-cooked")?.suggested_grams, 215);
  });

  it("excludes reported ingredients and dietary conflicts even for aliases", () => {
    const result = foodAlternatives("Chicken", "1 piece", intake(["fish", "egg"], "No shellfish"));
    assert.deepEqual(result.foods.map(food => food.id), ["turkey-breast-roasted"]);
    assert.deepEqual(foodAlternatives("Chicken", "", intake([]), "Vegetarian").foods, []);
    assert.deepEqual(foodAlternatives("Paneer", "", intake(["दूध"])).foods, []);
    assert.deepEqual(foodAlternatives("Dahi (plain curd)", "", intake([], "vegan")).foods, []);
  });

  it("requires a known food and screenable intake", () => {
    assert.deepEqual(foodAlternatives("Rice", "1 cup").foods, []);
    assert.deepEqual(foodAlternatives("Rice", "", intake([], "low potassium")).foods, []);
    assert.deepEqual(foodAlternatives("House special", "", intake([])).foods, []);
  });
});

// US21 Phase 4. Fictional data only; phone numbers are zero-padded and
// e-mail addresses use reserved example domains.

const list = (overrides: Record<string, unknown> = {}) => ({
  name: "Test cereal alternatives",
  description: "Dietitian-chosen cereal portions for breakfast.",
  items: [{ food_id: "bhat-cooked", amount: 150 }, { food_id: "chiura-taichin", amount_text: "1 cup / 40 g" }],
  ...overrides,
});
const items = (count: number) =>
  Array.from({ length: count }, (_, index) => ({ food_id: `test-food-${index}`, amount: 10 }));

describe("exchange list content validation", () => {
  it("accepts numeric and text quantities, trims text and keeps the dietitian's order", () => {
    const parsed = parseExchangeListContent(list({ name: "  Test cereals  ", food_group: "cereals_grains" }));
    assert.deepEqual(parsed, {
      name: "Test cereals",
      description: "Dietitian-chosen cereal portions for breakfast.",
      food_group: "cereals_grains",
      items: [{ food_id: "bhat-cooked", amount: 150 }, { food_id: "chiura-taichin", amount_text: "1 cup / 40 g" }],
    });
  });

  it("makes the food group optional and accepts only the listed groups", () => {
    assert.equal(parseExchangeListContent(list()).food_group, null);
    assert.equal(parseExchangeListContent(list({ food_group: null })).food_group, null);
    for (const group of foodGroups) assert.equal(parseExchangeListContent(list({ food_group: group })).food_group, group);
    for (const group of ["grains", "", 1, ["fruits"]]) {
      assert.throws(() => parseExchangeListContent(list({ food_group: group })), AccountInputError);
    }
  });

  it("requires a name up to 60 characters and a description up to 300", () => {
    assert.equal(parseExchangeListContent(list({ name: "x".repeat(60) })).name.length, 60);
    assert.equal(parseExchangeListContent(list({ description: "x".repeat(300) })).description.length, 300);
    assert.equal(parseExchangeListContent(list({ description: "Line one\nLine two\tend" })).description,
      "Line one\nLine two\tend");
    for (const name of [undefined, "", "   ", "x".repeat(61), "Bad\nname", 7]) {
      assert.throws(() => parseExchangeListContent(list({ name })), AccountInputError, String(name));
    }
    for (const description of [undefined, null, "", "  ", "x".repeat(301), "Bad\u0000text", 7]) {
      assert.throws(() => parseExchangeListContent(list({ description })), AccountInputError, String(description));
    }
  });

  it("needs 2 to 30 alternatives, each food once, with amounts up to 10,000", () => {
    assert.equal(parseExchangeListContent(list({ items: items(2) })).items.length, 2);
    assert.equal(parseExchangeListContent(list({ items: items(30) })).items.length, 30);
    for (const value of [[], items(1), items(31), "bhat-cooked", undefined]) {
      assert.throws(() => parseExchangeListContent(list({ items: value })), AccountInputError);
    }
    assert.throws(() => parseExchangeListContent(list({ items: [
      { food_id: "bhat-cooked", amount: 100 }, { food_id: "bhat-cooked", amount_text: "1 cup" }] })),
    /only once/);
    assert.equal(parseExchangeListContent(list({ items: [
      { food_id: "bhat-cooked", amount: 10_000 }, { food_id: "dal-cooked", amount: 0.5 }] })).items[0]!.amount, 10_000);
    for (const amount of [10_000.5, 0, -1, Number.NaN, "100"]) {
      assert.throws(() => parseExchangeListContent(list({ items: [
        { food_id: "bhat-cooked", amount }, { food_id: "dal-cooked", amount: 10 }] })), AccountInputError, String(amount));
    }
  });

  it("refuses schedule slots, refresh flags, food details and equivalence fields on alternatives", () => {
    for (const extra of [{ slot: { day: 1, meal: "lunch" } }, { refresh_nutrition: true }, { name: "Forged" },
      { nutrition: { calories_kcal: 0 } }, { allergen_tags: [] }, { unit: "g" }, { equivalent_to: "dal-cooked" },
      { exchange_value: 1 }, { ratio: 2 }, { note: "Swap freely" }]) {
      assert.throws(() => parseExchangeListContent(list({ items: [
        { food_id: "bhat-cooked", amount: 100, ...extra }, { food_id: "dal-cooked", amount: 10 }] })),
      AccountInputError, JSON.stringify(extra));
    }
  });

  it("checks names, descriptions and text quantities for contact details without echoing them", () => {
    const cases: Record<string, unknown>[] = [
      { name: "Call 980-000-0000" },
      { description: "Ask test.client@example.com before swapping" },
      { description: "Contact 9800000000 for changes" },
      { items: [{ food_id: "bhat-cooked", amount_text: "phone 9800000000" }, { food_id: "dal-cooked", amount: 10 }] },
    ];
    for (const overrides of cases) {
      assert.throws(() => parseExchangeListContent(list(overrides)), (error: Error) =>
        error instanceof AccountInputError && /e-mail addresses and phone numbers/.test(error.message) &&
        !/980|example/.test(error.message));
    }
    const fine = parseExchangeListContent(list({
      name: "Test 1400-1500 kcal cereals",
      description: "Choose one: 100/150 g; 2-3 pieces; at 7:30 am. Ask the dietitian if unsure.",
      items: [{ food_id: "bhat-cooked", amount_text: "120-150 g cooked" }, { food_id: "dal-cooked", amount_text: "½ cup" }],
    }));
    assert.equal(fine.items.length, 2);
  });

  it("rejects client, plan, system and equivalence fields before touching storage", async () => {
    const actor = { uid: "dietitian-a", role: "dietitian" as const };
    const db = {} as Firestore;
    for (const key of ["client_id", "client_name", "plan_id", "owner_id", "status", "revision", "health",
      "equivalence", "totals", "items_equivalent", "note"]) {
      await assert.rejects(createExchangeList(db, actor, { ...list(), request_id: "r1", [key]: "x" }, "c"),
        AccountInputError, key);
    }
    await assert.rejects(updateExchangeList(db, actor, "l1", { ...list(), revision: 1, request_id: "r1" }, "c"),
      AccountInputError);
    await assert.rejects(setExchangeListStatus(db, actor, "l1", "archived", { revision: 1, name: "x" }, "c"),
      AccountInputError);
    for (const revision of [undefined, 0, -1, 1.5, "1"]) {
      await assert.rejects(setExchangeListStatus(db, actor, "l1", "archived", { revision }, "c"),
        /Reload your exchange lists/);
    }
    for (const requestId of [undefined, "", "has space", "x".repeat(129)]) {
      await assert.rejects(createExchangeList(db, actor, { ...list(), request_id: requestId }, "c"), AccountInputError);
    }
  });

  it("validates list IDs and filters", () => {
    assert.equal(parseExchangeListId("abc_DEF-123"), "abc_DEF-123");
    for (const id of ["", "a/b", "a b", "x".repeat(129), undefined]) {
      assert.throws(() => parseExchangeListId(id), AccountInputError);
    }
    assert.deepEqual(parseExchangeListQuery({}), { status: "active" });
    assert.deepEqual(parseExchangeListQuery({ status: "archived", food_group: "fruits" }),
      { status: "archived", foodGroup: "fruits" });
    for (const query of [{ status: "deleted" }, { food_group: "sweets" }, { search: "rice" }, { client_id: "c1" },
      { status: ["active", "archived"] }]) {
      assert.throws(() => parseExchangeListQuery(query), AccountInputError);
    }
  });

  it("returns lists without owner, fingerprints, totals or equivalence fields", () => {
    const at = Timestamp.fromDate(new Date("2026-12-09T00:00:00Z"));
    const result = publicExchangeList("l1", { owner_id: "dietitian-a", request_fingerprint: "f", name: "Test",
      description: "Test description", food_group: null, items: [], status: "active", revision: 2,
      created_at: at, updated_at: at, archived_at: null });
    assert.deepEqual(result, { id: "l1", name: "Test", description: "Test description", food_group: null, items: [],
      status: "active", revision: 2, created_at: "2026-12-09T00:00:00.000Z", updated_at: "2026-12-09T00:00:00.000Z",
      archived_at: null });
  });
});

describe("exchange list policy", () => {
  it("is a dietitian-only permission, including for staff with extra grants", () => {
    for (const role of userRoles) {
      assert.equal(hasPermission(role, "manage_exchange_lists"), role === "dietitian");
      assert.equal(hasPermission(role, "manage_exchange_lists", true, true), role === "dietitian");
    }
  });

  it("maps every exchange list route to the dedicated permission and has no delete route", () => {
    for (const [method, path] of [["GET", "/exchange-lists"], ["HEAD", "/exchange-lists"], ["POST", "/exchange-lists"],
      ["PATCH", "/exchange-lists/l1"], ["POST", "/exchange-lists/l1/archive"], ["POST", "/exchange-lists/l1/restore"]]) {
      const access = endpointAccess(method!, path!);
      assert.equal(access?.permission, "manage_exchange_lists", `${method} ${path}`);
      assert.equal(access?.resource, "own_exchange_lists");
    }
    assert.equal(endpointAccess("DELETE", "/exchange-lists/l1"), null);
    assert.equal(endpointAccess("POST", "/exchange-lists/l1/delete"), null);
    assert.equal(endpointAccess("POST", "/exchange-lists/l1/substitute"), null);
  });

  it("audits list changes with dedicated actions", () => {
    for (const action of ["exchange_list.created", "exchange_list.updated", "exchange_list.archived",
      "exchange_list.restored"]) {
      assert((auditActions as readonly string[]).includes(action), action);
    }
  });

  it("uses the approved limits and reports not-found as 404", () => {
    assert.deepEqual({ ...exchangeListLimits }, { maxActive: 100, maxArchived: 100, minItems: 2, maxItems: 30,
      nameMaxLength: 60, descriptionMaxLength: 300, maxAmount: 10_000 });
    assert.equal(new ExchangeListError(404, "Exchange list not found.").statusCode, 404);
  });
});
