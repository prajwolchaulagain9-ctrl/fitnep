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
(authHost && firestoreHost ? describe : describe.skip)("Given a care team, when follow-ups change, then only participants can manage the work", () => {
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

  // Regression protection: only the assigned person may complete a follow-up. A repeated request must return
  // the first result, not record it again.
  it("Given a follow-up, when participants create and complete it, then each action runs once and outsiders are denied", async () => {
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
});
