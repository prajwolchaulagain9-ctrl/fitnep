import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { FirebaseAuthVerifier } from "../src/auth";
import { ClientIntakeService } from "../src/client_intake_service";
import { FirestoreClientIntakeRepository } from "../src/firestore_client_intake_repository";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;

(authHost && firestoreHost ? describe : describe.skip)("Given a dietitian dashboard, when client access changes, then the summary reflects current permissions", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof request>;
  const admin = { uid: "admin", role: "admin" as const, roleRevision: 0, displayName: "Admin" };
  const time = (offsetDays: number) => Timestamp.fromMillis(Date.parse("2026-11-01T00:00:00Z") + offsetDays * 86_400_000);
  // Fictional clients for the dietitian "dietitian". Counted as assigned: all
  // eleven; awaiting review: only "c-submitted"; to prepare: "c-draft" and
  // "c-no-plan" (ready for a plan, latest plan draft or none); returned:
  // only "c-returned". "c-older-submitted" (latest draft), "c-unpaid" and
  // "c-no-consultation" are not ready, and "c-not-shared" does not share.
  const assignedClients = ["c-submitted", "c-older-submitted", "c-draft", "c-returned", "c-approved",
    "c-published", "c-locked", "c-not-shared", "c-no-plan", "c-unpaid", "c-no-consultation"];
  // Ready for a plan: verified package, submitted intake, completed consultation.
  const readyClients = ["c-submitted", "c-draft", "c-returned", "c-approved", "c-published", "c-locked",
    "c-not-shared", "c-no-plan"];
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
    const nextMonth = Timestamp.fromMillis(Date.now() + 30 * 86_400_000);
    for (const uid of [...readyClients, "c-unpaid", "c-no-consultation"]) {
      if (uid !== "c-unpaid") {
        batch.set(db.doc(`customer_purchases/${uid}/purchases/package`),
          { is_active: true, purchased_at: time(0), expires_at: nextMonth });
      }
      batch.set(db.doc(`client_intakes/${uid}`),
        { client_id: uid, status: "submitted", version: 1, submitted_at: time(1), updated_at: time(1) });
      if (uid !== "c-no-consultation") {
        batch.set(db.doc(`consultations/consultation-${uid}`), { client_id: uid, status: "completed",
          completed_by: "dietitian", scheduled_at: time(2), completed_at: time(2) });
      }
    }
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

  const pendingReviews = async (uid: string, query = {}, status = 200) =>
    api.get("/dietitian/pending-intake-reviews").query(query).auth(await token(uid), { type: "bearer" }).expect(status);

  // Each condition alone must end the access at once: the client's consent, an active account and the current
  // assignment.
  it("Given a listed client, when sharing, account access or assignment ends, then the dashboard removes the client", async () => {
    const ids = async () => (await pendingReviews("dietitian")).body.data.reviews.map((row: { client_id: string }) => row.client_id);
    await new FirestorePrivacyPreferencesRepository(db).updateSharing("c-draft", { shareNutritionRecords: false });
    await accounts.change(admin, "c-locked", { account_status: "inactive" });
    await db.doc("client_assignments/c-no-plan").update({ dietitian_id: "other-dietitian" });
    const left = await ids();
    for (const uid of ["c-draft", "c-locked", "c-no-plan", "c-not-shared"]) assert(!left.includes(uid), uid);
    assert.equal(left.length, 6);
    assert.deepEqual((await pendingReviews("other-dietitian")).body.data.reviews
      .map((row: { client_id: string }) => row.client_id), ["c-no-plan"]);
    for (const uid of ["client-login", "staff", "admin"]) await pendingReviews(uid, {}, 403);
    const dietitianToken = await token("dietitian");
    await accounts.change(admin, "dietitian", { account_status: "inactive" });
    const refused = await api.get("/dietitian/pending-intake-reviews").auth(dietitianToken, { type: "bearer" });
    assert([401, 403].includes(refused.status), String(refused.status));
  });
});
