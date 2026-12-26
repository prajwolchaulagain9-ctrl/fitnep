import assert from "node:assert/strict";
import { it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";

import { AccountInputError } from "../src/account_service";
import { hasPermission } from "../src/authorization_policy";
import {
  badgeIds, comebackMissedDays, DayFacts, engagementView, EngagementState, evaluateDay, streakBadgeDays,
} from "../src/client_engagement";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { waterTotalUntil } from "../src/water_day";
import { parseWaterIntakeInput } from "../src/water_intake";
import { parseWaterTargetInput, waterTargetSettings } from "../src/water_targets";

const today = "2026-12-26";
const state = (overrides: Partial<EngagementState> = {}): EngagementState =>
  ({ today, lastTrackedDate: null, day: null, yesterdayStreak: 0, badges: {}, ...overrides });
const facts = (planned: number, recorded: number, water_ml: number,
  target: DayFacts["target"] = { target_ml: 2000, source: "default" }): DayFacts =>
  ({ meals: { planned, recorded }, water_ml, target });
const personal = { target_ml: 2500, source: "dietitian" } as const;

it("tracks a day only with every planned meal recorded and some water", () => {
  assert.equal(evaluateDay(state(), facts(4, 4, 250)).tracked, true);
  assert.equal(evaluateDay(state(), facts(4, 3, 3000)).tracked, false);
  assert.equal(evaluateDay(state(), facts(4, 4, 0)).tracked, false);
  // Without planned meals, water alone is enough, and nothing at all is not.
  assert.equal(evaluateDay(state(), facts(0, 0, 1)).tracked, true);
  assert.equal(evaluateDay(state(), facts(0, 0, 0)).tracked, false);
});

it("continues yesterday's streak and never lets an unfinished today break it", () => {
  assert.equal(evaluateDay(state({ yesterdayStreak: 4 }), facts(0, 0, 250)).streak, 5);
  const waiting = state({ yesterdayStreak: 4, lastTrackedDate: "2026-12-25" });
  const outcome = evaluateDay(waiting, facts(3, 1, 0));
  assert.equal(engagementView(waiting, [], facts(3, 1, 0), outcome).streak.current_days, 4);
  // Yesterday was missed: today starts again at one.
  assert.equal(evaluateDay(state({ lastTrackedDate: "2026-12-24" }), facts(0, 0, 250)).streak, 1);
});

it("keeps completed meals complete when the plan grows later that day, but still needs water", () => {
  const day = { tracked: true, meals_complete: true, streak: 3, previous_tracked_date: "2026-12-25" };
  const revised = state({ day, yesterdayStreak: 2, lastTrackedDate: today });
  assert.equal(evaluateDay(revised, facts(6, 3, 500)).tracked, true);
  const undone = evaluateDay(revised, facts(6, 3, 0), true);
  assert.deepEqual([undone.tracked, undone.streak, undone.lastTrackedDate], [false, 0, "2026-12-25"]);
  // Complete under the old plan never earns Meal Champion for the larger one.
  assert.deepEqual(evaluateDay(revised, facts(6, 3, 500)).awarded, []);
});

it("awards each badge by its approved rule", () => {
  const awarded = (value: EngagementState, given: DayFacts) => evaluateDay(value, given).awarded;
  // Hydration Hero: only the dietitian's target counts, never the 2 L default.
  assert.deepEqual(awarded(state(), facts(1, 0, 9000)), []);
  assert.deepEqual(awarded(state(), facts(1, 0, 2499, personal)), []);
  assert.deepEqual(awarded(state(), facts(1, 0, 2500, personal)), ["hydration_hero"]);
  // Meal Champion: every planned meal recorded; water is not needed, a day without meals never counts.
  assert.deepEqual(awarded(state(), facts(3, 3, 0)), ["meal_champion"]);
  assert.deepEqual(awarded(state(), facts(0, 0, 250)), []);
  // Consistency Star: the seventh day, not the sixth.
  assert.deepEqual(awarded(state({ yesterdayStreak: 5 }), facts(0, 0, 250)), []);
  assert.deepEqual(awarded(state({ yesterdayStreak: 6 }), facts(0, 0, 250)), ["consistency_star"]);
  // Comeback Champion: three missed days, not two, and never for a first ever day.
  assert.deepEqual(awarded(state({ lastTrackedDate: "2026-12-23" }), facts(0, 0, 250)), []);
  assert.deepEqual(awarded(state({ lastTrackedDate: "2026-12-22" }), facts(0, 0, 250)), ["comeback_champion"]);
  assert.deepEqual(awarded(state({ lastTrackedDate: "2026-12-22" }), facts(2, 1, 250)), []);
  assert.deepEqual(awarded(state(), facts(0, 0, 250)), []);
});

it("awards once, and only a same-day undo takes a badge back", () => {
  const earned = (earned_on: string) => state({ badges: { hydration_hero: { status: "earned", earned_on } } });
  assert.deepEqual(evaluateDay(earned("2026-12-01"), facts(1, 0, 2500, personal)).awarded, []);
  assert.deepEqual(evaluateDay(earned(today), facts(1, 0, 2250, personal), true).reversed, ["hydration_hero"]);
  // Still above the target, not an undo, or earned on an earlier day: kept.
  assert.deepEqual(evaluateDay(earned(today), facts(1, 0, 2600, personal), true).reversed, []);
  assert.deepEqual(evaluateDay(earned(today), facts(1, 0, 2250, personal)).reversed, []);
  assert.deepEqual(evaluateDay(earned("2026-12-25"), facts(1, 0, 0, personal), true).reversed, []);
  // Undoing water never takes back the meals badge, even when the plan grew after it was earned.
  const meals = state({ badges: { meal_champion: { status: "earned", earned_on: today } } });
  assert.deepEqual(evaluateDay(meals, facts(5, 3, 0), true).reversed, []);
  // A reversed badge can be earned again.
  const reversed = state({ badges: { hydration_hero: { status: "reversed", earned_on: today } } });
  assert.deepEqual(evaluateDay(reversed, facts(1, 0, 2500, personal)).awarded, ["hydration_hero"]);
});

it("keeps the five badges, their order and their limits", () => {
  assert.deepEqual([...badgeIds],
    ["hydration_hero", "meal_champion", "consistency_star", "comeback_champion", "workout_warrior"]);
  assert.deepEqual([streakBadgeDays, comebackMissedDays], [7, 3]);
  // The best possible day still never earns Workout Warrior.
  const best = evaluateDay(state({ yesterdayStreak: 30 }), facts(4, 4, 9000, personal));
  assert.deepEqual(best.awarded, ["hydration_hero", "meal_champion", "consistency_star"]);
  // One change can earn several badges; Comeback Champion counts across a new year.
  const newYear = (lastTrackedDate: string) =>
    evaluateDay(state({ today: "2027-01-02", lastTrackedDate }), facts(2, 2, 2500, personal)).awarded;
  assert.deepEqual(newYear("2026-12-29"), ["hydration_hero", "meal_champion", "comeback_champion"]);
  assert.deepEqual(newYear("2026-12-30"), ["hydration_hero", "meal_champion"]);
});

it("never awards an earned badge again or moves its date", () => {
  const earned_on = "2026-11-30";
  const badges = Object.fromEntries(badgeIds.map(id => [id, { status: "earned", earned_on }])) as EngagementState["badges"];
  for (const held of [state({ badges, yesterdayStreak: 13 }), state({ badges, lastTrackedDate: "2026-12-10" })]) {
    const given = facts(3, 3, 3000, personal);
    const outcome = evaluateDay(held, given);
    assert.deepEqual([outcome.awarded, outcome.reversed], [[], []]);
    for (const badge of engagementView(held, [], given, outcome).badges) {
      assert.deepEqual([badge.earned, badge.earned_on], [true, earned_on], badge.id);
    }
  }
});

it("takes back Consistency Star and Comeback Champion only when undoing leaves no water", () => {
  const cases = [
    { id: "consistency_star", yesterdayStreak: 6, previous: "2026-12-25" },
    { id: "comeback_champion", yesterdayStreak: 0, previous: "2026-12-22" },
  ] as const;
  for (const { id, yesterdayStreak, previous } of cases) {
    const held = (earned_on: string) => state({ yesterdayStreak, lastTrackedDate: today,
      day: { tracked: true, meals_complete: true, streak: yesterdayStreak + 1, previous_tracked_date: previous },
      badges: { [id]: { status: "earned", earned_on } } });
    assert.deepEqual(evaluateDay(held(today), facts(0, 0, 250), true).reversed, [], id);
    assert.deepEqual(evaluateDay(held(today), facts(0, 0, 0)).reversed, [], id);
    assert.deepEqual(evaluateDay(held("2026-12-20"), facts(0, 0, 0), true).reversed, [], id);
    const undone = evaluateDay(held(today), facts(0, 0, 0), true);
    assert.deepEqual([undone.reversed, undone.tracked, undone.lastTrackedDate], [[id], false, previous], id);
    // Water added again the same day earns it again.
    const again = state({ yesterdayStreak, lastTrackedDate: undone.lastTrackedDate, day: undone,
      badges: { [id]: { status: "reversed", earned_on: today } } });
    assert.deepEqual(evaluateDay(again, facts(0, 0, 250)).awarded, [id]);
  }
  // One undo can take back more than one badge, never the meals badge.
  const all = state({ yesterdayStreak: 6, badges: Object.fromEntries(
    ["hydration_hero", "meal_champion", "consistency_star"].map(id => [id, { status: "earned", earned_on: today }])) });
  assert.deepEqual(evaluateDay(all, facts(2, 2, 0, personal), true).reversed, ["hydration_hero", "consistency_star"]);
});

it("shows earned dates, hides reversed badges and keeps the week as it was stored", () => {
  const stored = (tracked: boolean) => ({ tracked, meals_complete: true, streak: 1, previous_tracked_date: null });
  const days = [{ date: "2026-12-24", stored: stored(true) }, { date: "2026-12-25", stored: null },
    { date: today, stored: stored(false) }];
  const held = state({ badges: { meal_champion: { status: "earned", earned_on: "2026-12-01" },
    consistency_star: { status: "reversed", earned_on: today } } });
  const given = facts(3, 1, 2500, personal);
  const view = engagementView(held, days, given, evaluateDay(held, given));
  assert.deepEqual(view.badges, [
    { id: "hydration_hero", available: true, earned: true, earned_on: today },
    { id: "meal_champion", available: true, earned: true, earned_on: "2026-12-01" },
    { id: "consistency_star", available: true, earned: false, earned_on: null },
    { id: "comeback_champion", available: true, earned: false, earned_on: null },
    { id: "workout_warrior", available: false, earned: false, earned_on: null },
  ]);
  // Yesterday was missed and today is unfinished.
  assert.deepEqual(view.streak, { current_days: 0, days: [
    { date: "2026-12-24", today: false, tracked: true }, { date: "2026-12-25", today: false, tracked: false },
    { date: today, today: true, tracked: false }] });
  // Today comes from the current figures, not from what was stored earlier.
  const done = facts(3, 3, 250);
  const finished = engagementView(held, days, done, evaluateDay(held, done)).streak;
  assert.deepEqual([finished.current_days, finished.days.at(-1)!.tracked], [1, true]);
});

it("shows goals without an unassigned workout and never rounds up to 100%", () => {
  const view = (given: DayFacts) => engagementView(state(), [], given, evaluateDay(state(), given));
  const both = view(facts(4, 2, 1999));
  assert.deepEqual([both.goals.meals.percent, both.goals.water.percent, both.goals.overall_percent], [50, 99, 74]);
  assert.deepEqual(both.goals.workout, { active: false, status: "not_assigned" });
  // Without a plan only water counts; more than the target stays at 100%.
  const noPlan = view(facts(0, 0, 5000));
  assert.deepEqual([noPlan.goals.meals.active, noPlan.goals.meals.percent, noPlan.goals.overall_percent],
    [false, null, 100]);
  assert.deepEqual(noPlan.badges.map(badge => [badge.id, badge.available, badge.earned]),
    badgeIds.map(id => [id, id !== "workout_warrior", false]));
});

it("accepts whole amounts and request IDs only", () => {
  const request_id = "request-0123456789";
  assert.deepEqual(parseWaterIntakeInput({ amount_ml: 330, request_id }), { amount_ml: 330, request_id });
  assert.deepEqual(parseWaterIntakeInput({ amount_ml: 10_000 }), { amount_ml: 10_000 });
  for (const input of [{}, { amount_ml: 0 }, { amount_ml: 10_001 }, { amount_ml: 250.5 }, { amount_ml: "250" },
    { amount_ml: -5 }, { amount_ml: 250, request_id: "short" }, { amount_ml: 250, date: "2026-02-30" },
    { amount_ml: 250, recorded_at: "2026-12-26T00:00:00Z" }, { amount_ml: 250, client_id: "other" }]) {
    assert.throws(() => parseWaterIntakeInput(input), AccountInputError, JSON.stringify(input));
  }
});

it("applies a water target from its Nepal date and labels the default", () => {
  const target = (target_ml: number, effective_from: string) =>
    ({ target_ml, effective_from, set_by: "dietitian", set_at: Timestamp.now() });
  assert.deepEqual(waterTargetSettings(undefined, today),
    { today, revision: 0, current: { target_ml: 2000, source: "default", effective_from: null }, next: null });
  const saved = { revision: 2, targets: [target(2500, "2026-12-20"), target(3000, "2026-12-27")] };
  assert.deepEqual(waterTargetSettings(saved, today).current,
    { target_ml: 2500, source: "dietitian", effective_from: "2026-12-20" });
  assert.deepEqual(waterTargetSettings(saved, today).next, { target_ml: 3000, effective_from: "2026-12-27" });
  assert.equal(waterTargetSettings(saved, "2026-12-27").current.target_ml, 3000);
  assert.equal(waterTargetSettings(saved, "2026-12-19").current.source, "default");
  for (const input of [{ target_ml: 499, revision: 0 }, { target_ml: 6001, revision: 0 },
    { target_ml: 2500.5, revision: 0 }, { target_ml: 2500 }, { target_ml: 2500, revision: 0, effective_from: today }]) {
    assert.throws(() => parseWaterTargetInput(input), AccountInputError, JSON.stringify(input));
  }
});

it("counts yesterday's water up to and including the same moment", () => {
  const entry = (recorded_at: string, amount_ml: number) =>
    ({ id: recorded_at, client_id: "client", date: "2026-12-25", amount_ml, recorded_at });
  const entries = [entry("2026-12-25T02:00:00.000Z", 250), entry("2026-12-25T04:15:00.000Z", 330),
    entry("2026-12-25T04:15:00.001Z", 500)];
  assert.equal(waterTotalUntil(entries, Date.parse("2026-12-25T04:15:00.000Z")), 580);
  assert.equal(waterTotalUntil(entries, Date.parse("2026-12-25T01:00:00.000Z")), 0);
});

it("limits tracking routes to the client and targets to dietitians", () => {
  assert.equal(endpointAccess("GET", "/clients/a/engagement")?.permission, "view_client_dashboard");
  assert.equal(endpointAccess("POST", "/clients/a/water-intake/undo")?.permission, "log_own_water_intake");
  for (const method of ["GET", "PUT"]) {
    assert.deepEqual(endpointAccess(method, "/dietitian/assigned-clients/a/water-target"),
      { permission: "manage_client_water_targets", resource: "client_water_target", recordId: "a" });
  }
  for (const role of userRoles) {
    assert.equal(hasPermission(role, "manage_client_water_targets"), role === "dietitian");
    assert.equal(hasPermission(role, "view_client_dashboard"), role === "client");
  }
});
