import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { PlanFoodItem } from "../src/food_catalogue";
import { catalogueFoodConflicts } from "../src/diet_plan_workflow";
import { dietPlanChecks } from "../src/diet_plan_conflicts";
import { ClientIntakeRecord } from "../src/client_intake_service";
import { foodCatalogueSeed } from "../src/food_catalogue_seed";
import { readFileSync } from "node:fs";

describe("Given manually added foods, when conflicts are calculated, then IDs match the Flutter editors", () => {
  // Patient safety: the app and the server must find the same allergy conflicts. The Flutter test reads the
  // same file, so neither side can change alone.
  it("Given English, Nepali and romanised food names, when conflicts are identified, then IDs match the Flutter editors", () => {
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
});
