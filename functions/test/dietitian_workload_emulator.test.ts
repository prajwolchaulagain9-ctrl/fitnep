import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { FirebaseAuthVerifier } from "../src/auth";
import { createNotificationApp } from "../src/http_app";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;

/** The work lists behind the dietitian Home (US57): client follow-ups and the consultation agenda. */
(authHost && firestoreHost ? describe : describe.skip)("Dietitian work lists on real Auth and Firestore", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof request>;
  const tokens = new Map<string, string>();
  const created = Timestamp.fromMillis(Date.parse("2026-11-01T00:00:00Z"));
  const bearer = async (uid: string) => {
    if (!tokens.has(uid)) {
      const password = "FitNEP-emulator-test-123!";
      await auth.updateUser(uid, { password });
      const response = await fetch(
        `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`,
        { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }) });
      assert(response.ok);
      tokens.set(uid, (await response.json() as { idToken: string }).idToken);
    }
    return { Authorization: `Bearer ${tokens.get(uid)}` };
  };
  const addClients = async (uids: string[], team: Record<string, unknown>) => {
    const batch = db.batch();
    for (const uid of uids) {
      batch.set(db.doc(`users/${uid}`), { role: "client", account_status: "active", full_name: `Name ${uid}`,
        email: `${uid}@fitnep.test`, created_at: created, updated_at: created });
      batch.set(db.doc(`client_assignments/${uid}`), { active: true, client_id: uid, ...team });
    }
    await batch.commit();
  };
  const followUp = (id: string, fields: Record<string, unknown>) => db.doc(`tasks/${id}`).set({
    kind: "follow_up", status: "open", client_id: "client-a", source: "client", title: "Client follow-up",
    description: `Do ${id}`, due_at: "2026-12-20T04:00:00.000Z", queue: null, assignee_id: null,
    created_by: "staff-a", created_at: "2026-12-01T04:00:00.000Z", completed_by: null, completed_at: null, ...fields });
  const list = async (uid: string) => {
    const response = await api.get("/follow-ups").set(await bearer(uid)).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    return response.body.data.tasks as Record<string, unknown>[];
  };

  before(() => {
    assert.match(authHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    assert.match(firestoreHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    app = initializeApp({ projectId: "demo-fitnep" }, "dietitian-workload");
    auth = getAuth(app); db = getFirestore(app); accounts = new FirestoreAccountService(db, auth);
    api = request(createNotificationApp({ accounts, authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository() }));
  });
  beforeEach(async () => {
    tokens.clear();
    assert((await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" })).ok);
    await resetFirestoreEmulator(firestoreHost!);
    for (const [uid, role] of [["admin", "admin"], ["staff-a", "staff"], ["client-login", "client"],
      ["dietitian-a", "dietitian"], ["dietitian-b", "dietitian"]] as const) {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
    }
    await addClients(["client-a"], { dietitian_id: "dietitian-a", staff_ids: ["staff-a"], team_member_ids: ["staff-a"] });
  });
  after(() => app && deleteApp(app));

  it("lists only open follow-ups the person can complete or created, earliest due first", async () => {
    await followUp("later", { assignee_id: "dietitian-a", due_at: "2026-12-28T04:00:00.000Z" });
    await followUp("first", { assignee_id: "dietitian-a" });
    await followUp("delegated", { assignee_id: "staff-a", created_by: "dietitian-a", due_at: "2026-12-21T04:00:00.000Z" });
    await followUp("queued", { queue: "staff" });
    await followUp("finished", { assignee_id: "dietitian-a", status: "completed" });
    await followUp("other-task", { assignee_id: "dietitian-a", kind: "reminder" });
    const mine = await list("dietitian-a");
    assert.deepEqual(mine.map(task => [task.id, task.can_complete]), [["first", true], ["delegated", false], ["later", true]]);
    assert.deepEqual(Object.keys(mine[0]!).sort(), ["can_complete", "client_name", "description", "due_at", "id", "queue"]);
    assert.deepEqual((await list("staff-a")).map(task => task.id).sort(), ["delegated", "first", "later", "queued"]);
    assert.deepEqual(await list("dietitian-b"), []);
    await api.get("/follow-ups").set(await bearer("client-login")).expect(403);
    await api.get("/follow-ups").expect(401);
  });

  it("creates and completes a follow-up once, and refuses people outside it", async () => {
    const body = { source: "client", description: "Call about lunch", due_at: "2026-12-28T04:00:00.000Z" };
    await api.post("/follow-ups/client-a").set(await bearer("dietitian-a")).send({ ...body, assignee_id: "dietitian-b" }).expect(400);
    await api.post("/follow-ups/client-a").set(await bearer("dietitian-b")).send({ ...body, assignee_id: "dietitian-b" }).expect(403);
    const { id } = (await api.post("/follow-ups/client-a").set(await bearer("staff-a"))
      .send({ ...body, assignee_id: "dietitian-a" }).expect(201)).body.data;
    assert.deepEqual((await list("dietitian-a")).map(task => task.id), [id]);
    // Creating it does not let staff complete the dietitian's work.
    for (const uid of ["staff-a", "dietitian-b", "client-login"]) {
      await api.post(`/follow-ups/${id}/complete`).set(await bearer(uid)).send({}).expect(403);
    }
    const first = await api.post(`/follow-ups/${id}/complete`).set(await bearer("dietitian-a")).send({}).expect(200);
    const again = await api.post(`/follow-ups/${id}/complete`).set(await bearer("dietitian-a")).send({}).expect(200);
    assert.deepEqual(again.body, first.body);
    assert.equal(first.body.data.completed_by, "dietitian-a");
    assert.deepEqual(await list("dietitian-a"), []);
  });

  it("ends a former dietitian's access to follow-ups, without moving them to the new one", async () => {
    await followUp("open-one", { assignee_id: "dietitian-a" });
    await db.doc("client_assignments/client-a").update({ dietitian_id: "dietitian-b" });
    assert.deepEqual(await list("dietitian-a"), []);
    await api.post("/follow-ups/open-one/complete").set(await bearer("dietitian-a")).send({}).expect(403);
    // Reassigning follow-ups is not a feature: the new dietitian sees nothing they cannot act on.
    assert.deepEqual(await list("dietitian-b"), []);
  });

  it("counts the dietitian's own finished work for the Nepal day and month, once each", async () => {
    const now = Date.parse("2026-12-20T06:00:00Z");
    const today = "2026-12-19T18:15:00.000Z", yesterday = "2026-12-19T18:14:59.999Z";
    const monthStart = "2026-11-30T18:15:00.000Z", lastMonth = "2026-11-30T18:14:59.999Z";
    const batch = db.batch();
    const add = (path: string, data: Record<string, unknown>) => batch.set(db.collection(path).doc(), data);
    const event = (action: string, target: string, at: string, more = {}) => add("audit_events", {
      actor_id: "dietitian-a", action, target_id: target, version: 1, occurred_at: Timestamp.fromDate(new Date(at)), ...more });
    event("intake.information_requested", "client-a", today);
    event("intake.reviewed", "client-a", today); // The same intake version: one review.
    event("intake.reviewed", "client-a", yesterday, { version: 2 });
    event("intake.reviewed", "client-a", lastMonth, { version: 3 });
    event("intake.reviewed", "client-b", today, { actor_id: "dietitian-b" });
    event("plan.submitted", "plan-1", monthStart);
    event("plan.submitted", "plan-1", today, { version: 2 }); // The same plan, sent again.
    event("plan.published", "plan-2", today);
    event("health.read", "client-a", today);
    const visit = (at: string, more = {}) => add("consultations", { client_id: "moved-away", status: "completed",
      completed_by: "dietitian-a", completed_at: Timestamp.fromDate(new Date(at)), ...more });
    visit(today); visit(yesterday); visit(lastMonth); visit(today, { completed_by: "admin" });
    const task = (at: string, more = {}) => add("tasks", { kind: "follow_up", status: "completed", client_id: "client-a",
      completed_by: "dietitian-a", completed_at: at, ...more });
    task(today); task(monthStart); task(lastMonth); task(today, { kind: "reminder" }); task(today, { completed_by: "staff-a" });
    await batch.commit();
    const { dietitianTaskSummary } = await import("../src/dietitian_task_summary");
    const actor = { uid: "dietitian-a", role: "dietitian" as const, roleRevision: 0, displayName: "A" };
    assert.deepEqual(await dietitianTaskSummary(db, actor, "request-1", now), { date: "2026-12-20",
      today: { intake_reviews: 1, consultations: 1, follow_ups: 1, plans_submitted: 1 },
      this_month: { intake_reviews: 2, consultations: 2, follow_ups: 2, plans_submitted: 1 } });
    const viewed = (await db.collection("audit_events").where("action", "==", "dashboard.summary_viewed").get()).docs;
    assert.equal(viewed.length, 1);
    assert(!JSON.stringify(viewed[0]!.data()).includes("client-a"));
  });

  it("serves real completions through the task summary route, to dietitians only", async () => {
    await followUp("mine", { assignee_id: "dietitian-a" });
    await api.post("/follow-ups/mine/complete").set(await bearer("dietitian-a")).send({}).expect(200);
    const response = await api.get("/dietitian/task-summary").set(await bearer("dietitian-a")).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    assert.deepEqual(Object.keys(response.body.data).sort(), ["date", "this_month", "today"]);
    assert.deepEqual(response.body.data.today, { intake_reviews: 0, consultations: 0, follow_ups: 1, plans_submitted: 0 });
    assert.deepEqual(response.body.data.this_month, response.body.data.today);
    const other = await api.get("/dietitian/task-summary").set(await bearer("dietitian-b")).expect(200);
    assert.equal(other.body.data.today.follow_ups, 0);
    for (const uid of ["client-login", "staff-a", "admin"]) await api.get("/dietitian/task-summary").set(await bearer(uid)).expect(403);
    const former = await bearer("dietitian-a");
    await accounts.change({ uid: "admin", role: "admin", roleRevision: 0, displayName: "Admin" }, "dietitian-a", { account_status: "inactive" });
    const refused = await api.get("/dietitian/task-summary").set(former);
    assert([401, 403].includes(refused.status), String(refused.status));
  });

  it("returns the whole agenda of a large caseload", async () => {
    const uids = Array.from({ length: 60 }, (_, index) => `many-${String(index).padStart(2, "0")}`);
    await addClients(uids, { dietitian_id: "dietitian-b", staff_ids: [], team_member_ids: [] });
    const expected = new Set<string>();
    const batch = db.batch();
    for (const [index, uid] of uids.entries()) {
      // 120 for the first ten clients together, then one each.
      for (let visit = 0; visit < (index < 10 ? 12 : 1); visit++) {
        const id = `visit-${uid}-${visit}`;
        expected.add(id);
        batch.set(db.doc(`consultations/${id}`), { client_id: uid, dietitian_id: "dietitian-b", created_by: "dietitian-b", status: "scheduled",
          scheduled_at: Timestamp.fromMillis(Date.parse("2026-12-20T04:00:00Z") + (index * 20 + visit) * 60_000),
          duration_minutes: 30, mode: "video", location: null, notes: null, created_at: created, updated_at: created });
      }
    }
    await batch.commit();
    const rows = (await api.get("/dietitian/consultations").set(await bearer("dietitian-b")).expect(200))
      .body.data.consultations as { id: string; client_name: string; scheduled_at: string }[];
    assert.equal(rows.length, 170);
    assert.deepEqual(new Set(rows.map(row => row.id)), expected);
    assert.equal(rows.find(row => row.id === "visit-many-59-0")!.client_name, "Name many-59");
    const times = rows.map(row => row.scheduled_at);
    assert.deepEqual(times, [...times].sort().reverse());
    // Another dietitian still sees none of them.
    const other = await api.get("/dietitian/consultations").set(await bearer("dietitian-a")).expect(200);
    assert.deepEqual(other.body.data.consultations, []);
  });
});
