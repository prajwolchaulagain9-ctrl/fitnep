import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  calculateDailyAdherence,
  defaultMealAdherenceScoring,
  type MealAdherenceRecord,
  type MealAdherenceScoring,
  type MealAdherenceStatus,
} from "../src/meal_adherence";

const baseTime = "2026-12-17T04:00:00.000Z";

const report = (
  mealId: string,
  adherenceStatus: MealAdherenceStatus,
  overrides: Partial<MealAdherenceRecord> = {},
): MealAdherenceRecord => ({
  client_id: "client-1",
  plan_id: "plan-1",
  plan_version: 2,
  meal_id: mealId,
  local_date: "2026-12-17",
  tracking_state: "logged",
  adherence_status: adherenceStatus,
  updated_at: baseTime,
  ...overrides,
});

const calculate = ({
  scheduledMealIds = ["meal-0", "meal-1", "meal-2", "meal-3"],
  records = [],
  legacyStatuses = {},
  scoring = defaultMealAdherenceScoring,
}: {
  scheduledMealIds?: readonly string[];
  records?: readonly MealAdherenceRecord[];
  legacyStatuses?: Readonly<Record<string, string | undefined>>;
  scoring?: MealAdherenceScoring;
} = {}) => calculateDailyAdherence({
  clientId: "client-1",
  planId: "plan-1",
  planVersion: 2,
  localDate: "2026-12-17",
  scheduledMealIds,
  records,
  legacyStatuses,
  scoring,
});

describe("daily meal adherence calculation", () => {
  it("scores all four adherence statuses with the agreed initial points", () => {
    for (const [status, expectedPoints] of [
      ["followed", 100],
      ["partly_followed", 50],
      ["replaced", 50],
      ["skipped", 0],
    ] as const) {
      const adherence = calculate({
        scheduledMealIds: ["meal-0"],
        records: [report("meal-0", status)],
      });
      assert.equal(adherence.earned_points, expectedPoints, status);
      assert.equal(adherence.eligible_points, 100, status);
      assert.equal(adherence.percentage, expectedPoints, status);
      assert.equal(adherence.reported_meals, 1, status);
      assert.equal(adherence.pending_meals, 0, status);
      assert.equal(adherence.is_complete, true, status);
    }
  });

  it("uses one configurable scoring object for both dashboards", () => {
    const scoring: MealAdherenceScoring = {
      maxPointsPerMeal: 100,
      points: { followed: 90, partly_followed: 30, replaced: 45, skipped: 5 },
    };
    const adherence = calculate({
      records: [
        report("meal-0", "followed"),
        report("meal-1", "partly_followed"),
        report("meal-2", "replaced"),
        report("meal-3", "skipped"),
      ],
      scoring,
    });
    assert.equal(adherence.earned_points, 170);
    assert.equal(adherence.eligible_points, 400);
    assert.equal(adherence.percentage, 42.5);
    assert.equal(adherence.is_complete, true);
  });

  it("calculates an in-progress day from reported meals only", () => {
    const oneReported = calculate({
      records: [report("meal-0", "followed")],
    });
    assert.equal(oneReported.reported_meals, 1);
    assert.equal(oneReported.pending_meals, 3);
    assert.equal(oneReported.earned_points, 100);
    assert.equal(oneReported.eligible_points, 100);
    assert.equal(oneReported.percentage, 100);
    assert.equal(oneReported.is_complete, false);

    const twoReported = calculate({
      records: [
        report("meal-0", "followed"),
        report("meal-1", "partly_followed"),
      ],
    });
    assert.equal(twoReported.reported_meals, 2);
    assert.equal(twoReported.pending_meals, 2);
    assert.equal(twoReported.earned_points, 150);
    assert.equal(twoReported.eligible_points, 200);
    assert.equal(twoReported.percentage, 75);
  });

  it("calculates a completed day from all scheduled meals", () => {
    const adherence = calculate({
      records: [
        report("meal-0", "followed"),
        report("meal-1", "partly_followed"),
        report("meal-2", "replaced"),
        report("meal-3", "skipped"),
      ],
    });
    assert.equal(adherence.scheduled_meals, 4);
    assert.equal(adherence.reported_meals, 4);
    assert.equal(adherence.pending_meals, 0);
    assert.equal(adherence.earned_points, 200);
    assert.equal(adherence.eligible_points, 400);
    assert.equal(adherence.percentage, 50);
    assert.equal(adherence.is_complete, true);
  });

  it("recalculates when a previously reported status changes", () => {
    const replaced = calculate({
      scheduledMealIds: ["meal-0", "meal-1"],
      records: [
        report("meal-0", "replaced", { updated_at: "2026-12-17T04:01:00.000Z" }),
        report("meal-1", "followed"),
      ],
    });
    assert.equal(replaced.percentage, 75);
    assert.equal(replaced.earned_points, 150);

    const skipped = calculate({
      scheduledMealIds: ["meal-0", "meal-1"],
      records: [
        report("meal-0", "skipped", { updated_at: "2026-12-17T04:02:00.000Z" }),
        report("meal-1", "followed"),
      ],
    });
    assert.equal(skipped.percentage, 50);
    assert.equal(skipped.earned_points, 100);
  });

  it("handles days with no scheduled meals without dividing by zero", () => {
    const adherence = calculate({ scheduledMealIds: [] });
    assert.deepEqual(adherence, {
      scheduled_meals: 0,
      reported_meals: 0,
      pending_meals: 0,
      earned_points: 0,
      eligible_points: 0,
      percentage: 0,
      is_complete: false,
    });
  });

  it("does not let duplicate records or scheduled ids inflate the score", () => {
    const adherence = calculate({
      scheduledMealIds: ["meal-0", "meal-0", "meal-1"],
      records: [
        report("meal-0", "followed"),
        report("meal-0", "replaced", { updated_at: "2026-12-17T04:01:00.000Z" }),
        report("meal-1", "partly_followed"),
        report("meal-9", "followed"),
      ],
    });
    assert.equal(adherence.scheduled_meals, 2);
    assert.equal(adherence.reported_meals, 2);
    assert.equal(adherence.earned_points, 100);
    assert.equal(adherence.eligible_points, 200);
    assert.equal(adherence.percentage, 50);
  });

  it("filters by client, plan, plan version and local date", () => {
    const adherence = calculate({
      records: [
        report("meal-0", "followed", { client_id: "other" }),
        report("meal-1", "followed", { plan_id: "other-plan" }),
        report("meal-2", "followed", { plan_version: 3 }),
        report("meal-3", "followed", { local_date: "2026-12-18" }),
      ],
    });
    assert.equal(adherence.reported_meals, 0);
    assert.equal(adherence.pending_meals, 4);
    assert.equal(adherence.percentage, 0);
  });

  it("does not score pending reports and has no photo input", () => {
    const adherence = calculate({
      scheduledMealIds: ["meal-0", "meal-1"],
      records: [
        report("meal-0", "followed", { tracking_state: "pending", adherence_status: null }),
      ],
    });
    assert.equal(adherence.reported_meals, 0);
    assert.equal(adherence.pending_meals, 2);
    assert.equal(adherence.percentage, 0);

    // The record shape has no photo field; adding one cannot change points.
    const withPhoto = {
      ...report("meal-0", "followed"),
      photo_url: "https://example.test/meal.jpg",
    };
    const scored = calculate({ scheduledMealIds: ["meal-0"], records: [withPhoto] });
    assert.equal(scored.percentage, 100);
  });

  it("uses legacy statuses only when there is no detailed record", () => {
    const adherence = calculate({
      scheduledMealIds: ["meal-0", "meal-1"],
      records: [report("meal-0", "followed")],
      legacyStatuses: { "meal-0": "skipped", "meal-1": "skipped" },
    });
    assert.equal(adherence.reported_meals, 2);
    assert.equal(adherence.earned_points, 100);
    assert.equal(adherence.percentage, 50);
  });
});
