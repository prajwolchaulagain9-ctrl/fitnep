import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { FieldValue, Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createFitnepDependencies } from "../src/api_factory";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate } from "../src/nepal_time";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

// Staff attendance (US56 Task 3A) with real Firebase emulators. Fictional
// accounts only. The server's clock cannot be moved, so tests that need time to
// pass write shifts at chosen times, or move a record's stored times back.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const minute = 60_000, hour = 3_600_000;

(authHost && firestoreHost ? describe : describe.skip)("Staff attendance with real Firebase emulators", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";
  const users = { admin: "admin", "admin-b": "admin", "staff-a": "staff", "staff-b": "staff",
    dietitian: "dietitian", client: "client" } as const;

  const signIn = async (uid: string) => {
    const signedIn = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }),
    });
    assert(signedIn.ok);
    tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
  };

  before(() => {
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(authHost!));
    assert(/^(localhost|127\.0\.0\.1):\d+$/.test(firestoreHost!));
    app = initializeApp({ projectId: "demo-fitnep" }, "staff-attendance");
    auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });

  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" });
    assert(reset.ok);
    await resetFirestoreEmulator(firestoreHost!);
    await Promise.all(Object.entries(users).map(async ([uid, role]) => {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, displayName: `Test ${uid}`, password,
        emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      await signIn(uid);
    }));
  });
  after(() => deleteApp(app));

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const today = () => nepalCalendarDate(Date.now());
  const inDays = (days: number) => nepalCalendarDate(Date.now() + days * 86_400_000);
  const range = { from: inDays(-2), to: inDays(7) };

  /**
   * A scheduled shift written directly, starting `offset` from now. It holds no
   * schedule slot (slots use the official times), so it never blocks other tests.
   */
  const putShift = async (id: string, staffId: string, offset: number, length = hour, status = "scheduled") => {
    const startsAt = Date.now() + offset;
    const date = nepalCalendarDate(startsAt);
    await db.doc(`staff_shifts/${id}`).set({ staff_id: staffId, date, shift_type: "morning",
      starts_at: Timestamp.fromMillis(startsAt), ends_at: Timestamp.fromMillis(startsAt + length), status,
      revision: 1, second_shift: false });
    return id;
  };
  /** Moves a record's stored times, as if the shift had happened earlier. */
  const moveRecord = async (id: string, times: { start: number; end: number; checkIn: number }) =>
    db.doc(`staff_attendance/${id}`).update({ scheduled_starts_at: Timestamp.fromMillis(times.start),
      scheduled_ends_at: Timestamp.fromMillis(times.end), check_in_at: Timestamp.fromMillis(times.checkIn) });

  const checkIn = (content: Record<string, unknown>, uid = "staff-a") =>
    request(api).post("/staff/attendance/check-in").set(bearer(uid)).send(content);
  const checkOut = (id: string, uid = "staff-a") =>
    request(api).post(`/staff/attendance/${id}/check-out`).set(bearer(uid)).send({});
  const resolve = (id: string, content: Record<string, unknown>, uid = "admin") =>
    request(api).post(`/admin/staff-attendance/${id}/resolve-checkout`).set(bearer(uid)).send(content);
  const decide = (id: string, content: Record<string, unknown>, uid = "admin") =>
    request(api).post(`/admin/staff-attendance/${id}/extra-hours`).set(bearer(uid)).send(content);
  const createException = (requestId: string, content: Record<string, unknown>, uid = "admin") =>
    request(api).post("/admin/attendance-exceptions").set(bearer(uid)).send({ request_id: requestId, ...content });
  const own = async (uid = "staff-a") =>
    (await request(api).get("/staff/attendance").set(bearer(uid)).query(range).expect(200)).body.data;
  const stored = async (id: string) => (await db.doc(`staff_attendance/${id}`).get()).data()!;
  const history = async (id: string) => (await db.collection(`staff_attendance/${id}/history`).orderBy("revision")
    .get()).docs.map(doc => doc.data());
  const events = async () => (await db.collection("audit_events").where("target_type", "in",
    ["staff_attendance", "attendance_exception"]).get()).docs.map(doc => doc.data());
  const near = (actual: number, expected: number, tolerance = 5) =>
    assert(Math.abs(actual - expected) <= tolerance, `${actual} is not about ${expected}`);

  it("records an early check-in and a check-out by the server's clock, once each", async () => {
    await putShift("s1", "staff-a", 20 * minute);
    const before = Date.now();
    const [first, repeat] = await Promise.all([checkIn({ shift_id: "s1" }), checkIn({ shift_id: "s1" })]);
    assert.equal(first.status, 200);
    assert.equal(repeat.status, 200);
    const record = first.body.data.attendance;
    assert.equal(record.id, "shift_s1");
    assert.equal(repeat.body.data.attendance.check_in_at, record.check_in_at);
    assert.equal(record.kind, "shift");
    assert.equal(record.arrival, "early");
    assert.equal(record.state, "checked_in");
    assert.equal(record.can_check_out, true);
    near(record.early_seconds, 20 * 60);
    assert.equal(record.actual_seconds, null);
    assert(Math.abs(Date.parse(record.check_in_at) - before) < 10_000);
    assert((await stored("shift_s1")).check_in_at instanceof Timestamp);
    assert.equal((await db.doc("staff_attendance_open/staff-a").get()).get("attendance_id"), "shift_s1");
    // A device time sent with the request is refused, never used.
    assert.equal((await checkIn({ shift_id: "s1", check_in_at: "2020-01-01T00:00:00Z" }).expect(400)).status, 400);

    const closed = (await checkOut("shift_s1").expect(200)).body.data.attendance;
    assert.equal(closed.state, "checked_out");
    assert.equal(closed.check_out_source, "staff");
    assert.equal(closed.extra_seconds, 0);
    assert.equal(closed.extra_hours.status, "none");
    assert.equal(closed.early_seconds, closed.actual_seconds);
    // A retried check-out returns the same record.
    assert.equal((await checkOut("shift_s1").expect(200)).body.data.attendance.check_out_at, closed.check_out_at);
    assert.equal((await db.doc("staff_attendance_open/staff-a").get()).exists, false);
    // Checking in again after checking out is refused.
    assert.equal((await checkIn({ shift_id: "s1" }).expect(409)).body.code, "attendance-closed");

    assert.deepEqual((await history("shift_s1")).map(entry => [entry.revision, entry.action, entry.actor_id]),
      [[1, "checked_in", "staff-a"], [2, "checked_out", "staff-a"]]);
    assert.deepEqual((await events()).map(event => [event.action, event.revision, event.record_ids, event.status])
      .sort((a, b) => a[1] - b[1]), [
      ["attendance.checked_in", 1, ["staff-a"], "early"],
      ["attendance.checked_out", 2, ["staff-a"], undefined],
    ]);
  });

  it("is on time through ten minutes after the start, then late, and every second after the end waits for approval", async () => {
    await putShift("on-time", "staff-a", -9 * minute);
    assert.equal((await checkIn({ shift_id: "on-time" }).expect(200)).body.data.attendance.arrival, "on_time");
    await checkOut("shift_on-time").expect(200);

    await putShift("late", "staff-a", -15 * minute);
    const late = (await checkIn({ shift_id: "late" }).expect(200)).body.data.attendance;
    assert.equal(late.arrival, "late");
    near(late.late_seconds, 15 * 60);
    // As if the shift had ended 20 minutes ago, after a check-in 15 minutes late.
    const now = Date.now();
    await moveRecord("shift_late", { start: now - 45 * minute, end: now - 20 * minute, checkIn: now - 30 * minute });
    const closed = (await checkOut("shift_late").expect(200)).body.data.attendance;
    near(closed.extra_seconds, 20 * 60);
    assert.deepEqual(closed.extra_hours, { status: "pending", seconds: closed.extra_seconds, decided_at: null,
      staff_reason: null });
    assert.equal(closed.early_seconds + closed.within_shift_seconds + closed.extra_seconds, closed.actual_seconds);

    // The admin decides on the whole amount, once, from the current record.
    assert.equal((await decide("shift_late", { revision: 1, decision: "approve" }).expect(409)).body.code,
      "attendance-changed");
    await decide("shift_late", { revision: 2, decision: "reject" }).expect(400);
    await decide("shift_late", { revision: 2, decision: "approve", seconds: 60 }).expect(400);
    const approved = (await decide("shift_late", { revision: 2, decision: "approve" }).expect(200)).body.data.attendance;
    assert.equal(approved.extra_hours.status, "approved");
    assert.equal(approved.extra_hours.seconds, closed.extra_seconds);
    assert.equal(approved.extra_hours.decided_by_id, "admin");
    assert.equal((await decide("shift_late", { revision: 3, decision: "reject", staff_reason: "No" }).expect(409)).body.code,
      "extra-hours-not-pending");
    assert.equal((await events()).filter(event => event.action === "attendance.extra_hours_approved").length, 1);
  });

  it("opens check-in 30 minutes before the start and closes it at the end", async () => {
    await putShift("too-early", "staff-a", 31 * minute);
    assert.equal((await checkIn({ shift_id: "too-early" }).expect(409)).body.code, "check-in-not-open");
    await putShift("over", "staff-a", -2 * hour, hour);
    assert.equal((await checkIn({ shift_id: "over" }).expect(409)).body.code, "check-in-closed");
    await putShift("removed", "staff-a", 0, hour, "cancelled");
    assert.equal((await checkIn({ shift_id: "removed" }).expect(409)).body.code, "shift-cancelled");
    // Another person's shift, or none at all, is simply not found.
    await putShift("theirs", "staff-b", 0);
    assert.equal((await checkIn({ shift_id: "theirs" }).expect(404)).body.code, "shift-not-found");
    assert.equal((await checkIn({ shift_id: "missing" }).expect(404)).body.code, "shift-not-found");
    await checkIn({}).expect(400);
    await checkIn({ shift_id: "theirs", exception_id: "x" }).expect(400);
    assert.equal((await db.collection("staff_attendance").get()).size, 0);
    assert.equal((await events()).length, 0);
  });

  it("allows one open attendance at a time, even for back-to-back shifts", async () => {
    await putShift("first", "staff-a", -10 * minute, 20 * minute);
    await putShift("second", "staff-a", 10 * minute, hour);
    await putShift("third", "staff-a", 20 * minute, hour);
    // Two shifts at once: exactly one check-in is saved.
    const race = await Promise.all([checkIn({ shift_id: "first" }), checkIn({ shift_id: "second" })]);
    assert.deepEqual(race.map(response => response.status).sort(), [200, 409]);
    const refused = race.find(response => response.status === 409)!;
    assert.equal(refused.body.code, "attendance-open");
    const openId = race.find(response => response.status === 200)!.body.data.attendance.id;
    assert.equal((await checkIn({ shift_id: "third" }).expect(409)).body.code, "attendance-open");
    const list = await own();
    assert.equal(list.open_attendance.id, openId);
    assert.equal(list.items.find((item: { attendance_id: string }) => item.attendance_id === "shift_third").can_check_in,
      false);
    await checkOut(openId).expect(200);
    await checkIn({ shift_id: "third" }).expect(200);
  });

  it("closes self check-out four hours after the end, and lets an admin settle it without inventing a time", async () => {
    await putShift("forgot", "staff-a", -5 * minute);
    await checkIn({ shift_id: "forgot" }).expect(200);
    const now = Date.now();
    // Still within four hours of the end: only the staff member closes it.
    await moveRecord("shift_forgot", { start: now - 11 * hour, end: now - 3 * hour, checkIn: now - 11 * hour });
    assert.equal((await resolve("shift_forgot", { revision: 1, finish_unverified: true, staff_reason: "x" }).expect(409))
      .body.code, "checkout-not-missing");
    // Four hours and a minute after the end: it is a missing checkout.
    const start = now - 13 * hour, end = now - 4 * hour - minute, checkInAt = start - 5 * minute;
    await moveRecord("shift_forgot", { start, end, checkIn: checkInAt });
    assert.equal((await checkOut("shift_forgot").expect(409)).body.code, "check-out-closed");
    const ownView = await own();
    assert.equal(ownView.open_attendance.state, "missing_checkout");
    assert.equal(ownView.open_attendance.can_check_out, false);
    const review = (await request(api).get("/admin/staff-attendance/review").set(bearer("admin")).expect(200)).body.data;
    assert.deepEqual(review.missing_checkouts.map((row: { id: string }) => row.id), ["shift_forgot"]);
    assert.equal(review.missing_checkouts[0].staff_name, (await accounts.get("staff-a")).full_name);
    assert.equal(review.missing_checkouts[0].can_resolve, true);
    // Nothing was filled in by itself.
    assert.equal((await stored("shift_forgot")).check_out_at, null);

    const iso = (millis: number) => new Date(millis).toISOString();
    for (const content of [
      { revision: 1, staff_reason: "Checked with the guard" },
      { revision: 1, finish_time: iso(end), finish_unverified: true, staff_reason: "x" },
      { revision: 1, finish_time: iso(end) },
      { revision: 1, finish_time: "2027-01-01T10:00:00", staff_reason: "x" },
      { revision: 1, finish_time: iso(checkInAt - minute), staff_reason: "x" },
      { revision: 1, finish_time: iso(end + 4 * hour + minute), staff_reason: "x" },
    ]) {
      await resolve("shift_forgot", content).expect(400);
    }
    assert.equal((await resolve("shift_forgot", { revision: 9, finish_time: iso(end), staff_reason: "x" }).expect(409))
      .body.code, "attendance-changed");

    const reason = "Finish time checked on the front desk log";
    const resolved = (await resolve("shift_forgot", { revision: 1, finish_time: iso(end + 30 * minute),
      staff_reason: reason }).expect(200)).body.data.attendance;
    assert.equal(resolved.state, "checked_out");
    assert.equal(resolved.check_out_source, "admin");
    assert.equal(resolved.check_out_at, iso(Math.floor((end + 30 * minute) / 1000) * 1000));
    near(resolved.extra_seconds, 30 * 60, 1);
    near(resolved.early_seconds, 5 * 60, 1);
    // An admin's finish time never approves extra hours.
    assert.equal(resolved.extra_hours.status, "pending");
    assert.equal(resolved.resolution.staff_reason, reason);
    assert.equal((await db.doc("staff_attendance_open/staff-a").get()).exists, false);
    await decide("shift_forgot", { revision: 2, decision: "approve" }).expect(200);

    // A correction cancels the decision. "Could not be verified" stores no time and counts no hours.
    const corrected = (await resolve("shift_forgot", { revision: 3, finish_unverified: true,
      staff_reason: "The log was wrong" }).expect(200)).body.data.attendance;
    assert.equal(corrected.state, "finish_unverified");
    assert.equal(corrected.check_out_at, null);
    assert.equal(corrected.actual_seconds, null);
    assert.equal(corrected.extra_seconds, null);
    assert.equal(corrected.extra_hours.status, "none");
    // The check-in is never changed, and every step is kept with what it replaced.
    assert.equal((await stored("shift_forgot")).check_in_at.toMillis(), checkInAt);
    const steps = await history("shift_forgot");
    assert.deepEqual(steps.map(step => step.action),
      ["checked_in", "checkout_resolved", "extra_hours_approved", "checkout_corrected"]);
    assert.equal(steps[1]!.before.check_out_at, null);
    assert.equal(steps[1]!.staff_reason, reason);
    assert.equal(steps[3]!.before.extra_hours.status, "approved");
    assert.equal(steps[3]!.after.check_out_at, null);
    // Reasons stay out of the audit log.
    const audit = (await events()).filter(event => event.target_id === "shift_forgot");
    assert.deepEqual(audit.map(event => [event.action, event.status]).sort((a, b) => String(a).localeCompare(String(b))), [
      ["attendance.checked_in", "on_time"],
      ["attendance.checkout_resolved", "finish_unverified"],
      ["attendance.checkout_resolved", "finish_verified"],
      ["attendance.extra_hours_approved", undefined],
    ].sort((a, b) => String(a).localeCompare(String(b))));
    assert(!JSON.stringify(audit).includes("log"));

    // The staff member cannot reopen it, and is free to check in to the next shift.
    assert.equal((await checkOut("shift_forgot").expect(409)).body.code, "attendance-closed");
    await putShift("next", "staff-a", 0);
    await checkIn({ shift_id: "next" }).expect(200);
    // A staff check-out is the staff member's own record and is not open to admin changes.
    await checkOut("shift_next").expect(200);
    assert.equal((await resolve("shift_next", { revision: 2, finish_unverified: true, staff_reason: "x" }).expect(409))
      .body.code, "checkout-not-missing");
  });

  it("allows work without a shift only through an exception approved beforehand", async () => {
    const iso = (offset: number) => new Date(Date.now() + offset).toISOString();
    const content = { staff_id: "staff-a", starts_at: iso(10 * minute), ends_at: iso(2 * hour),
      staff_reason: "Cover for a training day" };
    const [created, repeated] = await Promise.all([createException("e-1", content), createException("e-1", content)]);
    assert.equal(created.status, 201);
    assert.equal(repeated.status, 201);
    const exception = created.body.data.exception;
    assert.equal(repeated.body.data.exception.id, exception.id);
    assert.equal(exception.status, "approved");
    assert.equal(exception.can_revoke, true);
    assert.equal((await createException("e-1", { ...content, staff_reason: "Other" }).expect(409)).body.code,
      "request-conflict");
    assert.equal((await createException("e-2", { ...content, starts_at: iso(hour), ends_at: iso(3 * hour) })
      .expect(409)).body.code, "attendance-exception-overlap");
    for (const bad of [
      { ...content, ends_at: content.starts_at },
      { ...content, ends_at: iso(13 * hour) },
      { ...content, starts_at: iso(-3 * hour), ends_at: iso(-hour) },
      { ...content, starts_at: iso(40 * 86_400_000), ends_at: iso(40 * 86_400_000 + hour) },
      { ...content, starts_at: "2027-02-01T10:00:00" },
      { ...content, staff_reason: " " },
      { ...content, staff_id: "dietitian" },
    ]) {
      await createException("bad", bad).expect(400);
    }

    // Someone else cannot use it, and staff without an exception cannot check in at all.
    assert.equal((await checkIn({ exception_id: exception.id }, "staff-b").expect(404)).body.code,
      "exception-not-found");
    const record = (await checkIn({ exception_id: exception.id }).expect(200)).body.data.attendance;
    assert.equal(record.id, `exception_${exception.id}`);
    assert.equal(record.kind, "exception");
    assert.equal(record.shift_id, null);
    assert.equal(record.arrival, "early");
    const used = (await request(api).get("/admin/attendance-exceptions").set(bearer("admin")).query(range)
      .expect(200)).body.data.exceptions[0];
    assert.equal(used.status, "used");
    assert.equal(used.attendance_id, record.id);
    assert.equal((await request(api).post(`/admin/attendance-exceptions/${exception.id}/revoke`).set(bearer("admin"))
      .send({ revision: 2 }).expect(409)).body.code, "exception-used");
    // The same rules apply as for a shift: one open attendance, and check-out by the staff member.
    await putShift("busy", "staff-a", 0);
    assert.equal((await checkIn({ shift_id: "busy" }).expect(409)).body.code, "attendance-open");
    await checkOut(record.id).expect(200);

    // A revoked exception cannot be used.
    const later = (await createException("e-3", { ...content, starts_at: iso(4 * hour), ends_at: iso(5 * hour) })
      .expect(201)).body.data.exception;
    await request(api).post(`/admin/attendance-exceptions/${later.id}/revoke`).set(bearer("admin"))
      .send({ revision: 1 }).expect(200);
    await request(api).post(`/admin/attendance-exceptions/${later.id}/revoke`).set(bearer("admin"))
      .send({ revision: 1 }).expect(200);
    assert.equal((await checkIn({ exception_id: later.id }).expect(409)).body.code, "exception-unavailable");
    const audit = await events();
    assert.equal(audit.filter(event => event.action === "attendance_exception.created").length, 2);
    assert.equal(audit.filter(event => event.action === "attendance_exception.revoked").length, 1);
    assert(!JSON.stringify(audit).includes("training"));
  });

  it("keeps shifts and exceptions from overlapping, and confirms a second shift on the same date", async () => {
    const date = inDays(4);
    const shift = (overrides: Record<string, unknown>) =>
      ({ staff_id: "staff-a", date, shift_type: "morning", ...overrides });
    const add = (requestId: string, content: Record<string, unknown>) =>
      request(api).post("/admin/staff-shifts").set(bearer("admin")).send({ ...content, request_id: requestId });
    const morning = (await add("m", shift({})).expect(201)).body.data.shift;
    assert.equal((await add("e", shift({ shift_type: "evening" })).expect(409)).body.code,
      "second-shift-confirmation");
    await add("e-bad", { ...shift({ shift_type: "evening" }), confirm_second_shift: "yes" }).expect(400);
    const evening = (await add("e", { ...shift({ shift_type: "evening" }), confirm_second_shift: true })
      .expect(201)).body.data.shift;
    assert.equal((await db.doc(`staff_shifts/${evening.id}`).get()).get("second_shift"), true);
    assert.equal((await db.doc(`staff_shifts/${morning.id}`).get()).get("second_shift"), false);
    const shiftEvents = (await db.collection("audit_events").where("target_type", "==", "staff_shift").get()).docs
      .map(doc => doc.data());
    assert.equal(shiftEvents.find(event => event.target_id === evening.id)!.status, "second_shift_confirmed");
    // Another person, or another date, needs no confirmation.
    await add("b", shift({ staff_id: "staff-b", shift_type: "evening" })).expect(201);
    const elsewhere = (await add("n", shift({ date: inDays(5), shift_type: "night" })).expect(201)).body.data.shift;
    // Moving a shift onto a date with another shift needs it too.
    const move = { ...shift({ shift_type: "night" }), revision: 1 };
    assert.equal((await request(api).patch(`/admin/staff-shifts/${elsewhere.id}`).set(bearer("admin")).send(move)
      .expect(409)).body.code, "second-shift-confirmation");
    await request(api).patch(`/admin/staff-shifts/${elsewhere.id}`).set(bearer("admin"))
      .send({ ...move, confirm_second_shift: true }).expect(200);

    // An exception cannot cover a shift, and a shift cannot cover an exception.
    const at = (day: string, time: string) => `${day}T${time}:00+05:45`;
    assert.equal((await createException("x-1", { staff_id: "staff-a", starts_at: at(date, "14:00"),
      ends_at: at(date, "16:00"), staff_reason: "Stock count" }).expect(409)).body.code, "attendance-exception-overlap");
    const free = inDays(6);
    await createException("x-2", { staff_id: "staff-a", starts_at: at(free, "08:00"), ends_at: at(free, "10:00"),
      staff_reason: "Stock count" }).expect(201);
    assert.equal((await add("o", shift({ date: free })).expect(409)).body.code, "shift-overlap");
    // An exception is not a shift, so a shift beside it needs no second-shift confirmation.
    await add("o2", shift({ date: free, shift_type: "evening" })).expect(201);
  });

  it("stops shift changes once someone has checked in, and only then", async () => {
    await putShift("soon", "staff-a", 20 * minute);
    await putShift("untouched", "staff-a", 2 * 86_400_000);
    const list = async () => (await request(api).get("/admin/staff-shifts").set(bearer("admin"))
      .query({ from: today(), to: inDays(3) }).expect(200)).body.data.shifts as { id: string; can_change: boolean }[];
    assert.deepEqual((await list()).map(row => [row.id, row.can_change]), [["soon", true], ["untouched", true]]);
    await checkIn({ shift_id: "soon" }).expect(200);
    assert.deepEqual((await list()).map(row => [row.id, row.can_change]), [["soon", false], ["untouched", true]]);
    const edit = { staff_id: "staff-b", date: inDays(3), shift_type: "evening", revision: 1 };
    assert.equal((await request(api).patch("/admin/staff-shifts/soon").set(bearer("admin")).send(edit).expect(409))
      .body.code, "attendance-started");
    assert.equal((await request(api).post("/admin/staff-shifts/soon/cancel").set(bearer("admin"))
      .send({ revision: 1 }).expect(409)).body.code, "attendance-started");
    assert.equal((await db.doc("staff_shifts/soon").get()).get("status"), "scheduled");
    // A shift nobody has checked in to can still be cancelled.
    await request(api).post("/admin/staff-shifts/untouched/cancel").set(bearer("admin")).send({ revision: 1 })
      .expect(200);
  });

  it("shows staff only their own attendance, and gives the review to admins only", async () => {
    await putShift("a", "staff-a", 0);
    await putShift("b", "staff-b", 5 * minute);
    await checkIn({ shift_id: "a" }).expect(200);
    await checkIn({ shift_id: "b" }, "staff-b").expect(200);
    const list = await own();
    assert.deepEqual(list.items.map((item: { attendance_id: string }) => item.attendance_id), ["shift_a"]);
    assert(!JSON.stringify(list).includes("staff-b"));
    // Someone else's record is not found, never closed.
    assert.equal((await checkOut("shift_b").expect(404)).body.code, "attendance-not-found");
    assert.equal((await stored("shift_b")).status, "open");
    const overview = (await request(api).get("/admin/staff-attendance").set(bearer("admin")).query(range)
      .expect(200)).body.data.items;
    assert.deepEqual(overview.map((row: { attendance_id: string; staff_id: string; state: string }) =>
      [row.attendance_id, row.staff_id, row.state]), [["shift_a", "staff-a", "checked_in"],
      ["shift_b", "staff-b", "checked_in"]]);
    const filtered = (await request(api).get("/admin/staff-attendance").set(bearer("admin"))
      .query({ ...range, staff_id: "staff-b", state: "checked_in" }).expect(200)).body.data.items;
    assert.deepEqual(filtered.map((row: { attendance_id: string }) => row.attendance_id), ["shift_b"]);
    await request(api).get("/admin/staff-attendance").set(bearer("admin")).query({ ...range, state: "x" }).expect(400);

    const staffRoutes = (headers: Record<string, string>) => [
      request(api).get("/staff/attendance").set(headers).query(range),
      request(api).post("/staff/attendance/check-in").set(headers).send({ shift_id: "a" }),
      request(api).post("/staff/attendance/shift_a/check-out").set(headers).send({}),
    ];
    const adminRoutes = (headers: Record<string, string>) => [
      request(api).get("/admin/staff-attendance").set(headers).query(range),
      request(api).get("/admin/staff-attendance/review").set(headers),
      request(api).get("/admin/staff-attendance/shift_a/history").set(headers),
      request(api).post("/admin/staff-attendance/shift_a/resolve-checkout").set(headers)
        .send({ revision: 1, finish_unverified: true, staff_reason: "x" }),
      request(api).post("/admin/staff-attendance/shift_a/extra-hours").set(headers)
        .send({ revision: 1, decision: "approve" }),
      request(api).get("/admin/attendance-exceptions").set(headers).query(range),
      request(api).post("/admin/attendance-exceptions").set(headers).send({ staff_id: "staff-a",
        starts_at: new Date(Date.now() + 9 * hour).toISOString(),
        ends_at: new Date(Date.now() + 10 * hour).toISOString(), staff_reason: "x", request_id: "r" }),
      request(api).post("/admin/attendance-exceptions/e/revoke").set(headers).send({ revision: 1 }),
    ];
    const before = JSON.stringify([await stored("shift_a"), await stored("shift_b")]);
    // Every optional staff grant is on, and still none opens the admin review.
    await db.doc("users/staff-a").update({ permissions: { audit_read: true, payments_verify: true, plans_review: true } });
    for (const uid of ["staff-a", "staff-b", "dietitian", "client"]) {
      for (const attempt of adminRoutes(bearer(uid))) {
        assert.equal((await attempt.expect(403)).body.code, "permission-denied", uid);
      }
    }
    // Admins review attendance; they never record their own.
    for (const uid of ["admin", "dietitian", "client"]) {
      for (const attempt of staffRoutes(bearer(uid))) {
        assert.equal((await attempt.expect(403)).body.code, "permission-denied", uid);
      }
    }
    for (const attempt of [...staffRoutes({}), ...adminRoutes({})]) await attempt.expect(401);
    // A deactivated account loses access at once.
    await db.doc("users/staff-b").update({ account_status: "inactive" });
    for (const attempt of staffRoutes(bearer("staff-b"))) assert([401, 403].includes((await attempt).status));
    await db.doc("users/admin-b").update({ account_status: "inactive" });
    for (const attempt of adminRoutes(bearer("admin-b"))) assert([401, 403].includes((await attempt).status));
    assert.equal(JSON.stringify([await stored("shift_a"), await stored("shift_b")]), before);
    assert.equal((await db.collection("staff_attendance_exceptions").get()).size, 0);
  });

  /** A checked-in record whose shift ended more than four hours ago, on whole seconds. */
  const missingCheckout = async (id: string, staffId = "staff-a") => {
    await putShift(id, staffId, 0);
    await checkIn({ shift_id: id }, staffId).expect(200);
    const end = Math.floor(Date.now() / 1000) * 1000 - 5 * hour, start = end - 8 * hour;
    await moveRecord(`shift_${id}`, { start, end, checkIn: start + 7_000 });
    return { start, end, checkInAt: start + 7_000 };
  };
  const readHistory = (id: string, uid = "admin") =>
    request(api).get(`/admin/staff-attendance/${id}/history`).set(bearer(uid));
  const adminExceptions = async () => (await request(api).get("/admin/attendance-exceptions").set(bearer("admin"))
    .query(range).expect(200)).body.data.exceptions;
  const isoTime = (millis: number) => new Date(millis).toISOString();

  it("shows staff the reasons written for them, and never internal notes or who decided", async () => {
    const { end } = await missingCheckout("noted");
    const answer = (await resolve("shift_noted", { revision: 1, finish_time: isoTime(end + 65_000),
      staff_reason: "  Finish time from the front desk ", internal_note: "SECRET guard phoned" }).expect(200))
      .body.data.attendance;
    assert.equal(answer.resolution.staff_reason, "Finish time from the front desk");
    assert.equal(answer.resolution.internal_note, "SECRET guard phoned");
    assert.equal(answer.resolution.by_id, "admin");
    assert.equal(answer.resolution.by_name, "Test admin");
    // A rejection needs a reason the staff member will see; a note alone is not enough.
    assert.match((await decide("shift_noted", { revision: 2, decision: "reject", internal_note: "SECRET" })
      .expect(400)).body.error, /reason for the staff member/);
    await decide("shift_noted", { revision: 2, decision: "approve", internal_note: "x".repeat(501) }).expect(400);
    await decide("shift_noted", { revision: 2, decision: "approve", internal_note: 5 }).expect(400);
    const rejected = (await decide("shift_noted", { revision: 2, decision: "reject",
      staff_reason: "Not agreed in advance", internal_note: "SECRET second time" }, "admin-b").expect(200))
      .body.data.attendance;
    assert.equal(rejected.extra_hours.decided_by_name, "Test admin-b");
    assert.equal(rejected.extra_hours.internal_note, "SECRET second time");

    const starts = Date.now() + 10 * minute;
    const exception = (await createException("noted", { staff_id: "staff-a", starts_at: isoTime(starts),
      ends_at: isoTime(starts + hour), staff_reason: "Cover for a training day", internal_note: "SECRET budget" })
      .expect(201)).body.data.exception;
    assert.equal(exception.staff_reason, "Cover for a training day");
    assert.equal(exception.internal_note, "SECRET budget");
    assert.equal(exception.created_by_name, "Test admin");
    assert.equal(exception.revoked_by_name, null);
    // The note is part of the request: the same request with another note is a different one.
    assert.equal((await createException("noted", { staff_id: "staff-a", starts_at: isoTime(starts),
      ends_at: isoTime(starts + hour), staff_reason: "Cover for a training day", internal_note: "Other" })
      .expect(409)).body.code, "request-conflict");

    // What staff receive: their list, a check-in and a check-out.
    const attendanceId = `exception_${exception.id}`;
    const answers = [await own(), (await checkIn({ exception_id: exception.id }).expect(200)).body.data, await own(),
      (await checkOut(attendanceId).expect(200)).body.data, await own()];
    const items = answers[4].items as { attendance_id: string; staff_reason: string | null }[];
    assert.equal(items.find(item => item.attendance_id === attendanceId)!.staff_reason, "Cover for a training day");
    assert.equal(items.find(item => item.attendance_id === "shift_noted")!.staff_reason, null);
    const record = answers[0].items.find((item: { attendance_id: string }) => item.attendance_id === "shift_noted")
      .attendance;
    assert.equal(record.resolution.staff_reason, "Finish time from the front desk");
    assert.deepEqual(Object.keys(record.resolution).sort(), ["at", "staff_reason"]);
    assert.equal(record.extra_hours.staff_reason, "Not agreed in advance");
    assert.deepEqual(Object.keys(record.extra_hours).sort(), ["decided_at", "seconds", "staff_reason", "status"]);
    const text = JSON.stringify(answers);
    for (const hidden of ["SECRET", "internal_note", "admin", "decided_by", "created_by", "by_id", "by_name",
      "\"reason\""]) {
      // `check_out_source` says that an admin entered the finish time, without saying who.
      assert(!text.replaceAll('"check_out_source":"admin"', "").includes(hidden), hidden);
    }
    // Another staff member receives none of it.
    const other = JSON.stringify(await own("staff-b"));
    assert(!other.includes("training") && !other.includes("front desk") && !other.includes(exception.id));
    // Neither text reaches the audit log, whose outcome is unchanged.
    const audit = JSON.stringify(await events());
    for (const hidden of ["SECRET", "front desk", "training", "agreed"]) assert(!audit.includes(hidden), hidden);
    // The admin overview carries both texts.
    const overview = (await request(api).get("/admin/staff-attendance").set(bearer("admin")).query(range).expect(200))
      .body.data.items.find((item: { attendance_id: string }) => item.attendance_id === attendanceId);
    assert.equal(overview.staff_reason, "Cover for a training day");
    assert.equal(overview.internal_note, "SECRET budget");
  });

  it("gives admins the full history of one record, read-only and to nobody else", async () => {
    const { end } = await missingCheckout("traced");
    await resolve("shift_traced", { revision: 1, finish_time: isoTime(end + 65_000), staff_reason: "Desk log",
      internal_note: "Checked twice" }).expect(200);
    await decide("shift_traced", { revision: 2, decision: "approve" }, "admin-b").expect(200);
    await resolve("shift_traced", { revision: 3, finish_unverified: true, staff_reason: "The log was wrong" })
      .expect(200);
    const before = JSON.stringify([await stored("shift_traced"), await history("shift_traced"), await events()]);
    const response = await readHistory("shift_traced").expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    const { attendance, history: steps } = response.body.data;
    assert.equal(attendance.id, "shift_traced");
    assert.equal(attendance.revision, 4);
    assert.equal(attendance.staff_name, "Test staff-a");
    assert.equal(attendance.state, "finish_unverified");
    assert.deepEqual(steps.map((step: Record<string, unknown>) => [step.revision, step.action, step.actor_id,
      step.actor_name, step.actor_role, step.staff_reason, step.internal_note]), [
      [1, "checked_in", "staff-a", "Test staff-a", "staff", null, null],
      [2, "checkout_resolved", "admin", "Test admin", "admin", "Desk log", "Checked twice"],
      [3, "extra_hours_approved", "admin-b", "Test admin-b", "admin", null, null],
      [4, "checkout_corrected", "admin", "Test admin", "admin", "The log was wrong", null],
    ]);
    // Each entry holds the value it replaced and the new one, with real times.
    assert.equal(steps[0].before, null);
    assert.equal(steps[1].before.check_out_at, null);
    assert.equal(steps[1].after.check_out_at, isoTime(end + 65_000));
    assert.deepEqual(steps[1].after.extra_hours, { status: "pending", seconds: 65 });
    assert.deepEqual(steps[3].before.extra_hours, { status: "approved", seconds: 65 });
    assert.equal(steps[3].before.check_out_at, isoTime(end + 65_000));
    assert.deepEqual(steps[3].after.extra_hours, { status: "none", seconds: 0 });
    assert.equal(steps[3].after.check_out_at, null);
    for (const step of steps) assert(Math.abs(Date.parse(step.at) - Date.now()) < 60_000);
    assert.equal(JSON.stringify([await stored("shift_traced"), await history("shift_traced"), await events()]), before);

    // Not even the staff member it concerns, with every optional grant on.
    await db.doc("users/staff-a").update({ permissions: { audit_read: true, payments_verify: true, plans_review: true } });
    for (const uid of ["staff-a", "staff-b", "dietitian", "client"]) {
      assert.equal((await readHistory("shift_traced", uid).expect(403)).body.code, "permission-denied", uid);
    }
    await request(api).get("/admin/staff-attendance/shift_traced/history").expect(401);
    assert.equal((await readHistory("shift_unknown").expect(404)).body.code, "attendance-not-found");
    await readHistory("traced").expect(400);
    await readHistory("shift_traced").query({ limit: 1 }).expect(400);
    // The history can only be read.
    for (const attempt of [request(api).post("/admin/staff-attendance/shift_traced/history"),
      request(api).patch("/admin/staff-attendance/shift_traced/history"),
      request(api).delete("/admin/staff-attendance/shift_traced/history")]) {
      assert([403, 404, 405].includes((await attempt.set(bearer("admin")).send({})).status));
    }
    assert.equal((await history("shift_traced")).length, 4);
    // A deactivated admin loses it at once.
    await db.doc("users/admin-b").update({ account_status: "inactive" });
    assert([401, 403].includes((await readHistory("shift_traced", "admin-b")).status));
  });

  it("keeps reasons saved before the change for admins only, and leaves those records as they are", async () => {
    // Exactly what Task 3A stored: one `reason`, and an admin's ID without a name.
    const { end } = await missingCheckout("old");
    const at = Timestamp.now(), old = "OLD reason", start = Date.now() + 10 * minute;
    const decided = { status: "rejected", seconds: 60, decided_by_id: "admin", decided_at: at, reason: old };
    const resolution = { by_id: "admin-b", at, reason: old };
    await db.doc("staff_attendance/shift_old").update({ status: "closed", check_out_source: "admin", revision: 3,
      check_out_at: Timestamp.fromMillis(end + 60_000), extra_seconds: 60, extra_hours: decided, resolution });
    await db.doc("staff_attendance_open/staff-a").delete();
    await db.doc("staff_attendance/shift_old/history/000001").update({ actor_name: FieldValue.delete(),
      staff_reason: FieldValue.delete(), internal_note: FieldValue.delete(), reason: null });
    const entry = (revision: number, action: string, actorId: string) => ({ revision, action, actor_id: actorId,
      actor_role: "admin", at, before: null, after: { extra_hours: decided }, reason: old });
    await db.doc("staff_attendance/shift_old/history/000002").set(entry(2, "checkout_resolved", "admin-b"));
    await db.doc("staff_attendance/shift_old/history/000003").set(entry(3, "extra_hours_rejected", "gone-admin"));
    await db.doc("staff_attendance_exceptions/oldexception").set({ staff_id: "staff-a", date: nepalCalendarDate(start),
      starts_at: Timestamp.fromMillis(start), ends_at: Timestamp.fromMillis(start + hour), reason: old,
      status: "approved", attendance_id: null, revision: 1, request_fingerprint: "x", created_by_id: "admin",
      updated_by_id: "admin", created_at: at, updated_at: at });

    const list = await own();
    const item = (id: string) => list.items.find((row: { attendance_id: string }) => row.attendance_id === id);
    assert.equal(item("shift_old").attendance.extra_hours.status, "rejected");
    assert.equal(item("shift_old").attendance.extra_hours.staff_reason, null);
    assert.deepEqual(item("shift_old").attendance.resolution, { at: at.toDate().toISOString(), staff_reason: null });
    assert.equal(item("exception_oldexception").staff_reason, null);
    const used = (await checkIn({ exception_id: "oldexception" }).expect(200)).body.data;
    for (const answer of [list, used, (await checkOut("exception_oldexception").expect(200)).body.data, await own()]) {
      assert(!JSON.stringify(answer).includes("OLD"));
    }

    const { attendance, history: steps } = (await readHistory("shift_old").expect(200)).body.data;
    assert.equal(attendance.extra_hours.staff_reason, null);
    assert.equal(attendance.extra_hours.internal_note, old);
    assert.equal(attendance.extra_hours.decided_by_name, "Test admin");
    assert.equal(attendance.resolution.staff_reason, null);
    assert.equal(attendance.resolution.internal_note, old);
    assert.equal(attendance.resolution.by_name, "Test admin-b");
    assert.deepEqual(steps.map((step: Record<string, unknown>) => [step.actor_name, step.staff_reason,
      step.internal_note]), [["Test staff-a", null, null], ["Test admin-b", null, old], [null, null, old]]);
    assert(!JSON.stringify(steps[1].after).includes("OLD"));
    const [exception] = await adminExceptions();
    assert.equal(exception.staff_reason, null);
    assert.equal(exception.internal_note, old);
    assert.equal(exception.created_by_name, "Test admin");
    // Reading converts nothing.
    const kept = await stored("shift_old");
    assert.deepEqual(kept.resolution, resolution);
    assert.deepEqual(kept.extra_hours, decided);
    assert.equal((await db.doc("staff_attendance_exceptions/oldexception").get()).get("reason"), old);

    // The old request field is refused rather than guessed at, and nothing is saved.
    await resolve("shift_old", { revision: 3, finish_unverified: true, reason: "x" }).expect(400);
    await resolve("shift_old", { revision: 3, finish_unverified: true, staff_reason: "x", reason: "x" }).expect(400);
    await decide("shift_old", { revision: 3, decision: "approve", reason: "x" }).expect(400);
    await createException("old", { staff_id: "staff-a", starts_at: isoTime(start + 3 * hour),
      ends_at: isoTime(start + 4 * hour), reason: "x" }).expect(400);
    assert.equal((await stored("shift_old")).revision, 3);
    // A new correction writes new reasons, and the older history stays as it was.
    await resolve("shift_old", { revision: 3, finish_unverified: true, staff_reason: "Corrected" }).expect(200);
    assert.equal((await history("shift_old"))[1]!.reason, old);
    assert(!JSON.stringify(await own()).includes("OLD"));
  });

  it("keeps the admin's name as it was when they decided, and names who revoked an exception", async () => {
    const start = Date.now() + 2 * hour;
    const exception = (await createException("named", { staff_id: "staff-a", starts_at: isoTime(start),
      ends_at: isoTime(start + hour), staff_reason: "Cover" }).expect(201)).body.data.exception;
    const revoked = (await request(api).post(`/admin/attendance-exceptions/${exception.id}/revoke`)
      .set(bearer("admin-b")).send({ revision: 1 }).expect(200)).body.data.exception;
    assert.equal(revoked.revoked_by_id, "admin-b");
    assert.equal(revoked.revoked_by_name, "Test admin-b");
    await db.doc("users/admin").update({ full_name: "Renamed" });
    const [listed] = await adminExceptions();
    assert.equal(listed.created_by_name, "Test admin");
    // An admin without a name is never shown by ID or e-mail address.
    await db.doc("users/admin").update({ full_name: "" });
    const { end } = await missingCheckout("nameless");
    const answer = (await resolve("shift_nameless", { revision: 1, finish_time: isoTime(end), staff_reason: "Log" })
      .expect(200)).body.data.attendance;
    assert.equal(answer.resolution.by_name, null);
    assert.equal(answer.resolution.by_id, "admin");
  });

  it("keeps exact seconds, without rounding or a minimum", async () => {
    const { end, checkInAt } = await missingCheckout("exact");
    let revision = 1;
    for (const extra of [1, 59, 61, 3_723, 0]) {
      // A fraction of a second is dropped, never rounded up.
      const record = (await resolve("shift_exact", { revision, finish_time: isoTime(end + extra * 1000 + 999),
        staff_reason: "Log" }).expect(200)).body.data.attendance;
      assert.equal(record.check_out_at, isoTime(end + extra * 1000));
      assert.equal(record.late_seconds, 7);
      assert.equal(record.within_shift_seconds, 8 * 3600 - 7);
      assert.equal(record.extra_seconds, extra);
      assert.equal(record.actual_seconds, (end - checkInAt) / 1000 + extra);
      assert.equal(record.extra_hours.status, extra ? "pending" : "none");
      assert.equal(record.extra_hours.seconds, extra);
      const mine = (await own()).items[0].attendance;
      for (const key of ["early_seconds", "late_seconds", "within_shift_seconds", "extra_seconds", "actual_seconds",
        "left_early_seconds", "scheduled_seconds"]) assert.equal(mine[key], record[key], key);
      revision = record.revision;
    }
    const steps = (await readHistory("shift_exact").expect(200)).body.data.history;
    assert.deepEqual(steps.slice(1).map((step: { after: { extra_seconds: number } }) => step.after.extra_seconds),
      [1, 59, 61, 3_723, 0]);
  });

  it("keeps attendance out of reach of direct Firestore access", async () => {
    await putShift("a", "staff-a", 0);
    await checkIn({ shift_id: "a" }).expect(200);
    await createException("e", { staff_id: "staff-b", starts_at: new Date(Date.now() + hour).toISOString(),
      ends_at: new Date(Date.now() + 2 * hour).toISOString(), staff_reason: "Cover" }).expect(201);
    const exceptionId = (await db.collection("staff_attendance_exceptions").get()).docs[0]!.id;
    const base = `http://${firestoreHost}/v1/projects/demo-fitnep/databases/(default)/documents`;
    for (const uid of ["staff-a", "admin"]) {
      for (const path of ["staff_attendance/shift_a", "staff_attendance", "staff_attendance/shift_a/history/000001",
        "staff_attendance_open/staff-a", `staff_attendance_exceptions/${exceptionId}`, "staff_schedule_locks/staff-b"]) {
        assert.equal((await fetch(`${base}/${path}`, { headers: bearer(uid) })).status, 403, `${uid} ${path}`);
      }
      const write = await fetch(`${base}/staff_attendance/shift_a?updateMask.fieldPaths=check_in_at`, {
        method: "PATCH", headers: { ...bearer(uid), "Content-Type": "application/json" },
        body: JSON.stringify({ fields: { check_in_at: { timestampValue: "2020-01-01T00:00:00Z" } } }),
      });
      assert.equal(write.status, 403);
    }
    assert.equal((await stored("shift_a")).status, "open");
  });
});
