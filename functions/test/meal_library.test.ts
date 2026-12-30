import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError } from "../src/account_service";
import { auditActions } from "../src/audit";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { containsContactDetails, createLibraryMeal, MealLibraryError, mealLibraryLimits, mealTypes,
  parseMealContent, parseMealId, parseMealLibraryQuery, publicMeal, setLibraryMealStatus,
  updateLibraryMeal } from "../src/meal_library";

// Fictional data only. Phone numbers are zero-padded and e-mail addresses use
// reserved example domains.

const meal = (overrides: Record<string, unknown> = {}) => ({
  title: "Test oats breakfast",
  meal_type: "breakfast",
  items: [{ food_id: "oatmeal-cooked-water", amount: 150 }, { food_id: "dudh-cow", amount_text: "1 cup / 250 ml" }],
  ...overrides,
});

describe("contact-detail detection", () => {
  const accepted: [string, string][] = [
    ["A1", "Oats porridge with 25 g oats and 130 ml skimmed milk"],
    ["A2", "Brown rice 120 g (cooked), dal 25 g, greens 200 g"],
    ["A3", "Target 1400-1500 kcal per day"],
    ["A4", "Drink 2.5-3 litres of fluid daily"],
    ["A5", "Walk 15-20 minutes after each meal"],
    ["A6", "Protein 25.5 g, carbs 40 g, fat 12 g"],
    ["A7", "Take at 7:30 am, again at 10:30"],
    ["A8", "Eat salad 10 min before lunch @ 12:30"],
    ["A9", "Lemon + lukewarm water + 15 g flaxseed"],
    ["A10", "Total 1,500 kcal; calcium 1200 mg; B12 500 mcg"],
    ["A11", "Choose 100/150/200 g; ratio 1:2:1"],
    ["A12", "Days 1-15, weeks 1-4, 2026 guidelines"],
    ["A13", "980 - 1000 kcal on rest days"],
    ["A14", "Use 0.5-1 tsp oil"],
    ["A15", "भात १२० ग्राम, दाल २५ ग्राम"],
    ["A16", "Call the dietitian if you feel dizzy"],
    ["A17", "Early morning lemon water"],
    ["A18", "Grilled chicken bowl (150 g)"],
    ["A19", "2 pcs (60 g flour)"],
    ["A20", "1 cup / 250 ml"],
    ["A21", "3 halves"],
    ["A22", "120-150 g cooked"],
    // Further quantity and instruction formats.
    ["Q1", "150–200 ml"],
    ["Q2", "50–60 gms"],
    ["Q3", "½ cup"],
    ["Q4", "1 bowl (approx. 200 g)"],
    ["Q5", "2 tbsp (30 ml)"],
    ["Q6", "100 g x 2 servings"],
    ["Q7", "Serve 2 (200 g)"],
    ["Q8", "Vitamin D 1000 IU, iron 18 mg"],
    ["Q9", "Call if 2-3 meals are missed"],
    ["Q10", "Repeat on days 1, 3, 5 and 7"],
    ["Q11", "Soak overnight; eat at 6.30 am"],
    ["Q12", "10:00-10:30 snack, 250 kcal"],
  ];
  const rejected: [string, string][] = [
    ["R1", "Send to test.client@example.com"],
    ["R2", "TEST.CLIENT@EXAMPLE.NP"],
    ["R3", "test.client [at] example [dot] com"],
    ["R4", "test.client at example dot np"],
    ["R5", "9800000000"],
    ["R6", "Call 980-000-0000"],
    ["R7", "98000 00000"],
    ["R8", "+977 9800000000"],
    ["R9", "+977-98-0000-0000"],
    ["R10", "977 980 000 0000"],
    ["R11", "01-4000000"],
    ["R12", "061-500000"],
    ["R13", "+44 20 0000 0000"],
    ["R14", "Phone: 4 000 000"],
    ["R15", "WhatsApp ९८००००००००"],
    ["R16", "９８００００００００"],
    ["R17", "1234567"],
    ["R18", "test@exam​ple.com"],
    ["R19", "call 9800000000"],
    // Further contact formats.
    ["C1", "Contact: 980.000.0000"],
    ["C2", "Viber 98 0000 0000"],
    ["C3", "test(at)example(dot)org"],
    ["C4", "फोन ९८०००००००० मा सम्पर्क"],
    ["C5", "+1 (555) 000-0000"],
    ["C6", "Mobile - 0 980 000 0000"],
  ];

  // Every example is checked; a failure lists all the examples that went wrong.
  const wrong = (examples: [string, string][], expected: boolean) =>
    examples.filter(([, text]) => containsContactDetails(text) !== expected).map(([label, text]) => `${label}: ${text}`);

  it("accepts quantities, times and instructions", () => {
    assert.equal(accepted.length, 34);
    assert.deepEqual(wrong(accepted, false), []);
  });
  it("rejects e-mail addresses and phone numbers in every format", () => {
    assert.equal(rejected.length, 25);
    assert.deepEqual(wrong(rejected, true), []);
  });

  it("checks meal names, notes and text quantities without echoing the detected value", () => {
    const fields: [Record<string, unknown>, string][] = [
      [meal({ title: "Call 980-000-0000" }), "meal name"],
      [meal({ note: "Send to test.client@example.com" }), "meal note"],
      [meal({ items: [{ food_id: "dal-cooked", amount: 25 }, { food_id: "bhat-cooked", amount_text: "call 9800000000" }] }),
        "quantity of food 2"],
    ];
    for (const [input, field] of fields) {
      assert.throws(() => parseMealContent(input), (error: unknown) => {
        assert(error instanceof AccountInputError);
        assert.equal(error.message, `Remove e-mail addresses and phone numbers from the ${field}.`);
        assert(!/[@0-9]/.test(error.message.replace(/food \d+/, "")));
        return true;
      });
    }
  });

  it("never checks numeric amounts or food IDs", () => {
    const parsed = parseMealContent(meal({ items: [{ food_id: "bhat-cooked", amount: 9800000000 }] }));
    assert.equal(parsed.items[0]!.amount, 9800000000);
  });
});

describe("meal content validation", () => {
  it("accepts a meal with numeric and text quantities and trims its text", () => {
    assert.deepEqual(parseMealContent(meal({ title: "  Test lunch  ", note: "  Eat slowly  ", meal_type: "lunch" })), {
      title: "Test lunch", note: "Eat slowly", meal_type: "lunch",
      items: [{ food_id: "oatmeal-cooked-water", amount: 150 }, { food_id: "dudh-cow", amount_text: "1 cup / 250 ml" }],
    });
  });

  it("stores an empty or missing note as null and allows line breaks in notes", () => {
    assert.equal(parseMealContent(meal({ note: "   " })).note, null);
    assert.equal(parseMealContent(meal({ note: null })).note, null);
    assert.equal(parseMealContent(meal()).note, null);
    assert.equal(parseMealContent(meal({ note: "Line one\nLine two" })).note, "Line one\nLine two");
  });

  it("accepts every meal type and rejects anything else", () => {
    for (const type of mealTypes) assert.equal(parseMealContent(meal({ meal_type: type })).meal_type, type);
    assert.deepEqual([...mealTypes], ["early_morning", "breakfast", "lunch", "snack", "dinner", "other"]);
    for (const type of [undefined, "", "Breakfast", "brunch", 1]) {
      assert.throws(() => parseMealContent(meal({ meal_type: type })), AccountInputError);
    }
  });

  it("enforces name, note and food limits", () => {
    const invalid = [
      meal({ title: "" }), meal({ title: "   " }), meal({ title: "x".repeat(61) }), meal({ title: 7 }),
      meal({ title: "Bad\u0007name" }), meal({ title: "Two\nlines" }),
      meal({ note: "x".repeat(201) }), meal({ note: 5 }), meal({ note: "Bad\u0000note" }),
      meal({ items: [] }), meal({ items: undefined }), meal({ items: "oats" }),
      meal({ items: Array.from({ length: 51 }, () => ({ food_id: "dal-cooked", amount: 10 })) }),
      meal({ items: [{ food_id: "dal-cooked" }] }),
      meal({ items: [{ food_id: "dal-cooked", amount: 10, amount_text: "10 g" }] }),
      meal({ items: [{ food_id: "dal-cooked", amount: 0 }] }),
      meal({ items: [{ food_id: "dal-cooked", amount_text: "x".repeat(41) }] }),
      meal({ items: [{ food_id: "dal-cooked", amount: 10, slot: { day: 1, meal: "lunch" } }] }),
      meal({ items: [{ food_id: "dal-cooked", amount: 10, name: "Forged", nutrition: {} }] }),
    ];
    for (const input of invalid) assert.throws(() => parseMealContent(input), AccountInputError, JSON.stringify(input));
    assert.equal(parseMealContent(meal({ title: "x".repeat(60), note: "y".repeat(200) })).title.length, 60);
    assert.equal(parseMealContent(meal({ items: Array.from({ length: 50 }, () => ({ food_id: "dal-cooked", amount: 10 })) }))
      .items.length, 50);
  });

  it("rejects unknown fields, including client and system fields, before touching storage", async () => {
    const actor = { uid: "dietitian-a", role: "dietitian" as const };
    const db = {} as Firestore;
    for (const key of ["client_id", "owner_id", "status", "revision", "nutrition", "plan_id"]) {
      await assert.rejects(createLibraryMeal(db, actor, { ...meal(), request_id: "r1", [key]: "x" }, "c"), AccountInputError);
    }
    await assert.rejects(updateLibraryMeal(db, actor, "m1", { ...meal(), revision: 1, request_id: "r1" }, "c"), AccountInputError);
    await assert.rejects(setLibraryMealStatus(db, actor, "m1", "archived", { revision: 1, title: "x" }, "c"), AccountInputError);
    for (const revision of [undefined, 0, -1, 1.5, "1"]) {
      await assert.rejects(setLibraryMealStatus(db, actor, "m1", "archived", { revision }, "c"), AccountInputError);
    }
    for (const requestId of [undefined, "", "has space", "x".repeat(129)]) {
      await assert.rejects(createLibraryMeal(db, actor, { ...meal(), request_id: requestId }, "c"), AccountInputError);
    }
  });

  it("validates meal IDs and list filters", () => {
    assert.equal(parseMealId("abc_DEF-123"), "abc_DEF-123");
    for (const id of ["", "a/b", "a b", "x".repeat(129), undefined]) assert.throws(() => parseMealId(id), AccountInputError);
    assert.deepEqual(parseMealLibraryQuery({}), { status: "active" });
    assert.deepEqual(parseMealLibraryQuery({ status: "archived", meal_type: "snack" }), { status: "archived", mealType: "snack" });
    for (const query of [{ status: "deleted" }, { meal_type: "brunch" }, { search: "oats" }, { status: ["active", "archived"] }]) {
      assert.throws(() => parseMealLibraryQuery(query), AccountInputError);
    }
  });

  it("returns meals without owner or retry fingerprints", () => {
    const at = Timestamp.fromDate(new Date("2026-12-08T00:00:00Z"));
    const result = publicMeal("m1", { owner_id: "dietitian-a", request_fingerprint: "f", title: "Test", note: null,
      meal_type: "other", items: [], status: "active", revision: 2, created_at: at, updated_at: at, archived_at: null });
    assert.deepEqual(result, { id: "m1", title: "Test", note: null, meal_type: "other", items: [], status: "active",
      revision: 2, created_at: "2026-12-08T00:00:00.000Z", updated_at: "2026-12-08T00:00:00.000Z", archived_at: null });
  });
});

describe("meal library policy", () => {
  it("is a dietitian-only permission, including for staff with extra grants", () => {
    for (const role of userRoles) {
      assert.equal(hasPermission(role, "manage_meal_library"), role === "dietitian");
      assert.equal(hasPermission(role, "manage_meal_library", true, true), role === "dietitian");
    }
  });

  it("maps every meal library route to the dedicated permission", () => {
    for (const [method, path] of [["GET", "/meal-library"], ["HEAD", "/meal-library"], ["POST", "/meal-library"],
      ["PATCH", "/meal-library/m1"], ["POST", "/meal-library/m1/archive"], ["POST", "/meal-library/m1/restore"]]) {
      const access = endpointAccess(method!, path!);
      assert.equal(access?.permission, "manage_meal_library", `${method} ${path}`);
      assert.equal(access?.resource, "own_meal_library");
    }
    assert.equal(endpointAccess("DELETE", "/meal-library/m1"), null);
    assert.equal(endpointAccess("POST", "/meal-library/m1/delete"), null);
  });

  it("audits library changes with dedicated actions", () => {
    for (const action of ["meal_library.created", "meal_library.updated", "meal_library.archived", "meal_library.restored"]) {
      assert((auditActions as readonly string[]).includes(action), action);
    }
  });

  it("uses the approved limits and reports not-found as 404", () => {
    assert.deepEqual({ ...mealLibraryLimits },
      { maxActive: 200, maxArchived: 200, maxItems: 50, titleMaxLength: 60, noteMaxLength: 200 });
    assert.equal(new MealLibraryError(404, "Saved meal not found.").statusCode, 404);
  });
});
