import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { latestOnboardingPlan } from "../src/assigned_clients";
import { auditActions, FirestoreAuditWriter } from "../src/audit";
import { FirebaseAuthVerifier } from "../src/auth";
import { hasPermission, PermissionDeniedError } from "../src/authorization_policy";
import { ClientIntakeService } from "../src/client_intake_service";
import { dietitianDashboardSummary } from "../src/dietitian_dashboard_summary";
import { AuthenticatedUser } from "../src/domain";
import { endpointAccess } from "../src/endpoint_access";
import { FirestoreClientIntakeRepository } from "../src/firestore_client_intake_repository";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const person = (uid: string, role: AuthenticatedUser["role"]): AuthenticatedUser =>
  ({ uid, role, roleRevision: 0, displayName: uid });

it("maps the summary route to the dietitian-only dashboard permission", () => {
  for (const path of ["/dietitian/dashboard-summary", "/dietitian/dashboard-summary/"]) {
    assert.equal(endpointAccess("GET", path)?.permission, "view_dietitian_dashboard");
  }
  assert.equal(endpointAccess("POST", "/dietitian/dashboard-summary"), null);
  assert.equal(hasPermission("dietitian", "view_dietitian_dashboard"), true);
  for (const role of ["client", "staff", "admin"] as const) {
    assert.equal(hasPermission(role, "view_dietitian_dashboard", true, true, true), false, role);
  }
});

it("refuses client, staff and admin before reading anything or writing an audit event", async () => {
  const db = new Proxy({}, { get() { throw new Error("Firestore must not be read"); } }) as never;
  const audit = { append: async () => { throw new Error("No audit event for a refused role"); } };
  for (const role of ["client", "staff", "admin"] as const) {
    await assert.rejects(dietitianDashboardSummary(db, person(role, role), "request-1", audit), PermissionDeniedError);
  }
});

it("registers one aggregate audit action that carries no client details", () => {
  assert(auditActions.includes("dashboard.summary_viewed"));
  const appended: Record<string, unknown>[] = [];
  const writer = new FirestoreAuditWriter({ collection: () => ({ doc: () => ({ id: "audit-1" }) }) } as never);
  const transaction = { create: (_reference: unknown, data: Record<string, unknown>) => appended.push(data) } as never;
  const dietitian = person("dietitian-a", "dietitian");
  writer.appendInTransaction(transaction, { actor: dietitian, action: "dashboard.summary_viewed",
    targetType: "dietitian_dashboard", targetId: dietitian.uid, dietitianId: dietitian.uid,
    outcome: "succeeded", correlationId: "request-1" });
  assert.equal(appended[0]!.target_type, "dietitian_dashboard");
  assert.equal(appended[0]!.client_id, undefined);
  assert.equal(appended[0]!.record_ids, undefined);
});

it("picks the same latest plan as the Clients list", () => {
  const plan = (id: string, fields: Record<string, unknown>) => ({ id, get: (field: string) => fields[field] });
  const older = plan("b", { status: "submitted", updated_at: "2026-01-01T00:00:00Z" });
  const newer = plan("a", { status: "draft", updated_at: "2026-02-01T00:00:00Z" });
  const published = plan("c", { status: "published", created_at: "2025-12-01T00:00:00Z",
    published_at: "2026-03-01T00:00:00Z" });
  assert.equal(latestOnboardingPlan([older, newer])?.doc, newer);
  assert.equal(latestOnboardingPlan([older, newer, published])?.doc, published);
  assert.equal(latestOnboardingPlan([]), undefined);
});

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;

(authHost && firestoreHost ? describe : describe.skip)("Dietitian dashboard summary on real Auth and Firestore", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof request>;
  const admin = { uid: "admin", role: "admin" as const, roleRevision: 0, displayName: "Admin" };
  const time = (offsetDays: number) => Timestamp.fromMillis(Date.parse("2026-11-01T00:00:00Z") + offsetDays * 86_400_000);
  // Fictional clients for the dietitian "dietitian". Counted as assigned: the
  // first nine; awaiting review: only "c-submitted".
  const assignedClients = ["c-submitted", "c-older-submitted", "c-draft", "c-returned", "c-approved",
    "c-published", "c-locked", "c-not-shared", "c-no-plan"];
  const excludedClients = ["c-inactive", "c-unassigned", "c-stale-client", "c-stale-dietitian", "c-other"];
  const clientName = (uid: string) => `Name ${uid}`;

  async function token(uid: string) {
    const password = "FitNEP-emulator-test-123!";
    await auth.updateUser(uid, { password });
    const response = await fetch(
      `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`,
      { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: `${uid}@fitnep.test`, password, returnSecureToken: true }) },
    );
    assert(response.ok);
    return (await response.json() as { idToken: string }).idToken;
  }
  const summary = async (uid: string, status = 200) =>
    api.get("/dietitian/dashboard-summary").auth(await token(uid), { type: "bearer" }).expect(status);
  const events = async (action: string) =>
    (await db.collection("audit_events").where("action", "==", action).get()).docs.map(doc => doc.data());

  before(() => {
    assert.match(authHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    assert.match(firestoreHost!, /^(localhost|127\.0\.0\.1):\d+$/);
    app = initializeApp({ projectId: "demo-fitnep" }, "dietitian-dashboard-summary");
    auth = getAuth(app); db = getFirestore(app); accounts = new FirestoreAccountService(db, auth);
    api = request(createNotificationApp({
      accounts,
      authVerifier: new FirebaseAuthVerifier(accounts),
      notificationRepository: new InMemoryNotificationRepository(),
      privateRecordsStore: new FirestorePrivateRecordsStore(db, new FirestorePrivacyPreferencesRepository(db)),
      clientIntakeService: new ClientIntakeService(new FirestoreClientIntakeRepository(db)),
    }));
  });
  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/demo-fitnep/accounts`, { method: "DELETE" });
    assert(reset.ok);
    await resetFirestoreEmulator(firestoreHost!);
    for (const [uid, role] of [["admin", "admin"], ["staff", "staff"], ["client-login", "client"],
      ["dietitian", "dietitian"], ["other-dietitian", "dietitian"]] as const) {
      await auth.createUser({ uid, email: `${uid}@fitnep.test`, emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
    }
    const batch = db.batch();
    for (const uid of [...assignedClients, ...excludedClients]) {
      batch.set(db.doc(`users/${uid}`), { role: "client", account_status: uid === "c-inactive" ? "inactive" : "active",
        full_name: clientName(uid), email: `${uid}@fitnep.test`, created_at: time(0), updated_at: time(0) });
      batch.set(db.doc(`client_assignments/${uid}`), {
        active: uid !== "c-unassigned", client_id: uid, team_member_ids: [],
        dietitian_id: uid === "c-other" ? "other-dietitian" : "dietitian",
        ...(uid === "c-stale-client" ? { client_role_revision: 3 } : {}),
        ...(uid === "c-stale-dietitian" ? { dietitian_role_revision: 3 } : {}),
      });
    }
    const plans: [string, string, Record<string, unknown>][] = [
      ["c-submitted", "p1", { status: "submitted", updated_at: time(2) }],
      ["c-submitted", "p0", { status: "published", updated_at: time(1) }],
      ["c-older-submitted", "p2", { status: "submitted", updated_at: time(1) }],
      ["c-older-submitted", "p3", { status: "draft", updated_at: time(2) }],
      ["c-draft", "p4", { status: "draft", updated_at: time(1) }],
      ["c-returned", "p5", { status: "returned", updated_at: time(1) }],
      ["c-approved", "p6", { status: "approved", updated_at: time(1) }],
      ["c-published", "p7", { status: "published", updated_at: time(1) }],
      ["c-locked", "p8", { created_at: time(1), description: "Legacy plan" }],
      ["c-not-shared", "p9", { status: "submitted", updated_at: time(1) }],
      // Excluded clients all have a submitted plan, so only the assignment rules keep them out.
      ...excludedClients.map((uid, index) =>
        [uid, `px${index}`, { status: "submitted", updated_at: time(1) }] as [string, string, Record<string, unknown>]),
    ];
    for (const [clientId, id, fields] of plans) batch.set(db.doc(`diet_plans/${id}`), { client_id: clientId, ...fields });
    await batch.commit();
    const acceptance = new FirestorePrivacyAcceptanceStore(db);
    const sharing = new FirestorePrivacyPreferencesRepository(db);
    for (const uid of [...assignedClients, ...excludedClients]) {
      await acceptance.recordForClient(uid, { age: 30, privacy_policy_accepted: true,
        privacy_policy_version: privacyPolicyVersion });
      await sharing.updateSharing(uid, { shareNutritionRecords: uid !== "c-not-shared" });
    }
  });
  after(() => app && deleteApp(app));

  it("returns only the two counts, for current assignments and submitted latest plans", async () => {
    const response = await summary("dietitian");
    assert.equal(response.headers["cache-control"], "no-store");
    assert.deepEqual(response.body, { data: { assigned_clients: 9, plans_awaiting_review: 1 } });
    for (const uid of [...assignedClients, ...excludedClients]) {
      assert(!response.text.includes(uid), uid);
      assert(!response.text.includes(clientName(uid)), uid);
    }
    // The other dietitian sees only their own client.
    assert.deepEqual((await summary("other-dietitian")).body,
      { data: { assigned_clients: 1, plans_awaiting_review: 1 } });
  });

  it("records one aggregate audit event per request and no per-client health reads", async () => {
    await summary("dietitian");
    await summary("dietitian");
    const viewed = await events("dashboard.summary_viewed");
    assert.equal(viewed.length, 2);
    for (const event of viewed) {
      assert.equal(event.actor_id, "dietitian");
      assert.equal(event.target_type, "dietitian_dashboard");
      assert.equal(event.target_id, "dietitian");
      assert.equal(event.outcome, "succeeded");
      for (const field of ["client_id", "record_ids", "status", "version"]) assert.equal(event[field], undefined, field);
      const text = JSON.stringify(event);
      for (const uid of [...assignedClients, ...excludedClients]) assert(!text.includes(uid), uid);
    }
    assert.equal((await events("health.read")).length, 0);
  });

  it("follows sharing and assignment changes without stored counters", async () => {
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("c-submitted", { shareNutritionRecords: false });
    assert.deepEqual((await summary("dietitian")).body,
      { data: { assigned_clients: 9, plans_awaiting_review: 0 } });
    await accounts.change(admin, "c-draft", { account_status: "inactive" });
    assert.equal((await summary("dietitian")).body.data.assigned_clients, 8);
  });

  it("refuses client, staff, admin and an inactive dietitian", async () => {
    for (const uid of ["client-login", "staff", "admin"]) await summary(uid, 403);
    const dietitianToken = await token("dietitian");
    await accounts.change(admin, "dietitian", { account_status: "inactive" });
    const refused = await api.get("/dietitian/dashboard-summary").auth(dietitianToken, { type: "bearer" });
    assert([401, 403].includes(refused.status), String(refused.status));
    assert.equal((await events("dashboard.summary_viewed")).length, 0);
  });

  it("agrees with the unchanged Clients list on the same data", async () => {
    const counts = (await summary("dietitian")).body.data;
    const list = await api.get("/clients/assigned").auth(await token("dietitian"), { type: "bearer" }).expect(200);
    const rows = list.body.data.clients as { id: string; plan_status: string }[];
    assert.equal(rows.length, counts.assigned_clients);
    assert.deepEqual(rows.map(row => row.id).sort(), [...assignedClients].sort());
    assert.deepEqual(Object.fromEntries(rows.map(row => [row.id, row.plan_status])), {
      "c-submitted": "submitted", "c-older-submitted": "draft", "c-draft": "draft", "c-returned": "returned",
      "c-approved": "approved", "c-published": "locked", "c-locked": "locked", "c-not-shared": "unavailable",
      "c-no-plan": "no_plan",
    });
    assert.equal(rows.filter(row => row.plan_status === "submitted").length, counts.plans_awaiting_review);
  });
});
