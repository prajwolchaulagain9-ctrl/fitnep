import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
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

(authHost && firestoreHost ? describe : describe.skip)("Given scheduled staff, when attendance is recorded or reviewed, then server times and role permissions apply", () => {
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

  // Attendance decides paid hours, so a phone's clock must not count and a repeated tap must not change the
  // first time.
  it("Given an early arrival, when check-in and check-out repeat, then server time is recorded once for each", async () => {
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

  // A forgotten check-out must not become guessed hours: an admin enters a verified time or records that it
  // could not be verified.
  it("Given an unfinished shift, when four hours pass after its end, then only an admin can settle it without inventing a time", async () => {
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

  // Regression protection: nobody can work two overlapping shifts, and a second shift on one day must be a
  // deliberate choice, not a slip.
  it("Given existing shifts and exceptions, when another shift is added, then overlaps fail and same-day additions need confirmation", async () => {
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

  // Attendance and its review are personal. Someone else's record looks as if it did not exist.
  it("Given attendance records, when staff and admins request access, then staff see their own records and only admins see review", async () => {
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
});
