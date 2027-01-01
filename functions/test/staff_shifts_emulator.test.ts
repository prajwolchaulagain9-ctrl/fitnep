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
import { shiftWindow } from "../src/staff_shifts";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

// Staff shift schedule: admins manage it, the server enforces it. Fictional
// accounts only.

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
(authHost && firestoreHost ? describe : describe.skip)("Given a staff schedule, when accounts manage shifts, then only current admins can make audited changes", () => {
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
  const events = async () => (await db.collection("audit_events")
    .where("target_type", "==", "staff_shift").get()).docs.map(doc => doc.data());

  // Shifts decide who may check in and when, so every change must be traceable to one admin.
  it("Given an administrator, when they create, list, edit and remove shifts, then each change is audited once", async () => {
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

  // Staff must not be able to plan or remove shifts, their own included, whatever other grants they have.
  it("Given non-admin, signed-out or changed admin accounts, when they manage shifts, then access is denied", async () => {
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
});
