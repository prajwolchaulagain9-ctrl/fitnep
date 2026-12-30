import assert from "node:assert/strict";
import { it } from "node:test";

import { AccountInputError } from "../src/account_service";
import { activityDayView, applyActivityReading, isDeletedReading, nepalDayStart, parseActivityRange,
  parseActivityUpload, StoredActivityDay } from "../src/activity_days";
import { careTeamOnlyHealthCategories, healthSharingChoices } from "../src/audited_health_reads";
import { hasPermission } from "../src/authorization_policy";
import { userRoles } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { nepalCalendarDate } from "../src/nepal_time";
import { hasValidPrivacyAcceptance, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { Timestamp } from "firebase-admin/firestore";

const dayMillis = 86_400_000;
const now = Date.parse("2026-12-29T06:00:00Z"); // 11:45 on 29 December in Nepal.
const phone = "phone-aaaa";
const day = (date: string, steps: unknown, observed_at: unknown = "2026-12-29T05:00:00Z") => ({ date, steps, observed_at });
const upload = (...days: unknown[]) => parseActivityUpload({ installation_id: phone, days }, now);
const refuses = (run: () => unknown, message?: RegExp) => assert.throws(run, (error: unknown) =>
  error instanceof AccountInputError && (!message || message.test(error.message)));

it("accepts whole daily totals, a real zero included", () => {
  assert.deepEqual(upload(day("2026-12-28", 0), day("2026-12-29", 200_000, "2026-12-29T10:45:00.123456+05:45")), {
    installationId: phone, days: [
      { date: "2026-12-28", steps: 0, observedAt: Date.parse("2026-12-29T05:00:00Z") },
      { date: "2026-12-29", steps: 200_000, observedAt: Date.parse("2026-12-29T05:00:00.123Z") },
    ] });
  assert(Object.is(upload(JSON.parse('{"date":"2026-12-29","steps":-0,"observed_at":"2026-12-29T05:00:00Z"}'))
    .days[0]!.steps, 0));
});

it("refuses invalid steps, dates and times", () => {
  for (const steps of [undefined, null, -1, 1.5, 200_001, NaN, Infinity, "7420", true]) {
    refuses(() => upload(day("2026-12-29", steps)), /whole number/);
  }
  for (const date of [undefined, 20261229, "", "2026-12-9", "2026-02-30", "29-12-2026", "2026-12-29T00:00:00Z"]) {
    refuses(() => upload(day(date as string, 1)), /valid dates/);
  }
  for (const time of [undefined, 1, "", "yesterday", "2026-12-29", "2026-12-29T05:00:00", "2026-12-29T25:00:00Z",
    "2026-02-30T05:00:00Z", "Tue, 29 Dec 2026 05:00:00 GMT"]) {
    refuses(() => upload(day("2026-12-29", 1, time === undefined ? null : time)), /ISO time/);
  }
  refuses(() => upload(day("2026-12-30", 1)), /after today/);
  assert.equal(upload(day("2026-11-29", 1)).days.length, 1);
  refuses(() => upload(day("2026-11-28", 1)), /last 30 days/);
  assert.equal(upload(day("2026-12-29", 1, "2026-12-29T06:05:00Z")).days.length, 1);
  refuses(() => upload(day("2026-12-29", 1, "2026-12-29T06:05:00.001Z")), /date and time on your phone/);
});

it("limits a request to 31 different days and known fields", () => {
  const dates = Array.from({ length: 31 }, (_, index) => nepalCalendarDate(now - index * dayMillis));
  assert.equal(upload(...dates.map(date => day(date, 1))).days.length, 31);
  refuses(() => upload(...dates.map(date => day(date, 1)), day("2026-12-29", 1)), /1 to 31 days/);
  refuses(() => upload(), /1 to 31 days/);
  refuses(() => upload(day("2026-12-29", 1), day("2026-12-29", 2)), /only once/);
  // One bad day refuses them all.
  refuses(() => upload(day("2026-12-28", 1), day("2026-12-29", -1)));
  for (const bad of [null, "2026-12-29", ["2026-12-29", 1]]) refuses(() => upload(bad));
  for (const extra of [{ source: "MOCK_FIXTURE" }, { is_mock: true }, { active_minutes: 5 }, { client_id: "b" }]) {
    refuses(() => upload({ ...day("2026-12-29", 1), ...extra }), /Only date, steps and observed_at/);
  }
  refuses(() => parseActivityUpload({ installation_id: phone, days: [day("2026-12-29", 1)], client_id: "b" }, now));
  for (const installation_id of [undefined, 1, "", "short", "__proto__", "__name__x", "has.dots.in", "a".repeat(65)]) {
    refuses(() => parseActivityUpload({ installation_id, days: [day("2026-12-29", 1)] }, now), /installation ID/);
  }
});

it("starts and ends a day at midnight in Nepal", () => {
  for (const date of ["2026-01-01", "2026-03-29", "2026-10-25", "2027-01-01"]) {
    assert.equal(nepalCalendarDate(nepalDayStart(date)), date);
    assert.notEqual(nepalCalendarDate(nepalDayStart(date) - 1), date);
  }
  const midnight = Date.parse("2026-12-28T18:15:00Z");
  assert.equal(nepalDayStart("2026-12-29"), midnight);
  const at = (instant: number, date: string, observed: number) =>
    () => parseActivityUpload({ installation_id: phone, days: [day(date, 1, new Date(observed).toISOString())] }, instant);
  // Just before midnight the 29th is still the future; at midnight it is today.
  refuses(at(midnight - 1, "2026-12-29", midnight - 1), /after today/);
  assert.equal(at(midnight, "2026-12-29", midnight)().days.length, 1);
  refuses(at(midnight, "2026-12-29", midnight - 1), /before their day begins/);
});

it("keeps the newest reading of one installation, corrections included", () => {
  const first = applyActivityReading(null, phone, { steps: 5000, observedAt: 100 });
  assert.equal(first.status, "saved");
  assert.deepEqual([first.day!.steps, first.day!.revision], [5000, 1]);
  const apply = (steps: number, observedAt: number, from = first.day) =>
    applyActivityReading(from, phone, { steps, observedAt });

  for (const [steps, observedAt, status] of [[5000, 100, "unchanged"], [4000, 100, "unchanged"],
    [9000, 99, "ignored_older"], [1000, 1, "ignored_older"]] as const) {
    const result = apply(steps, observedAt);
    assert.equal(result.status, status);
    assert.equal(result.day, first.day);
  }
  assert.deepEqual([apply(6000, 100).status, apply(6000, 100).day!.steps], ["saved", 6000]);
  assert.deepEqual([apply(8000, 200).status, apply(8000, 200).day!.steps], ["saved", 8000]);
  assert.deepEqual([apply(4500, 200).status, apply(4500, 200).day!.steps], ["saved", 4500]);
  // The old higher number cannot come back after its correction.
  assert.equal(apply(5000, 150, apply(4500, 200).day).day!.steps, 4500);
  // The same total read later still counts: it can complete the day.
  assert.deepEqual([apply(5000, 300).status, apply(5000, 300).day!.observedAt], ["saved", 300]);
});

it("takes the higher of several installations and never their sum, in any order", () => {
  const readings = [["phone-aaaa", 5000, 100], ["phone-bbbb", 7000, 90], ["phone-aaaa", 6000, 200],
    ["phone-bbbb", 6500, 210], ["phone-cccc", 0, 500]] as const;
  const orders = (items: readonly (typeof readings)[number][]): (typeof readings)[number][][] => items.length < 2
    ? [[...items]] : items.flatMap((item, index) =>
      orders([...items.slice(0, index), ...items.slice(index + 1)]).map(rest => [item, ...rest]));
  for (const order of orders(readings)) {
    const total = order.reduce<StoredActivityDay | null>((saved, [id, steps, observedAt]) =>
      applyActivityReading(saved, id, { steps, observedAt }).day, null);
    assert.deepEqual([total!.steps, total!.observedAt, total!.readings.size], [6500, 210, 3]);
  }
});

it("holds at most five installations a day without blocking the known ones", () => {
  let saved: StoredActivityDay | null = null;
  for (let index = 0; index < 5; index++) {
    saved = applyActivityReading(saved, `phone-${index}`, { steps: 100, observedAt: 1 }).day;
  }
  const sixth = applyActivityReading(saved, "phone-6", { steps: 9000, observedAt: 9 });
  assert.deepEqual([sixth.status, sixth.day], ["ignored_limit", saved]);
  assert.equal(applyActivityReading(saved, "phone-0", { steps: 300, observedAt: 2 }).day!.steps, 300);
});

it("tells missing, zero, partial, finished and running days apart", () => {
  const ends = nepalDayStart("2026-12-29");
  const view = (date: string, steps: number, observedAt: number) =>
    activityDayView(date, { steps, observedAt }, "2026-12-29");
  assert.deepEqual(activityDayView("2026-12-28", null, "2026-12-29"),
    { date: "2026-12-28", steps: null, in_progress: false, complete: false });
  assert.deepEqual(view("2026-12-28", 0, ends), { date: "2026-12-28", steps: 0, in_progress: false, complete: true });
  assert.equal(view("2026-12-28", 7000, ends - 1).complete, false);
  assert.deepEqual(view("2026-12-29", 10, ends + 5),
    { date: "2026-12-29", steps: 10, in_progress: true, complete: false });
  // A fast phone clock cannot complete a day that is still running.
  assert.equal(view("2026-12-29", 10, ends + dayMillis + 1).complete, false);
});

it("keeps a deleted history deleted", () => {
  const deletedAt = Date.parse("2026-12-29T06:00:00Z");
  assert.equal(isDeletedReading("2026-12-28", deletedAt + 1, null), false);
  assert.equal(isDeletedReading("2026-12-28", deletedAt + dayMillis, deletedAt), true);
  assert.equal(isDeletedReading("2026-12-29", deletedAt, deletedAt), true);
  assert.equal(isDeletedReading("2026-12-29", deletedAt + 1, deletedAt), false);
  assert.equal(isDeletedReading("2026-12-30", deletedAt + dayMillis, deletedAt), false);
});

it("reads 1 to 90 days up to today", () => {
  assert.deepEqual(parseActivityRange({ from: "2026-12-29", to: "2026-12-29" }, now),
    { from: "2026-12-29", to: "2026-12-29" });
  assert.equal(parseActivityRange({ from: "2026-10-01", to: "2026-12-29" }, now).from, "2026-10-01");
  refuses(() => parseActivityRange({ from: "2026-09-30", to: "2026-12-29" }, now), /90 days/);
  refuses(() => parseActivityRange({ from: "2026-12-29", to: "2026-12-30" }, now), /after today/);
  refuses(() => parseActivityRange({ from: "2026-12-29", to: "2026-12-28" }, now), /on or before/);
  for (const query of [{}, { from: "2026-12-29" }, { from: ["2026-12-29"], to: "2026-12-29" },
    { from: "2026-12-29", to: "2026-12-29", client: "b" }]) refuses(() => parseActivityRange(query, now));
});

it("opens writing and deleting to clients only, and never reading to admins", () => {
  for (const method of ["GET", "PUT", "DELETE"]) {
    const access = endpointAccess(method, "/clients/a/activity-days")!;
    assert.equal(access.recordId, "a");
    if (method !== "GET") {
      for (const role of userRoles) assert.equal(hasPermission(role, access.permission), role === "client");
    }
  }
  assert.equal(endpointAccess("POST", "/clients/a/activity-days"), null);
  assert.equal(healthSharingChoices["activity-days"], "shareActivityData");
  for (const category of ["activity-days", "activity-data"] as const) {
    assert(careTeamOnlyHealthCategories.has(category));
  }
});

it("needs acceptance of policy version 3", () => {
  assert.equal(privacyPolicyVersion, "3");
  const accepted = { accepted_at: Timestamp.now(), guardian_consent_confirmed: false };
  assert.equal(hasValidPrivacyAcceptance({ ...accepted, policy_version: "3" }), true);
  for (const policy_version of ["1", "2", 3, undefined]) {
    assert.equal(hasValidPrivacyAcceptance({ ...accepted, policy_version }), false);
  }
});
