import assert from "node:assert/strict";
import { it } from "node:test";
import { Transaction } from "firebase-admin/firestore";

import { AccountInputError } from "../src/account_service";
import { AuditEventInput } from "../src/audit";
import { AuditedHealthReadService, careTeamOnlyHealthCategories, healthSharingChoices } from "../src/audited_health_reads";
import { AuthenticatedUser } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { adherenceDay, maxMealAdherenceDays, mealDueAt, parseMealAdherenceRange } from "../src/meal_adherence_summary";
import { currentAssignedTeam, PrivateRecordAccessService, PrivateRecordAuthorizationError }
  from "../src/nutrition_record_access_service";
import { defaultSharingChoices } from "../src/privacy_preferences_repository";

// 2026-12-18 10:00 in Nepal (UTC+05:45).
const now = Date.parse("2026-12-18T04:15:00Z");

it("accepts only from and to Nepal dates, in order, up to today and at most 90 days", () => {
  assert.deepEqual(parseMealAdherenceRange({ from: "2026-12-12", to: "2026-12-18" }, now),
    { from: "2026-12-12", to: "2026-12-18" });
  // One day, and exactly 90 days ending today.
  assert.deepEqual(parseMealAdherenceRange({ from: "2026-12-18", to: "2026-12-18" }, now),
    { from: "2026-12-18", to: "2026-12-18" });
  assert.deepEqual(parseMealAdherenceRange({ from: "2026-09-20", to: "2026-12-18" }, now),
    { from: "2026-09-20", to: "2026-12-18" });
  assert.equal(maxMealAdherenceDays, 90);
  // Just after midnight in Nepal (still the 17th in UTC) today is already the 18th.
  assert.deepEqual(parseMealAdherenceRange({ from: "2026-12-18", to: "2026-12-18" },
    Date.parse("2026-12-17T18:16:00Z")), { from: "2026-12-18", to: "2026-12-18" });
  assert.throws(() => parseMealAdherenceRange({ from: "2026-12-18", to: "2026-12-18" },
    Date.parse("2026-12-17T18:14:00Z")), AccountInputError);

  const invalid: Record<string, unknown>[] = [
    {}, { from: "2026-12-01" }, { to: "2026-12-01" },
    { from: "2026-02-30", to: "2026-03-01" }, { from: "2026-12-01T00:00:00Z", to: "2026-12-02" },
    { from: "2026/12/01", to: "2026-12-02" }, { from: "", to: "2026-12-02" },
    { from: ["2026-12-01", "2026-12-02"], to: "2026-12-02" }, { from: 20261201, to: "2026-12-02" },
    // Reversed, ends tomorrow, 91 days.
    { from: "2026-12-10", to: "2026-12-09" }, { from: "2026-12-18", to: "2026-12-19" },
    { from: "2026-09-19", to: "2026-12-18" },
    // Anything besides from and to.
    { from: "2026-12-01", to: "2026-12-02", client_id: "other" },
    { from: "2026-12-01", to: "2026-12-02", limit: "5" },
  ];
  for (const query of invalid) {
    assert.throws(() => parseMealAdherenceRange(query, now), AccountInputError, JSON.stringify(query));
  }
});

// Plain past-day meals without times: every planned meal counts.
const untimed = (...keys: string[]) => keys.map(key => ({ key, time: null }));
const pastDay = "2026-12-10";
const nepalAt = (date: string, time: string) => Date.parse(`${date}T${time}:00Z`) - (5 * 60 + 45) * 60_000;

it("counts logged, skipped and not-recorded meals on past days against every planned meal", () => {
  const meals = untimed("meal-0", "meal-1", "meal-2", "meal-3");
  assert.deepEqual(adherenceDay(pastDay, now, meals,
    { "meal-0": "logged", "meal-1": "skipped", "meal-2": "logged" }), {
    date: pastDay, has_plan: true, in_progress: false, planned: 4, logged: 2, skipped: 1,
    not_recorded: 1, upcoming: 0, adherence_percent: 50,
  });
  // Skipped counts against adherence; not recorded does too, but is reported apart.
  assert.equal(adherenceDay(pastDay, now, meals, { "meal-0": "skipped" }).adherence_percent, 0);
  assert.equal(adherenceDay(pastDay, now, untimed("meal-0", "meal-1", "meal-2"),
    { "meal-0": "logged" }).adherence_percent, 33);
  assert.equal(adherenceDay(pastDay, now, meals,
    Object.fromEntries(meals.map(meal => [meal.key, "logged"]))).adherence_percent, 100);
  // Past days ignore meal times entirely, even late-evening ones.
  assert.deepEqual(adherenceDay("2026-12-17", now, [{ key: "meal-0", time: "23:59" }]), {
    date: "2026-12-17", has_plan: true, in_progress: false, planned: 1, logged: 0, skipped: 0,
    not_recorded: 1, upcoming: 0, adherence_percent: 0,
  });
  // Statuses for meals no longer on the day, and unknown values, are ignored.
  assert.deepEqual(adherenceDay(pastDay, now, untimed("meal-0"), { "meal-0": "eaten", "meal-5": "logged" }), {
    date: pastDay, has_plan: true, in_progress: false, planned: 1, logged: 0, skipped: 0,
    not_recorded: 1, upcoming: 0, adherence_percent: 0,
  });
});

it("counts today's meals only once due or recorded, by Nepal time", () => {
  const today = "2026-12-18";
  const meals = [{ key: "meal-0", time: "07:30" }, { key: "meal-1", time: "12:30" }, { key: "meal-2", time: "19:00" }];
  const at = (time: string, statuses: Record<string, string> = {}) =>
    adherenceDay(today, nepalAt(today, time), meals, statuses);
  const counts = (day: ReturnType<typeof adherenceDay>) =>
    [day.logged, day.skipped, day.not_recorded, day.upcoming, day.adherence_percent];
  // 10:00 with breakfast logged: 100% so far, two upcoming.
  assert.deepEqual(at("10:00", { "meal-0": "logged" }), {
    date: today, has_plan: true, in_progress: true, planned: 3, logged: 1, skipped: 0,
    not_recorded: 0, upcoming: 2, adherence_percent: 100,
  });
  // 13:00 with lunch unrecorded: 50%. 21:00 with dinner skipped: 33%.
  assert.deepEqual(counts(at("13:00", { "meal-0": "logged" })), [1, 0, 1, 1, 50]);
  assert.deepEqual(counts(at("21:00", { "meal-0": "logged", "meal-2": "skipped" })), [1, 1, 1, 0, 33]);
  // A meal is due at its minute exactly, not a minute before.
  assert.deepEqual(counts(at("12:29", { "meal-0": "logged" })), [1, 0, 0, 2, 100]);
  assert.deepEqual(counts(at("12:30", { "meal-0": "logged" })), [1, 0, 1, 1, 50]);
  // Nothing due or recorded yet: null, not 0%.
  assert.deepEqual(counts(at("07:00")), [0, 0, 0, 3, null]);
  assert.deepEqual(counts(at("00:00")), [0, 0, 0, 3, null]);
  // Early logging and skipping count at once.
  assert.deepEqual(counts(at("07:00", { "meal-2": "logged" })), [1, 0, 0, 2, 100]);
  assert.deepEqual(counts(at("07:00", { "meal-1": "skipped" })), [0, 1, 0, 2, 0]);
  // 23:59 is still today in Nepal (18:14 UTC); every meal is due.
  assert.deepEqual(counts(at("23:59")), [0, 0, 3, 0, 0]);
  // Meals without a time stay upcoming all day unless recorded.
  const untimedToday = untimed("meal-0", "meal-1");
  assert.deepEqual(counts(adherenceDay(today, nepalAt(today, "23:59"), untimedToday)), [0, 0, 0, 2, null]);
  assert.deepEqual(counts(adherenceDay(today, nepalAt(today, "23:59"), untimedToday, { "meal-1": "skipped" })),
    [0, 1, 0, 1, 0]);
});

it("decides today from Nepal time, not the device or UTC date", () => {
  const meals = [{ key: "meal-0", time: "00:10" }];
  // 18:20 UTC on the 17th is 00:05 on the 18th in Nepal: today, meal not due yet.
  const justAfterMidnight = adherenceDay("2026-12-18", Date.parse("2026-12-17T18:20:00Z"), meals);
  assert.equal(justAfterMidnight.in_progress, true);
  assert.deepEqual([justAfterMidnight.upcoming, justAfterMidnight.adherence_percent], [1, null]);
  // The same instant, the 17th is a past day: its meal counts as not recorded.
  const yesterday = adherenceDay("2026-12-17", Date.parse("2026-12-17T18:20:00Z"), meals);
  assert.deepEqual([yesterday.in_progress, yesterday.not_recorded, yesterday.upcoming, yesterday.adherence_percent],
    [false, 1, 0, 0]);
  assert.equal(mealDueAt("2026-12-18", "00:10"), Date.parse("2026-12-17T18:25:00Z"));
});

it("marks days without planned meals", () => {
  const empty = { has_plan: false, planned: 0, logged: 0, skipped: 0, not_recorded: 0, upcoming: 0,
    adherence_percent: null };
  assert.deepEqual(adherenceDay(pastDay, now, null), { date: pastDay, in_progress: false, ...empty });
  assert.deepEqual(adherenceDay(pastDay, now, [], { "meal-0": "logged" }), { date: pastDay, in_progress: false, ...empty });
  assert.deepEqual(adherenceDay("2026-12-18", now, null), { date: "2026-12-18", in_progress: true, ...empty });
});

it("returns counts only, never meal content", () => {
  const day = adherenceDay(pastDay, now, [{ key: "meal-0", time: "07:30" }], { "meal-0": "logged" });
  assert.deepEqual(Object.keys(day).sort(), ["adherence_percent", "date", "has_plan", "in_progress", "logged",
    "not_recorded", "planned", "skipped", "upcoming"]);
});

it("lets the client, assigned dietitian and assigned staff read adherence while weight history is limited to the client and dietitian, never admins", async () => {
  const client: AuthenticatedUser = { uid: "client-a", role: "client" };
  const otherClient: AuthenticatedUser = { uid: "client-b", role: "client" };
  const dietitian: AuthenticatedUser = { uid: "dietitian-1", role: "dietitian" };
  const staff: AuthenticatedUser = { uid: "staff-1", role: "staff" };
  const admin: AuthenticatedUser = { uid: "admin-1", role: "admin" };
  const state = { assignment: { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] } as
    Record<string, unknown>, accepted: true, shared: true };
  const access = new PrivateRecordAccessService({
    async getCurrentTeam() { return currentAssignedTeam(state.assignment); },
  }, {
    async getForClient() { return { ...defaultSharingChoices, shareNutritionRecords: state.shared, shareMealAdherence: state.shared, mealAdherenceExcludedMemberIds: [], updatedAt: null }; },
  }, { async hasCurrentAcceptance() { return state.accepted; } });
  const events: AuditEventInput[] = [];
  const reader = new AuditedHealthReadService(access, {
    appendInTransaction(_transaction, event) { events.push(event); return "audit-id"; },
  });
  const read = async (actor: AuthenticatedUser, category: "meal-adherence-summary" | "weight-history" = "meal-adherence-summary") => {
    let loaded = false;
    const result = reader.read({} as Transaction, actor, { clientId: client.uid, category },
      "request-1", async () => { loaded = true; return { data: "counts", recordIds: ["plan-1"] }; });
    return { result, wasLoaded: () => loaded };
  };
  assert.equal(healthSharingChoices["meal-adherence-summary"], "shareMealAdherence");
  assert.deepEqual([...careTeamOnlyHealthCategories],
    ["meal-adherence-summary", "weight-history", "activity-days", "activity-data"]);
  assert.equal(healthSharingChoices["weight-history"], "shareNutritionRecords");
  for (const actor of [client, dietitian, staff]) assert.equal(await (await read(actor)).result, "counts");
  assert.deepEqual(events.map(event => [event.action, event.targetId, event.recordIds]),
    Array(3).fill(["health.read", "client-a/meal-adherence-summary", ["plan-1"]]));
  // Admins are refused before anything is read, even on the care team with sharing on.
  for (const actor of [admin, otherClient]) {
    const attempt = await read(actor);
    await assert.rejects(attempt.result, PrivateRecordAuthorizationError);
    assert.equal(attempt.wasLoaded(), false);
  }
  // Sharing off, no current privacy acceptance, or no current assignment: only the client still reads.
  for (const change of [() => { state.shared = false; }, () => { state.accepted = false; },
    () => { state.assignment = { ...state.assignment, active: false }; }]) {
    change();
    assert.equal(await (await read(client)).result, "counts");
    for (const actor of [dietitian, staff]) await assert.rejects((await read(actor)).result, PrivateRecordAuthorizationError);
    Object.assign(state, { shared: true, accepted: true,
      assignment: { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] } });
  }
  assert.equal(events.length, 6);
  // Weight history (the progress chart) follows the same rule: never admins, even on the team.
  for (const actor of [client, dietitian]) assert.equal(await (await read(actor, "weight-history")).result, "counts");
  await assert.rejects((await read(staff, "weight-history")).result, PrivateRecordAuthorizationError);
  const adminWeight = await read(admin, "weight-history");
  await assert.rejects(adminWeight.result, PrivateRecordAuthorizationError);
  assert.equal(adminWeight.wasLoaded(), false);
  state.shared = false;
  for (const actor of [dietitian, staff]) {
    await assert.rejects((await read(actor, "weight-history")).result, PrivateRecordAuthorizationError);
  }
  assert.equal(await (await read(client, "weight-history")).result, "counts");
  assert.equal(events.length, 9);
  assert.deepEqual(events.slice(6).map(event => event.targetId), Array(3).fill("client-a/weight-history"));
  // The route needs view_client_records, which the service then narrows.
  assert.deepEqual(endpointAccess("GET", "/clients/client-a/meal-adherence"),
    { permission: "view_client_records", resource: "private_client_records", recordId: "client-a" });
});
