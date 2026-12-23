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
import { ShiftType, shiftWindow } from "../src/staff_shifts";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

// Staff shift schedule: admins manage it, the server enforces it. Fictional
// accounts only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Staff shifts with real Firebase emulators", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  const tokens: Record<string, string> = {};
  const password = "FitNEP-emulator-test-123!";
  const users = { admin: "admin", "admin-b": "admin", "staff-a": "staff", "staff-b": "staff",
    dietitian: "dietitian", client: "client" } as const;

  // Signs in again after an account change, so the token is a current one.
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
    app = initializeApp({ projectId: "demo-fitnep" }, "staff-shifts");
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
  const shift = (overrides: Record<string, unknown> = {}) =>
    ({ staff_id: "staff-a", date: inDays(3), shift_type: "morning", ...overrides });
  const create = (requestId: string, content: Record<string, unknown> = shift(), uid = "admin") =>
    request(api).post("/admin/staff-shifts").set(bearer(uid)).send({ ...content, request_id: requestId });
  const update = (id: string, content: Record<string, unknown>, uid = "admin") =>
    request(api).patch(`/admin/staff-shifts/${id}`).set(bearer(uid)).send(content);
  const cancel = (id: string, revision: number, uid = "admin") =>
    request(api).post(`/admin/staff-shifts/${id}/cancel`).set(bearer(uid)).send({ revision });
  const list = async (query: Record<string, string> = {}, uid = "admin") =>
    (await request(api).get("/admin/staff-shifts").set(bearer(uid)).query({ from: inDays(0), to: inDays(14), ...query })
      .expect(200)).body.data.shifts as Record<string, unknown>[];
  const saved = async (requestId: string, content?: Record<string, unknown>) =>
    (await create(requestId, content).expect(201)).body.data.shift;
  const stored = async (id: string) => (await db.doc(`staff_shifts/${id}`).get()).data()!;
  const slots = async () => (await db.collection("staff_shift_slots").get()).docs.map(doc => doc.id).sort();
  const events = async () => (await db.collection("audit_events")
    .where("target_type", "==", "staff_shift").get()).docs.map(doc => doc.data());

  it("lets an admin create, list, edit and remove shifts, and audits each change once", async () => {
    const created = await saved("r-1");
    const window = shiftWindow(inDays(3), "morning");
    assert.equal(created.staff_id, "staff-a");
    assert.equal(created.staff_name, (await accounts.get("staff-a")).full_name);
    assert.equal(created.staff_active, true);
    assert.equal(created.starts_at, window.startsAt.toISOString());
    assert.equal(created.ends_at, window.endsAt.toISOString());
    assert.equal(created.revision, 1);
    assert.equal(created.can_change, true);
    assert((await stored(created.id)).created_at instanceof Timestamp);

    const night = await saved("r-2", shift({ staff_id: "staff-b", date: inDays(2), shift_type: "night" }));
    assert.deepEqual((await list()).map(row => row.id), [night.id, created.id]);
    assert.deepEqual((await list({ staff_id: "staff-a" })).map(row => row.id), [created.id]);
    assert.deepEqual((await list({ from: inDays(3), to: inDays(3) })).map(row => row.id), [created.id]);

    const edited = (await update(created.id, { ...shift({ staff_id: "staff-b", shift_type: "evening" }), revision: 1 })
      .expect(200)).body.data.shift;
    assert.equal(edited.id, created.id);
    assert.equal(edited.staff_id, "staff-b");
    assert.equal(edited.shift_type, "evening");
    assert.equal(edited.starts_at, shiftWindow(inDays(3), "evening").startsAt.toISOString());
    assert.equal(edited.revision, 2);
    // Saving the same details again changes and audits nothing.
    const same = await update(created.id, { ...shift({ staff_id: "staff-b", shift_type: "evening" }), revision: 2 })
      .expect(200);
    assert.equal(same.body.data.shift.revision, 2);

    const removed = (await cancel(created.id, 2).expect(200)).body.data.shift;
    assert.equal(removed.status, "cancelled");
    assert.equal(removed.can_change, false);
    // A retried removal succeeds; the record itself is kept.
    await cancel(created.id, 2).expect(200);
    assert.equal((await stored(created.id)).status, "cancelled");
    assert.deepEqual((await list()).map(row => row.id), [night.id]);

    const audit = (await events()).filter(event => event.target_id === created.id);
    assert.deepEqual(audit.map(event => [event.action, event.revision, event.actor_id, event.record_ids])
      .sort((a, b) => a[1] - b[1]), [
      ["staff_shift.created", 1, "admin", ["staff-a"]],
      ["staff_shift.updated", 2, "admin", ["staff-a", "staff-b"]],
      ["staff_shift.cancelled", 3, "admin", ["staff-b"]],
    ]);
  });

  it("refuses every other role, signed-out requests and changed admin accounts", async () => {
    const existing = await saved("r-1");
    const before = await stored(existing.id);
    const attempts = (headers: Record<string, string>) => [
      request(api).get("/admin/staff-shifts").set(headers).query({ from: inDays(0), to: inDays(1) }),
      request(api).post("/admin/staff-shifts").set(headers).send({ ...shift({ staff_id: "staff-b" }), request_id: "x" }),
      request(api).patch(`/admin/staff-shifts/${existing.id}`).set(headers)
        .send({ ...shift({ shift_type: "night" }), revision: 1 }),
      request(api).post(`/admin/staff-shifts/${existing.id}/cancel`).set(headers).send({ revision: 1 }),
    ];
    // Every optional staff grant is on, and still none allows schedule changes.
    await db.doc("users/staff-a").update({ permissions: { audit_read: true, payments_verify: true, plans_review: true } });
    for (const uid of ["staff-a", "staff-b", "dietitian", "client"]) {
      for (const attempt of attempts(bearer(uid))) {
        assert.equal((await attempt.expect(403)).body.code, "permission-denied");
      }
    }
    for (const attempt of attempts({})) await attempt.expect(401);
    await db.doc("users/admin-b").update({ account_status: "inactive" });
    for (const attempt of attempts(bearer("admin-b"))) assert([401, 403].includes((await attempt).status));
    assert.deepEqual(await stored(existing.id), before);
    assert.equal((await db.collection("staff_shifts").get()).size, 1);
    assert.equal((await events()).length, 1);
  });

  it("keeps the schedule out of reach of direct Firestore access", async () => {
    const existing = await saved("r-1");
    const base = `http://${firestoreHost}/v1/projects/demo-fitnep/databases/(default)/documents`;
    for (const uid of ["staff-a", "admin"]) {
      for (const path of [`staff_shifts/${existing.id}`, "staff_shifts", `staff_shift_slots/${(await slots())[0]}`]) {
        assert.equal((await fetch(`${base}/${path}`, { headers: bearer(uid) })).status, 403, `${uid} ${path}`);
      }
      const write = await fetch(`${base}/staff_shifts/${existing.id}?updateMask.fieldPaths=staff_id`, {
        method: "PATCH", headers: { ...bearer(uid), "Content-Type": "application/json" },
        body: JSON.stringify({ fields: { staff_id: { stringValue: uid } } }),
      });
      assert.equal(write.status, 403);
    }
    assert.equal((await stored(existing.id)).staff_id, "staff-a");
  });

  it("never gives the same person the same shift twice", async () => {
    const first = await saved("r-1");
    assert.equal((await create("r-2").expect(409)).body.code, "shift-duplicate");
    // Two admins at the same moment: exactly one shift is saved. (A second shift
    // on the same date needs the admin's confirmation, given here.)
    const evening = shift({ shift_type: "evening", confirm_second_shift: true });
    const race = await Promise.all([create("race-a", evening), create("race-b", evening, "admin-b")]);
    assert.deepEqual(race.map(response => response.status).sort(), [201, 409]);
    const other = race.find(response => response.status === 201)!.body.data.shift;
    // An edit cannot move a shift onto a taken slot either.
    assert.equal((await update(other.id, { ...shift(), revision: 1 }).expect(409)).body.code, "shift-duplicate");
    assert.equal((await stored(other.id)).shift_type, "evening");
    // Different people can share a shift, and a removed or moved shift frees its slot.
    await saved("r-3", shift({ staff_id: "staff-b" }));
    await cancel(first.id, 1).expect(200);
    await saved("r-4", shift({ confirm_second_shift: true }));
    await update(other.id, { ...shift({ shift_type: "night", confirm_second_shift: true }), revision: 1 }).expect(200);
    await saved("r-5", evening);
    assert.equal((await slots()).length, 4);
  });

  it("saves a repeated request once and refuses changed details under the same request ID", async () => {
    const responses = await Promise.all([1, 2].map(() => create("same").expect(201)));
    assert.equal(responses[0]!.body.data.shift.id, responses[1]!.body.data.shift.id);
    assert.equal((await create("same", shift({ shift_type: "night" })).expect(409)).body.code, "request-conflict");
    assert.equal((await db.collection("staff_shifts").get()).size, 1);
    assert.equal((await events()).length, 1);
  });

  it("refuses edits and removals made from an outdated schedule", async () => {
    const existing = await saved("r-1");
    const [first, second] = await Promise.all([
      update(existing.id, { ...shift({ shift_type: "evening" }), revision: 1 }), cancel(existing.id, 1, "admin-b"),
    ]);
    assert.deepEqual([first.status, second.status].sort(), [200, 409]);
    const current = await stored(existing.id);
    assert.equal(current.revision, 2);
    assert.equal((await slots()).length, current.status === "cancelled" ? 0 : 1);
    if (current.status === "scheduled") await cancel(existing.id, 2).expect(200);
    assert.equal((await update(existing.id, { ...shift(), revision: 3 }).expect(409)).body.code, "shift-cancelled");
    assert.equal((await update("missing", { ...shift(), revision: 1 }).expect(404)).body.code, "shift-not-found");
    await cancel("missing", 1).expect(404);
  });

  it("uses the server clock to protect started and finished shifts", async () => {
    // Yesterday's morning shift is always over.
    assert.equal((await create("past", shift({ date: inDays(-1) })).expect(409)).body.code, "shift-ended");
    const existing = await saved("r-1");
    assert.equal((await update(existing.id, { ...shift({ date: inDays(-1) }), revision: 1 }).expect(409)).body.code,
      "shift-ended");
    await db.doc(`staff_shifts/${existing.id}`).update({ starts_at: Timestamp.fromMillis(Date.now() - 1_000) });
    assert.equal((await update(existing.id, { ...shift({ shift_type: "night" }), revision: 1 }).expect(409)).body.code,
      "shift-started");
    assert.equal((await cancel(existing.id, 1).expect(409)).body.code, "shift-started");
    assert.equal((await list())[0]!.can_change, false);
    assert.equal((await events()).length, 1);

    // A running shift can still be added, so a replacement can be scheduled.
    // There is no official shift from 6:00 to 7:00 AM.
    const running = [-1, 0].flatMap(day => (["morning", "evening", "night"] as ShiftType[])
      .map(shift_type => ({ date: inDays(day), shift_type }))).find(({ date, shift_type }) => {
      const { startsAt, endsAt } = shiftWindow(date, shift_type);
      return startsAt.getTime() < Date.now() - 5_000 && endsAt.getTime() > Date.now() + 60_000;
    });
    if (running) assert.equal((await saved("now", shift({ staff_id: "staff-b", ...running }))).can_change, false);
  });

  const team = (uid: string, query: Record<string, string> = {}) =>
    request(api).get("/staff/shifts").set(bearer(uid)).query({ from: inDays(0), to: inDays(14), ...query });

  it("shows staff the whole team's names and times, and nothing else", async () => {
    const own = await saved("own");
    const night = await saved("night", shift({ staff_id: "staff-b", date: inDays(2), shift_type: "night" }));
    const removed = await saved("removed", shift({ staff_id: "staff-b", date: inDays(4) }));
    await cancel(removed.id, 1).expect(200);
    // Client data and private staff fields exist, and must never reach the schedule.
    await db.doc("users/client").update({ full_name: "Private Client Name" });
    await db.doc("users/staff-b").update({ full_name: "Staff Bina", phone_number: "9800000000" });
    await db.doc(`staff_shifts/${night.id}`).update({ internal_note: "Private note", client_id: "client" });

    const response = await team("staff-a").expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    const window = shiftWindow(inDays(2), "night");
    // An exact match, so a new field cannot slip into the response unnoticed.
    assert.deepEqual(response.body, { data: { from: inDays(0), to: inDays(14), shifts: [
      { id: night.id, staff_name: "Staff Bina", is_own: false, date: inDays(2), shift_type: "night",
        starts_at: window.startsAt.toISOString(), ends_at: window.endsAt.toISOString() },
      { id: own.id, staff_name: own.staff_name, is_own: true, date: inDays(3), shift_type: "morning",
        starts_at: own.starts_at, ends_at: own.ends_at },
    ] } });
    for (const secret of ["Private", "client", "9800000000", "@", "staff-b", "revision", "created_by"]) {
      assert(!JSON.stringify(response.body).includes(secret), secret);
    }
    // The same shift is someone else's for a colleague.
    const colleague = (await team("staff-b").expect(200)).body.data.shifts as Record<string, unknown>[];
    assert.deepEqual(colleague.map(row => row.is_own), [true, false]);

    // Reading changes nothing, and someone who can no longer work is not shown as coverage.
    assert.equal((await events()).length, 4);
    await db.doc("users/staff-b").update({ account_status: "inactive" });
    assert.deepEqual((await team("staff-a").expect(200)).body.data.shifts.map((row: { id: string }) => row.id), [own.id]);
    assert.equal((await list()).length, 2);
  });

  it("lets only active staff read the team schedule, and never change it", async () => {
    const existing = await saved("r-1");
    const before = await stored(existing.id);
    for (const uid of ["client", "dietitian", "admin"]) {
      assert.equal((await team(uid).expect(403)).body.code, "permission-denied", uid);
    }
    await request(api).get("/staff/shifts").query({ from: inDays(0), to: inDays(1) }).expect(401);
    await request(api).get("/staff/shifts").set({ Authorization: "Bearer not-a-token" })
      .query({ from: inDays(0), to: inDays(1) }).expect(401);
    // The staff schedule has no write routes at all (404). Every admin path refuses staff
    // (403), including DELETE, which has no route: /admin is closed to them as a whole.
    const content = { ...shift({ shift_type: "night" }), revision: 1 };
    for (const [method, path, body, status] of [
      ["post", "/staff/shifts", { ...shift({ shift_type: "night" }), request_id: "x" }, 404],
      ["patch", `/staff/shifts/${existing.id}`, content, 404],
      ["post", `/staff/shifts/${existing.id}/cancel`, { revision: 1 }, 404],
      ["delete", `/staff/shifts/${existing.id}`, {}, 404],
      ["post", "/admin/staff-shifts", { ...shift({ shift_type: "night" }), request_id: "x" }, 403],
      ["patch", `/admin/staff-shifts/${existing.id}`, content, 403],
      ["post", `/admin/staff-shifts/${existing.id}/cancel`, { revision: 1 }, 403],
      ["delete", `/admin/staff-shifts/${existing.id}`, {}, 403],
    ] as const) {
      const refused = await request(api)[method](path).set(bearer("staff-a")).send(body);
      assert.equal(refused.status, status, `${method} ${path}`);
      if (status === 403) assert.equal(refused.body.code, "permission-denied", `${method} ${path}`);
    }
    assert.deepEqual(await stored(existing.id), before);
    assert.equal((await db.collection("staff_shifts").get()).size, 1);
    // A deactivated account or a changed role loses access at once, with the same token.
    await db.doc("users/staff-a").update({ account_status: "inactive" });
    assert([401, 403].includes((await team("staff-a")).status));
    await db.doc("users/staff-b").update({ role: "client" });
    assert([401, 403].includes((await team("staff-b")).status));
  });

  it("refuses staff who have not verified their email", async () => {
    await saved("r-1");
    await team("staff-a").expect(200);
    await auth.updateUser("staff-a", { emailVerified: false });
    await signIn("staff-a");
    const refused = await team("staff-a").expect(403);
    assert.equal(refused.body.code, "permission-denied");
    assert.equal(refused.body.data, undefined);
    // Verifying the address and signing in again is all that was missing.
    await auth.updateUser("staff-a", { emailVerified: true });
    await signIn("staff-a");
    await team("staff-a").expect(200);
  });

  it("refuses staff who still have a temporary password", async () => {
    await saved("r-1");
    await team("staff-a").expect(200);
    // The flag that creating a staff account sets until the password is changed.
    await auth.setCustomUserClaims("staff-a", { role: "staff", mustChangePassword: true });
    // Refused with the token from before the change and with a new one.
    for (const refresh of [false, true]) {
      if (refresh) await signIn("staff-a");
      const refused = await team("staff-a").expect(403);
      assert.equal(refused.body.code, "permission-denied");
      assert.equal(refused.body.data, undefined);
    }
    await auth.setCustomUserClaims("staff-a", { role: "staff" });
    await signIn("staff-a");
    await team("staff-a").expect(200);
  });

  it("filters the team schedule by the Nepal date a shift starts", async () => {
    // January 31 to February 1: a night shift belongs to the evening it begins.
    const year = Number(inDays(0).slice(0, 4)) + 1;
    const [january, february] = [`${year}-01-31`, `${year}-02-01`];
    const night = await saved("night", shift({ date: january, shift_type: "night" }));
    const morning = await saved("morning", shift({ staff_id: "staff-b", date: february }));
    const ids = async (from: string, to: string) =>
      (await team("staff-a", { from, to }).expect(200)).body.data.shifts.map((row: { id: string }) => row.id);
    assert.equal(night.starts_at, `${year}-01-31T16:15:00.000Z`);
    assert.equal(night.ends_at, `${year}-02-01T00:15:00.000Z`);
    assert.deepEqual(await ids(january, january), [night.id]);
    assert.deepEqual(await ids(february, february), [morning.id]);
    assert.deepEqual(await ids(january, february), [night.id, morning.id]);
    assert.deepEqual(await ids(`${year}-03-01`, `${year}-03-31`), []);
    for (const query of [{}, { from: january }, { from: february, to: january }, { from: "2027-02-30", to: "2027-03-01" },
      { from: `${year}-01-01`, to: february }, { from: january, to: february, staff_id: "staff-b" },
      { from: [january, february], to: february }]) {
      const refused = await request(api).get("/staff/shifts").set(bearer("staff-a")).query(query).expect(400);
      assert.equal(typeof refused.body.error, "string");
    }
  });

  it("accepts only active staff accounts and valid details", async () => {
    for (const staff_id of ["admin", "dietitian", "client", "nobody"]) {
      const refused = await create(`for-${staff_id}`, shift({ staff_id })).expect(400);
      assert.match(refused.body.error, /active staff account/);
    }
    const existing = await saved("r-1");
    await db.doc("users/staff-b").update({ account_status: "inactive" });
    await create("inactive", shift({ staff_id: "staff-b" })).expect(400);
    await update(existing.id, { ...shift({ staff_id: "staff-b" }), revision: 1 }).expect(400);
    for (const content of [shift({ date: "2027-02-30" }), shift({ shift_type: "afternoon" }),
      shift({ starts_at: "2027-01-01T00:00:00Z" }), shift({ status: "cancelled" })]) {
      await create("bad", content).expect(400);
    }
    await create("bad id!").expect(400);
    await update(existing.id, shift()).expect(400);
    await update(existing.id, { ...shift(), revision: 1, created_by_id: "x" }).expect(400);
    for (const query of [{}, { from: inDays(1), to: inDays(0) }, { from: inDays(0), to: inDays(31) },
      { from: inDays(0), to: inDays(1), extra: "1" }]) {
      await request(api).get("/admin/staff-shifts").set(bearer("admin")).query(query).expect(400);
    }
    // Someone deactivated later stays on the schedule, clearly marked, until an admin acts.
    await db.doc("users/staff-a").update({ account_status: "inactive" });
    assert.equal((await list())[0]!.staff_active, false);
  });
});
