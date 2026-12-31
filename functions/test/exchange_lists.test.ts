import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { foodAlternatives, savedAlternativeFilter } from "../src/food_alternatives";
import { catalogueFoodById } from "../src/food_catalogue";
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

  const saved = { client_id: "client", status: "submitted", allergies: [],
    restrictions: { dietary_restrictions: "None" } };
  const check = (id: string, data: Record<string, unknown> | undefined) =>
    savedAlternativeFilter("client", data)(catalogueFoodById(id)!);

  it("requires usable persisted declarations and accepts explicit none and legacy records", () => {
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

  it("screens catalogue allergens by identity and keeps specific allergens distinct", () => {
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

  it("combines diet markers and exclusions without enforcing ordinary preferences and dislikes", () => {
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

  it("blocks a custom paneer declaration for a recorded milk allergy", () => {
    const custom = { ...catalogueFoodById("bhat-cooked")!, id: "custom-" + "a".repeat(64),
      name: "Snack", is_custom: true, allergen_tags: ["paneer"] };
    const screen = savedAlternativeFilter("client", { ...saved, allergies: ["milk"] });
    assert.equal(screen(custom), "restrictions-conflict");
  });

  it("screens declared single-ingredient catalogue aliases without merging allergen identities", () => {
    const custom = { ...catalogueFoodById("bhat-cooked")!, id: "custom-" + "a".repeat(64),
      name: "Snack", is_custom: true };
    const screen = (allergy: string, tag: string) =>
      savedAlternativeFilter("client", { ...saved, allergies: [allergy] })({ ...custom, allergen_tags: [tag] });

    for (const [tag, conflict, compatible] of [
      ["  PANIR  ", "milk", "soy"], ["पनीर", "milk", "soy"], ["मोही", "milk", "egg"],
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

  it("requires information for unresolved tags and preserves explicit empty declarations", () => {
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

  it("uses custom food declarations without borrowing tags from a same-named catalogue food", () => {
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
