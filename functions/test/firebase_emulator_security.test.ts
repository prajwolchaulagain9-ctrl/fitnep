import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";

import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { FirestoreAuditWriter } from "../src/audit";
import { FirestoreAccountService, FirestoreAuditStore } from "../src/account_service";
import { FirebaseAuthVerifier } from "../src/auth";
import { FirebaseStaffAccountRepository } from "../src/firebase_staff_account_repository";
import { UserRole } from "../src/domain";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { FirestorePrivacyAcceptanceStore, PrivacyAcceptanceError, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "../src/firestore_privacy_preferences_repository";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { FirestorePackageRepository } from "../src/firestore_package_repository";
import { FirestorePackageService } from "../src/package_membership_service";
import { FirestorePlatformSessionService } from "../src/platform_sessions";
import { FirestorePurchaseRepository } from "../src/firestore_purchase_repository";
import { createNotificationApp } from "../src/http_app";
import { NotificationWorkflowService } from "../src/notification_service";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const projectId = "demo-fitnep";
const privatePhoto = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aN84AAAAASUVORK5CYII=", "base64");
const authEmulatorHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreEmulatorHost = process.env.FIRESTORE_EMULATOR_HOST;
const emulatorDescribe =
  authEmulatorHost === undefined || firestoreEmulatorHost === undefined
    ? describe.skip
    : describe;

emulatorDescribe("Given Firebase accounts, when clients access stored records, then identity and consent restrict access", () => {
  let firebaseApp: App;
  let auth: Auth;
  let firestore: Firestore;
  let repository: FirestoreNotificationRepository;
  let workflows: NotificationWorkflowService;
  let packageRepository: FirestorePackageRepository;
  let purchaseRepository: FirestorePurchaseRepository;
  let api: ReturnType<typeof createNotificationApp>;

  before(() => {
    firebaseApp = initializeApp({ projectId });
    auth = getAuth(firebaseApp);
    firestore = getFirestore(firebaseApp);
    repository = new FirestoreNotificationRepository(firestore);
    packageRepository = new FirestorePackageRepository(firestore);
    purchaseRepository = new FirestorePurchaseRepository(firestore);
    workflows = new NotificationWorkflowService(repository);
    const privacyPreferencesRepository = new FirestorePrivacyPreferencesRepository(firestore);
    const auditWriter = new FirestoreAuditWriter(firestore);
    api = createNotificationApp({
      authVerifier: new FirebaseAuthVerifier(),
      notificationRepository: repository,
      staffAccountRepository: new FirebaseStaffAccountRepository(auth, firestore),
      packageRepository,
      purchaseRepository,
      packageService: new FirestorePackageService(firestore),
      manualVerificationEnabled: true,
      privacyPreferencesRepository,
      privateRecordsStore: new FirestorePrivateRecordsStore(firestore, privacyPreferencesRepository, auditWriter),
      auditWriter,
    });
  });

  beforeEach(async () => {
    await Promise.all([clearAuth(), resetFirestoreEmulator(firestoreEmulatorHost!, projectId)]);
    await Promise.all([
      createAccount(auth, "client-a", "client-a@fitnep.test", "client"),
      createAccount(auth, "client-b", "client-b@fitnep.test", "client"),
      createAccount(
        auth,
        "dietitian-1",
        "dietitian@fitnep.test",
        "dietitian",
      ),
      createAccount(
        auth,
        "admin-1",
        "admin@fitnep.test",
        "admin",
        "FitNep CEO",
      ),
    ]);
  });

  after(async () => {
    await deleteApp(firebaseApp);
  });

  // The app writes these settings straight to Firestore, so the rules are the only protection against other
  // accounts and invalid values.
  it("Given reminder preferences, when accounts read or merge them, then only active owners with valid data succeed", async () => {
    await Promise.all([
      firestore.doc("users/client-a").set({ role: "client", account_status: "active" }),
      firestore.doc("users/dietitian-1").set({ role: "dietitian", account_status: "active" }),
    ]);
    const [client, otherClient, dietitian] = await Promise.all([
      signIn("client-a@fitnep.test").then(bearer),
      signIn("client-b@fitnep.test").then(bearer),
      signIn("dietitian@fitnep.test").then(bearer),
    ]);
    const documentRoot = `http://${firestoreEmulatorHost}/v1/projects/${projectId}/databases/(default)/documents/users`;
    const url = `${documentRoot}/client-a/preferences/notifications`;
    const save = (fields: Record<string, unknown>, headers = client, path = url) => {
      const target = new URL(path);
      for (const field of Object.keys(fields)) target.searchParams.append("updateMask.fieldPaths", field);
      return fetch(target, {
        method: "PATCH",
        headers: { ...headers, "Content-Type": "application/json" },
        body: JSON.stringify({ fields }),
      });
    };
    const meal = { meal_reminders_enabled: { booleanValue: true } };
    const weight = { weight_reminders_enabled: { booleanValue: false } };
    const time = { meal_reminder_minutes_before: { integerValue: "30" } };

    assert.equal((await fetch(url, { headers: client })).status, 404);
    assert.equal((await save(meal)).status, 200);
    assert.equal((await save(weight)).status, 200);
    assert.equal((await save(time)).status, 200);
    const saved = await fetch(url, { headers: client });
    assert.equal(saved.status, 200);
    const body = (await saved.json()) as { fields: unknown };
    assert.deepEqual(body.fields, { ...meal, ...weight, ...time });

    assert.equal((await fetch(url)).status, 403);
    assert.equal((await fetch(url, { headers: otherClient })).status, 403);
    assert.equal((await save(weight, otherClient)).status, 403);
    assert.equal((await save(meal, dietitian, `${documentRoot}/dietitian-1/preferences/notifications`)).status, 403);
    assert.equal((await fetch(`${documentRoot}/client-a`, { headers: client })).status, 403);
    assert.equal((await save({ meal_reminder_minutes_before: { integerValue: "20" } })).status, 403);
    assert.equal((await save({ weight_reminders_enabled: { stringValue: "true" } })).status, 403);
    assert.equal((await save({ role: { stringValue: "admin" } })).status, 403);

    await firestore.doc("users/client-a/preferences/notifications").set({
      weight_reminder_schedule: { every_days: 7, first_due_at: new Date("2026-12-20T02:00:00Z") },
      weight_reminder_completed_period: new Date("2026-12-19T18:15:00Z"),
      meal_reminder_revision: 2,
    }, { merge: true });
    assert.equal((await save({ weight_reminder_completed_period: { timestampValue: "2026-12-26T18:15:00Z" } })).status, 403);
    assert.equal((await save({ weight_reminder_schedule: { mapValue: { fields: weight } } })).status, 403);
    assert.equal((await save({ weight_reminders_enabled: { booleanValue: true } })).status, 200);
    assert.equal((await save({ meal_reminder_revision: { integerValue: "3" } })).status, 403);
    const revision = await firestore.doc("users/client-a/preferences/notifications").get();
    assert.equal(revision.get("meal_reminder_revision"), 2);
    assert.equal((await fetch(url, { headers: otherClient })).status, 403);

    await firestore.doc("users/client-a").update({ account_status: "inactive" });
    assert.equal((await fetch(url, { headers: client })).status, 403);
    assert.equal((await save(meal)).status, 403);
  });

  // Weights also go straight to Firestore. The rules must keep them private and refuse a silent overwrite: a
  // replacement has to carry the previous value.
  it("Given daily weights, when accounts access them, then records stay private and only valid owner writes succeed", async () => {
    await Promise.all([
      firestore.doc("users/client-a").set({ role: "client", account_status: "active" }),
      firestore.doc("users/client-b").set({ role: "client", account_status: "active" }),
      firestore.doc("users/dietitian-1").set({ role: "dietitian", account_status: "active" }),
    ]);
    const [client, other, dietitian] = await Promise.all([
      signIn("client-a@fitnep.test").then(bearer),
      signIn("client-b@fitnep.test").then(bearer),
      signIn("dietitian@fitnep.test").then(bearer),
    ]);
    const date = "2026-12-18";
    const time = { timestampValue: "2026-12-18T10:00:00Z" };
    const dateField = { stringValue: date };
    const ownerField = { stringValue: "client-a" };
    const fields = {
      id: dateField, client_id: ownerField, entered_by: ownerField,
      measurement_date: dateField, source: { stringValue: "client" },
      weight_kg: { doubleValue: 72.5 }, sync_status: { stringValue: "synced" },
      created_at: time, updated_at: time,
    };
    const url = `http://${firestoreEmulatorHost}/v1/projects/${projectId}/databases/(default)/documents/clients/client-a/weight_records/${date}`;
    const save = (body: Record<string, unknown>, headers = client) => fetch(url, {
      method: "PATCH",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ fields: body }),
    });

    assert.equal((await save(fields, other)).status, 403);
    assert.equal((await save({ ...fields, source: { stringValue: "staff" } })).status, 403);
    assert.equal((await save(fields)).status, 200);
    assert.equal((await fetch(url, { headers: client })).status, 200);
    assert.equal((await fetch(url, { headers: dietitian })).status, 403);
    assert.equal((await fetch(url, { headers: other })).status, 403);
    assert.equal((await fetch(url.slice(0, -(date.length + 1)), { headers: client })).status, 200);
    assert.equal((await save({ ...fields, weight_kg: { doubleValue: 73 } })).status, 403);
    assert.equal((await save({ ...fields, weight_kg: { doubleValue: 73 }, replaced_at: time,
      previous_weight_kg: fields.weight_kg })).status, 200);
    await firestore.doc("users/client-a").update({ account_status: "inactive" });
    assert.equal((await fetch(url, { headers: client })).status, 403);
  });

  // An admin knows the first password, so it opens nothing but the page that replaces it, and it never
  // appears in the history.
  it("Given new staff, when an admin issues an audited temporary password, then access requires a different password", async () => {
    const admin = bearer(await signIn("admin@fitnep.test"));
    const client = bearer(await signIn("client-a@fitnep.test"));
    const directory = "/admin/staff-accounts";
    const passwordPath = "/auth/staff/change-temporary-password";
    const input = {
      request_id: "create-new-manager",
      name: "New Manager",
      email: "manager@fitnep.test",
      role: "admin",
      temporary_password: "TemporaryExample!12",
    };
    await request(api).post(directory).set(client).send(input).expect(403);
    await request(api).post(directory).set(admin).send({ ...input, role: "client" }).expect(400);
    const created = await request(api).post(directory).set(admin).send(input).expect(201);
    const account = created.body.data.account;
    assert.deepEqual(Object.keys(account).sort(), ["email", "is_active", "name", "role", "uid"]);
    const retry = await request(api).post(directory).set(admin).send(input).expect(201);
    assert.deepEqual(retry.body.data.account, account);
    await request(api).post(directory).set(admin)
      .send({ ...input, name: "Different Manager" }).expect(409);
    await request(api).post(directory).set(admin)
      .send({ ...input, request_id: "duplicate-email" }).expect(409);
    assert.equal((await firestore.collection("staff_account_history").get()).size, 1);
    assert.equal((await firestore.collection("staff_password_setup").get()).size, 1);
    assert.equal((await auth.getUser(account.uid)).customClaims?.mustChangePassword, true);

    const temporaryToken = await signIn(input.email, input.temporary_password);
    const temporarySession = bearer(temporaryToken);
    await request(api).get(directory).set(temporarySession).expect(403);
    await request(api).post(directory).set(temporarySession).send(input).expect(403);
    await request(api).post(passwordPath).set(temporarySession)
      .send({ new_password: input.temporary_password }).expect(400);
    const newPassword = "PermanentExample!34";
    const pendingActor = await new FirebaseAuthVerifier().verifyIdToken(temporaryToken);
    const claims = (await auth.getUser(account.uid)).customClaims;
    await auth.setCustomUserClaims(account.uid, { ...claims, staffRoleVersion: "changed-during-setup" });
    const staff = new FirebaseStaffAccountRepository(auth, firestore);
    await assert.rejects(staff.changeTemporaryPassword(pendingActor, newPassword), { status: 403 });
    const refreshedTemporarySession = bearer(await signIn(input.email, input.temporary_password));
    const hosted = createNotificationApp({
      authVerifier: new FirebaseAuthVerifier(auth),
      notificationRepository: repository,
      staffAccountRepository: staff,
      platformSessions: new FirestorePlatformSessionService(firestore, new FirestoreAuditWriter(firestore)),
    });
    await request(hosted).post("/sessions/start").set(refreshedTemporarySession).send({}).expect(403);
    await request(hosted).get(directory).set(refreshedTemporarySession).expect(403);
    await request(hosted).post(passwordPath).set(refreshedTemporarySession)
      .send({ new_password: newPassword }).expect(204);
    await assert.rejects(signIn(input.email, input.temporary_password));
    await request(api).get(directory).set(refreshedTemporarySession).expect(401);
    await auth.updateUser(account.uid, { emailVerified: true });
    const newSession = bearer(await signIn(input.email, newPassword));
    const started = await request(hosted).post("/sessions/start").set(newSession).send({}).expect(200);
    await request(hosted).get(directory).set(newSession)
      .set("X-FitNEP-Session", started.body.data.session_id).expect(200);
    await request(api).get(directory).set(newSession).expect(200);
    await request(api).post(passwordPath).set(newSession)
      .send({ new_password: "DifferentPassword!45" }).expect(403);
    assert.equal((await firestore.collection("staff_password_setup").doc(account.uid).get()).exists, false);

    const audit = await firestore.collection("staff_account_history").where("target_uid", "==", account.uid).get();
    assert.equal(audit.size, 1);
    const entry = audit.docs[0]?.data();
    assert.equal(entry?.actor_uid, "admin-1");
    assert.equal(entry?.action, "created");
    assert.equal(entry?.status, "completed");
    assert(!JSON.stringify(entry).includes(input.temporary_password));
  });

  // Regression protection: someone who left must lose access at once, open sessions included. Reactivating
  // brings back the same account, but never an old session.
  it("Given a staff account, when an admin deactivates and restores it, then sessions are revoked and history survives", async () => {
    const admin = bearer(await signIn("admin@fitnep.test"));
    const directory = "/admin/staff-accounts";
    const historyPath = `${directory}/history`;
    const email = "managed-dietitian@fitnep.test";
    const temporaryPassword = "TemporaryExample!12";
    const created = await request(api).post(directory).set(admin).send({
      request_id: "create-managed-account",
      name: "Managed Account",
      role: "dietitian",
      email,
      temporary_password: temporaryPassword,
    }).expect(201);
    const { uid } = created.body.data.account;
    const pending = bearer(await signIn(email, temporaryPassword));
    const password = "PermanentExample!34";
    await request(api).post("/auth/staff/change-temporary-password").set(pending)
      .send({ new_password: password }).expect(204);
    await auth.updateUser(uid, { emailVerified: true });
    const oldSession = bearer(await signIn(email, password));
    await request(api).get("/notifications").set(oldSession).expect(200);
    await request(api).patch(`${directory}/${uid}`).set(admin)
      .send({ request_id: "rename-managed-account", name: "Managed Dietitian" }).expect(200);

    const statusPath = `${directory}/${uid}/active`;
    const deactivate = { request_id: "disable-managed-account", is_active: false };
    const reactivate = { request_id: "enable-managed-account", is_active: true };
    const noChange = { request_id: "already-active", is_active: true };
    for (const email of ["client-a@fitnep.test", "dietitian@fitnep.test"]) {
      const nonAdmin = bearer(await signIn(email));
      await request(api).patch(statusPath).set(nonAdmin).send(deactivate).expect(403);
      await request(api).get(historyPath).set(nonAdmin).expect(403);
    }
    await request(api).get(historyPath).expect(401);
    await request(api).patch(`${directory}/admin-1/active`).set(admin).send(deactivate).expect(403);
    await request(api).patch(`${directory}/client-a/active`).set(admin).send(deactivate).expect(404);
    await request(api).patch(statusPath).set(admin).send({ ...deactivate, is_active: "false" }).expect(400);

    await request(api).patch(statusPath).set(admin).send(noChange).expect(200);
    const disabled = await request(api).patch(statusPath).set(admin).send(deactivate).expect(200);
    assert.equal(disabled.body.data.account.is_active, false);
    await request(api).get("/packages").set(oldSession).expect(401);
    await assert.rejects(signIn(email, password));
    await request(api).patch(statusPath).set(admin).send(noChange).expect(200);
    assert.equal((await auth.getUser(uid)).disabled, true);
    const restored = await request(api).patch(statusPath).set(admin).send(reactivate).expect(200);
    assert.deepEqual(restored.body.data.account, {
      uid, name: "Managed Dietitian", email, role: "dietitian", is_active: true,
    });
    await request(api).patch(statusPath).set(admin).send(deactivate).expect(200);
    await request(api).get("/packages").set(oldSession).expect(401);
    await request(api).get("/notifications").set(bearer(await signIn(email, password))).expect(200);

    const pagedApi = createNotificationApp({
      authVerifier: new FirebaseAuthVerifier(),
      notificationRepository: repository,
      staffAccountRepository: new FirebaseStaffAccountRepository(auth, firestore, 2),
    });
    const first = (await request(pagedApi).get(historyPath).set(admin).expect(200)).body.data;
    assert.deepEqual(first.entries.map((entry: { action: string }) => entry.action), [
      "reactivated", "deactivated",
    ]);
    assert.equal(first.entries[1].before.is_active, true);
    assert.equal(first.entries[1].after.is_active, false);
    assert.equal(first.entries[1].actor_uid, "admin-1");
    assert.equal(first.entries[1].actor_name, "FitNep CEO");
    assert.equal(first.entries[1].after.uid, uid);
    assert(!Number.isNaN(Date.parse(first.entries[1].completed_at)));
    const second = (await request(pagedApi).get(historyPath)
      .query({ cursor: first.next_cursor }).set(admin).expect(200)).body.data;
    assert.deepEqual(second.entries.map((entry: { action: string }) => entry.action), [
      "updated", "created",
    ]);
    assert.equal(second.next_cursor, null);
    assert(!JSON.stringify([first, second]).includes(temporaryPassword));
    await request(api).get(historyPath).query({ cursor: "." }).set(admin).expect(400);
  });

  // The date is proof of consent, so the server sets it once and later requests cannot move it. Clients under
  // 18 also need a guardian's confirmation.
  it("Given policy acceptance, when clients confirm it, then the server dates it once and minors require guardian confirmation", async () => {
    const acceptanceStore = new FirestorePrivacyAcceptanceStore(firestore);
    const reference = firestore.collection("privacy_acceptances").doc("client-a");
    const form = {
      age: 17,
      privacy_policy_version: privacyPolicyVersion,
      privacy_policy_accepted: true,
    };
    await assert.rejects(acceptanceStore.recordForClient("client-a", form), PrivacyAcceptanceError);
    assert.equal((await reference.get()).exists, false);
    const confirmed = { ...form, guardian_consent_confirmed: true };
    await acceptanceStore.recordForClient("client-a", confirmed);
    const stored = await reference.get();
    assert.equal(stored.get("policy_version"), privacyPolicyVersion);
    assert.equal(stored.get("age_at_acceptance"), 17);
    assert(stored.get("accepted_at") instanceof Timestamp);
    assert(stored.get("guardian_consent_confirmed_at") instanceof Timestamp);
    await acceptanceStore.recordForClient("client-a", confirmed);
    assert.deepEqual((await reference.get()).get("accepted_at"), stored.get("accepted_at"));
  });

  // Withdrawing consent stops new records and care-team reading, but it is not a deletion: the client keeps
  // their own data.
  it("Given existing records, when consent is withdrawn, then new records and dietitian reads stop while data remains", async () => {
    await auth.updateUser("client-a", { emailVerified: true });
    await new FirestorePrivacyAcceptanceStore(firestore).recordForClient("client-a", {
      age: 18,
      privacy_policy_version: privacyPolicyVersion,
      privacy_policy_accepted: true,
    });
    const [clientToken, dietitianToken, adminToken] = await Promise.all([
      signIn("client-a@fitnep.test"), signIn("dietitian@fitnep.test"), signIn("admin@fitnep.test"),
    ]);
    const client = bearer(clientToken);
    const dietitian = bearer(dietitianToken);
    const assignment = firestore.collection("client_assignments").doc("client-a");
    await assignment.set({ active: true, dietitian_id: "dietitian-1" });
    // Old undated activity records stay readable, but nothing can add one (US47 Unit 2A).
    const activity = "/clients/client-a/records/activity-data";
    const oldActivity = firestore.collection("client_records/client-a/activity-data");
    const progress = "/clients/client-a/records/progress-photos";
    const prefs = "/privacy/preferences";
    const sample = { steps: 1000, active_minutes: 30 };
    const photo = privatePhoto;

    const closed = async () => {
      const refused = await request(api).post(activity).set(client).send(sample).expect(410);
      assert.equal(refused.body.code, "activity-upload-closed");
      assert.match(refused.body.error, /activity-days/);
    };
    await closed();
    await request(api).patch(prefs).set(client).send({ share_progress_photos: true }).expect(200);
    await closed();
    for (const token of [dietitianToken, adminToken]) {
      await request(api).post(activity).set(bearer(token)).send(sample).expect(403);
    }
    await request(api).post("/clients/client-b/records/activity-data").set(client).send(sample).expect(403);
    const created = await request(api).post(progress).set(client).type("png").send(photo).expect(201);
    const imagePath = `${progress}/${created.body.data.record.id}/photo`;
    await request(api).get(imagePath).set(dietitian).expect(200).expect("Content-Type", "image/png");
    await request(api).get(imagePath).set(bearer(adminToken)).expect(403);
    assert.equal(await writeSharing("client-a", clientToken, { share_activity_data: true }), 200);
    await closed();
    assert.equal((await oldActivity.get()).size, 0);
    await oldActivity.doc("old-record").set({ details: sample, recorded_at: Timestamp.now() });
    await request(api).get(activity).set(dietitian).expect(200);
    await assignment.update({ dietitian_id: "replacement" });
    await request(api).get(activity).set(dietitian).expect(403);
    await assignment.update({ dietitian_id: "dietitian-1" });

    assert.equal(await writeSharing("client-a", clientToken, {
      share_activity_data: false,
      share_progress_photos: false,
    }), 200);
    await closed();
    await request(api).post(progress).set(client).type("png").send(photo).expect(403);
    assert.equal((await request(api).get(activity).set(dietitian).expect(403)).body.code, "activity-sharing-required");
    await request(api).get(imagePath).set(dietitian).expect(403);
    await request(api).get(imagePath).set(client).expect(200);
    const own = await request(api).get(activity).set(client).expect(200);
    assert.deepEqual(own.body.data.records.map((record: { details: unknown }) => record.details), [sample]);
  });

  // Checks the whole path with real tokens: neither the API nor direct Firestore access may show one client
  // another client's notifications.
  it("Given persisted records, when emulator ID tokens identify callers, then ownership controls access", async () => {
    const [clientAToken, clientBToken, dietitianToken] = await Promise.all([
      signIn("client-a@fitnep.test"),
      signIn("client-b@fitnep.test"),
      signIn("dietitian@fitnep.test"),
    ]);
    const created = await workflows.dietPlanAssigned(
      { uid: "dietitian-1", role: "dietitian" },
      { planId: "plan-emulator", clientId: "client-a" },
    );

    const clientAList = await request(api)
      .get("/notifications")
      .set(bearer(clientAToken));
    const clientBList = await request(api)
      .get("/notifications")
      .set(bearer(clientBToken));
    const clientBDirect = await request(api)
      .get(`/notifications/${created.notification.id}`)
      .set(bearer(clientBToken));
    const clientBMark = await request(api)
      .patch(`/notifications/${created.notification.id}/read`)
      .set(bearer(clientBToken));
    const dietitianList = await request(api)
      .get("/notifications")
      .set(bearer(dietitianToken));
    const directFirestoreRead = await fetch(
      firestoreDocumentUrl(created.notification.id),
      { headers: bearer(clientAToken) },
    );
    const directFirestoreWrite = await fetch(
      firestoreDocumentUrl(created.notification.id),
      {
        method: "PATCH",
        headers: {
          ...bearer(clientAToken),
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          fields: { is_read: { booleanValue: true } },
        }),
      },
    );

    assert.equal(clientAList.status, 200);
    assert.equal(clientAList.body.data.notifications.length, 1);
    assert.equal(clientBList.status, 200);
    assert.deepEqual(clientBList.body.data.notifications, []);
    assert.equal(clientBDirect.status, 403);
    assert.equal(clientBMark.status, 403);
    assert.deepEqual(dietitianList.body.data.notifications, []);
    assert.equal(directFirestoreRead.status, 403);
    assert.equal(directFirestoreWrite.status, 403);
    assert.equal(
      (
        await repository.getForRecipient(
          created.notification.id,
          "client-a",
        )
      )?.isRead,
      false,
    );

    const readAll = await request(api)
      .patch("/notifications/read-all")
      .set(bearer(clientAToken));
    assert.equal(readAll.status, 200);
    assert.equal(readAll.body.data.updated_count, 1);
  });
});

async function createAccount(
  auth: Auth,
  uid: string,
  email: string,
  role: UserRole,
  displayName?: string,
): Promise<void> {
  await auth.createUser({
    uid,
    email,
    password: "Password123!",
    emailVerified: true,
    ...(displayName === undefined ? {} : { displayName }),
  });
  await auth.setCustomUserClaims(uid, { role });
}

async function signIn(email: string, password = "Password123!"): Promise<string> {
  const response = await fetch(
    `http://${authEmulatorHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email,
        password,
        returnSecureToken: true,
      }),
    },
  );
  const body = (await response.json()) as { idToken?: string };
  if (!response.ok || body.idToken === undefined) {
    throw new Error(`Auth emulator sign-in failed: ${response.status}`);
  }
  return body.idToken;
}

async function clearAuth(): Promise<void> {
  const response = await fetch(
    `http://${authEmulatorHost}/emulator/v1/projects/${projectId}/accounts`,
    { method: "DELETE" },
  );
  if (!response.ok) {
    throw new Error(`Could not clear Auth emulator: ${response.status}`);
  }
}

async function writeSharing(
  uid: string,
  token: string,
  choices: Record<string, boolean | string>,
): Promise<number> {
  const database = getFirestore(); const auth = getAuth();
  const accounts = new FirestoreAccountService(database, auth);
  const verifier = new FirebaseAuthVerifier(accounts);
  const actor = await verifier.verifyIdToken(token);
  const audit = new FirestoreAuditWriter(database);
  const sessions = new FirestorePlatformSessionService(database, audit);
  const app = createNotificationApp({ accounts, audit: new FirestoreAuditStore(database), authVerifier: verifier,
    notificationRepository: new FirestoreNotificationRepository(database), platformSessions: sessions,
    privacyPreferencesRepository: new FirestorePrivacyPreferencesRepository(database) });
  // The API, rather than the test, makes the owner/role decision.
  const started = await request(app).post("/sessions/start").set(bearer(token)).send({});
  if (started.status !== 200) return started.status;
  if (uid !== actor.uid) return (await request(app).get(`/clients/${uid}/profile`).set({ ...bearer(token),
    "X-FitNEP-Session": started.body.data.session_id })).status;
  return (await request(app).patch("/privacy/preferences").set({ ...bearer(token),
    "X-FitNEP-Session": started.body.data.session_id }).send(choices)).status;
}

function bearer(token: string): { Authorization: string } {
  return { Authorization: `Bearer ${token}` };
}

function firestoreDocumentUrl(notificationId: string): string {
  return `http://${firestoreEmulatorHost}/v1/projects/${projectId}/databases/(default)/documents/notifications/${notificationId}`;
}
