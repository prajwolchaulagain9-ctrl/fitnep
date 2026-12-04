import assert from "node:assert/strict";
import { before, beforeEach, after, describe, it } from "node:test";
import { getAuth, Auth } from "firebase-admin/auth";
import { getFirestore, Firestore, Timestamp } from "firebase-admin/firestore";
import { initializeApp, deleteApp, App } from "firebase-admin/app";
import request from "supertest";
import { FirestoreAccountService } from "../src/account_service";
import { createNotificationApp } from "../src/http_app";
import { FirestorePrivateRecordsStore } from "../src/firestore_private_records_store";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { AuditUnavailableError } from "../src/audit";
import { ClientAssignmentAlreadyExistsError } from "../src/client_assignment_service";
import { UserRole } from "../src/domain";
import { createFitnepApi, createFitnepDependencies } from "../src/api_factory";
import { PrivateRecordsError } from "../src/private_records";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
suite("RBAC with real Firebase identities, Firestore transactions and rules", () => {
  let app: App, auth: Auth, db: Firestore, accounts: FirestoreAccountService;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }); auth = getAuth(app); db = getFirestore(app);
    const dependencies = createFitnepDependencies(auth, db);
    accounts = dependencies.accounts;
    api = createNotificationApp(dependencies);
  });
  beforeEach(async () => {
    await fetch("http://" + authHost + "/emulator/v1/projects/" + project + "/accounts", { method: "DELETE" });
    await fetch("http://" + dbHost + "/emulator/v1/projects/" + project + "/databases/(default)/documents", { method: "DELETE" });
    tokens = {};
    for (const [uid, role] of [["ceo", "admin"], ["staff", "staff"], ["dietitian", "dietitian"],
      ["client", "client"], ["other", "client"]] as [string, UserRole][]) {
      await auth.createUser({ uid, email: uid + "@fitnep.test", password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await accounts.provision(await auth.getUser(uid));
      if (role === "client") await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
        age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion,
      });
      const signedIn = await fetch("http://" + authHost + "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: uid + "@fitnep.test", password: "Password!123", returnSecureToken: true }),
      });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await activatePackage();
  });
  async function activatePackage() {
    await db.collection("customer_purchases").doc("client").collection("purchases").doc("active-package").set({
      is_active: true, purchased_at: Timestamp.fromMillis(Date.now() - 86_400_000),
      expires_at: Timestamp.fromMillis(Date.now() + 86_400_000),
    });
  }
  after(async () => { await deleteApp(app); });
  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const denied = (response: { status: number; body: { code?: string } }) => {
    assert.equal(response.status, 403); assert.equal(response.body.code, "permission-denied");
  };
  async function extraDietitian(uid: string): Promise<string> {
    await auth.createUser({ uid, email: uid + "@fitnep.test", password: "Password!123", emailVerified: true });
    await auth.setCustomUserClaims(uid, { role: "dietitian" });
    await accounts.provision(await auth.getUser(uid));
    const signedIn = await fetch("http://" + authHost +
      "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: uid + "@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    return (await signedIn.json() as { idToken: string }).idToken;
  }
  const videoBody = (scheduledAt: string) => ({ scheduled_at: scheduledAt, duration_minutes: 30,
    mode: "video", location: "https://meet.example.test/room" });
  // A submitted intake is required before a consultation can be scheduled.
  async function seedSubmittedIntake(clientId: string) {
    await db.doc("client_intakes/" + clientId).set({
      client_id: clientId, version: 1, status: "submitted",
    });
  }
  it("registers a default client role from Firebase identity without accepting client role input", async () => {
    const identity = await auth.createUser({ uid: "new", email: "new@fitnep.test", password: "Password!123" });
    const [first, second] = await Promise.all([accounts.provision(identity), accounts.provision(identity)]);
    assert.equal(first.role, "client"); assert.deepEqual(first, second);
    const data = (await db.collection("users").doc("new").get()).data()!;
    assert.equal(data.role, "client"); assert(data.created_at instanceof Timestamp);
    for (const role of ["", "owner", null, ["client", "admin"]]) {
      await db.collection("users").doc("client").update({ role });
      denied(await request(api).get("/session").set(bearer("client")));
    }
  });

  it("creates a default assignment once and preserves a saved reassignment", async () => {
    const alternate = await auth.createUser({
      uid: "alternate-dietitian", email: "alternate-dietitian@fitnep.test", emailVerified: true,
    });
    await auth.setCustomUserClaims(alternate.uid, { role: "dietitian" });
    await accounts.provision(await auth.getUser(alternate.uid));
    const dependencies = createFitnepDependencies(auth, db);
    const token = tokens.ceo;
    assert.ok(token);
    const admin = await dependencies.authVerifier.verifyIdToken(token);
    const seedAssignment = () => dependencies.clientAssignmentService.assign(
      admin, "client", "dietitian", "seed-assignment", { onlyIfMissing: true },
    );

    assert.equal((await seedAssignment()).dietitianId, "dietitian");
    await request(api).put("/admin/client-assignments/client").set(bearer("ceo"))
      .send({ dietitian_id: alternate.uid }).expect(200);
    const assignment = db.doc("client_assignments/client");
    const reassigned = (await assignment.get()).data();
    assert.equal(reassigned?.dietitian_id, alternate.uid);
    await assert.rejects(seedAssignment, ClientAssignmentAlreadyExistsError);
    assert.deepEqual((await assignment.get()).data(), reassigned);
  });

  it("keeps all hosted photo uploads private and recovers an upload after a lost response", async () => {
    const assets = new Map<string, Buffer>();
    let reads = 0;
    let loseResponse = false;
    const deps = createFitnepDependencies(auth, db, {
      async write(id, bytes) {
        assets.set(id, bytes);
        if (loseResponse) throw new Error("Lost provider response.");
      },
      async read(id) {
        reads++;
        const bytes = assets.get(id);
        if (!bytes) throw new PrivateRecordsError(404, "Photo not found.");
        return bytes;
      },
    });
    const media = request(createNotificationApp(deps));
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kMR8AAAAASUVORK5CYII=", "base64");
    const meal = "/clients/client/records/meal-photos";
    const progress = "/clients/client/records/progress-photos";
    await media.post(meal).set(bearer("client")).type("png").send(png).expect(403);
    assert.equal(assets.size, 0);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: true, shareProgressPhotos: true });
    await media.put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: [] }).expect(200);
    await media.post(meal).set(bearer("other")).type("png").send(png).expect(403);
    await media.post(meal).set(bearer("client")).type("png").send(Buffer.from("not an image")).expect(400);
    assert.equal(assets.size, 0);

    const first = await media.post(meal).set(bearer("client")).type("png").send(png).expect(201);
    const id: string = first.body.data.record.id;
    assert.deepEqual(first.body.data.record.details, { content_type: "image/png" });
    const stored = await db.doc(`client_records/client/meal-photos/${id}`).get();
    assert.equal(stored.get("photo_storage"), "cloudinary");
    assert.equal(stored.get("photo"), undefined);
    assert.deepEqual(assets.get(id), png);
    await media.get(`${meal}/${id}/photo`).set(bearer("other")).expect(403);
    assert.equal(reads, 0);
    const photo = await media.get(`${meal}/${id}/photo`).set(bearer("dietitian"))
      .expect("Cache-Control", "no-store").expect("Content-Type", /image\/png/).expect(200);
    assert.deepEqual(photo.body, png);
    await deps.privacyPreferencesRepository.updateSharing("client", { shareMealPhotos: false });
    await media.get(`${meal}/${id}/photo`).set(bearer("dietitian")).expect(403);
    assert.equal(reads, 1);

    loseResponse = true;
    await media.post(progress).set(bearer("client")).type("png").send(png).expect(503);
    const pending = await db.collection("private_photo_uploads").get();
    assert.equal(pending.size, 1);
    const upload = pending.docs[0]!;
    assert.equal((await media.get(progress).set(bearer("client")).expect(200)).body.data.records.length, 0);
    await upload.ref.update({ retry_at: Timestamp.fromMillis(Date.now() - 1_000) });
    await deps.privateRecordsStore.recoverPhotoUploads();
    assert.equal((await upload.ref.get()).exists, false);
    const recovered = await media.get(`${progress}/${upload.id}/photo`).set(bearer("client")).expect(200);
    assert.deepEqual(recovered.body, png);
  });
  it("rejects clients, staff and dietitians at administrative endpoints and logs all attempts", async () => {
    for (const uid of ["client", "staff", "dietitian"]) {
      denied(await request(api).get("/admin/users").set(bearer(uid)));
      denied(await request(api).patch("/admin/users/other").set(bearer(uid)).send({ role: "admin" }));
      denied(await request(api).get("/admin/audit-logs").set(bearer(uid)));
    }
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 9);
    for (const log of logs.docs) {
      assert.equal(log.get("result"), "DENIED");
      assert(["client", "staff", "dietitian"].includes(log.get("user_id")));
      assert.equal(log.get("current_role"), log.get("user_id"));
      assert(log.get("timestamp") instanceof Timestamp);
      assert(log.get("action")); assert(log.get("resource"));
      assert.equal(JSON.stringify(log.data()).includes(tokens.client!), false);
    }
    await request(api).get("/admin/users").set(bearer("ceo")).expect(200);
    await request(api).get("/admin/audit-logs").set(bearer("ceo")).expect(200);
  });
  it("rejects administrative URL aliases and implicit HEAD requests, and audits every denial", async () => {
    const paths = ["/ADMIN/USERS", "/Admin/Users/", "/ADMIN/USERS/other",
      "/ADMIN/CLIENTS/", "/ADMIN/CLIENTS/client", "/ADMIN/CLIENTS/client/assignment/",
      "/ADMIN/AUDIT-LOGS/"];
    for (const uid of ["client", "staff", "dietitian"]) {
      for (const path of paths) denied(await request(api).get(path).set(bearer(uid)));
      const head = await request(api).head("/ADMIN/AUDIT-LOGS/").set(bearer(uid)).expect(403);
      assert.equal(head.text ?? "", "");
      denied(await request(api).get("/ADMIN/unconfigured-feature/").set(bearer(uid)));
    }
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 3 * (paths.length + 2));
    for (const log of logs.docs) {
      assert.equal(log.get("result"), "DENIED");
      assert.equal(log.get("current_role"), log.get("user_id"));
      assert(log.get("timestamp") instanceof Timestamp);
      assert(log.get("action")); assert(log.get("resource"));
      assert(!JSON.stringify(log.data()).includes("Bearer"));
    }
    assert(logs.docs.some(log => log.get("action") === "view_audit_logs" && log.get("resource") === "authorization_audit"));
    for (const path of paths) await request(api).get(path).set(bearer("ceo")).expect(200);
    await request(api).head("/ADMIN/USERS/").set(bearer("ceo")).expect(200);
  });
  it("allows only admins and explicitly granted staff to read audit metadata", async () => {
    const path = "/admin/audit-events";
    await request(api).get(path).expect(401);
    for (const uid of ["staff", "dietitian", "client"]) {
      await request(api).get(path).set(bearer(uid)).expect(403);
    }
    await request(api).patch("/admin/users/staff").set(bearer("staff")).send({ audit_read: true }).expect(403);
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ audit_read: true }).expect(403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: true }).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: true }).expect(200);
    const response = await request(api).get(path).set(bearer("staff")).expect(200);
    assert.equal(response.headers["cache-control"], "no-store");
    assert.equal(response.body.data.events.filter((event: { status?: string }) => event.status === "audit_read_granted").length, 1);
    const current = await request(api).get("/session").set(bearer("staff")).expect(200);
    assert.equal(current.body.data.account.audit_read, true);
    assert(current.body.data.permissions.includes("view_audit_logs"));
    await request(api).get("/admin/audit-logs").set(bearer("staff")).expect(403);
    await request(api).get("/admin/memberships/pending").set(bearer("staff")).expect(403);
    await request(api).get("/clients/client/records/nutrition-records").set(bearer("staff")).expect(403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ audit_read: false }).expect(200);
    await request(api).get(path).set(bearer("staff")).expect(403);
    await request(api).get(path).set(bearer("ceo")).expect(200);
  });
  it("combines audit filters across tied timestamps and sparse pages in Nepal time", async () => {
    const collection = db.collection("audit_events");
    const batch = db.batch();
    const event = {
      actor_id: "dietitian", actor_name: "Synthetic reviewer", actor_role: "dietitian",
      action: "plan.revised", target_id: "plan-filter-fixture", target_type: "plan",
      client_id: "client", dietitian_id: "dietitian", status: "draft", version: 2,
      outcome: "succeeded", occurred_at: Timestamp.fromDate(new Date("2026-11-26T18:15:00Z")),
      private_fixture_field: "synthetic clinical value",
    };
    const ids = Array.from({ length: 51 }, (_, index) => "event-" + String(index).padStart(3, "0"));
    for (const id of ids) batch.create(collection.doc(id), event);
    for (let i = 0; i < 100; i++) {
      batch.create(collection.doc("distractor-" + String(i).padStart(3, "0")), {
        ...event, actor_id: "other", target_id: "different-plan",
        occurred_at: Timestamp.fromDate(new Date("2026-11-26T19:00:00Z")),
      });
    }
    batch.create(collection.doc("before-boundary"), {
      ...event, occurred_at: Timestamp.fromMillis(event.occurred_at.toMillis() - 1),
    });
    batch.create(collection.doc("after-boundary"), {
      ...event, occurred_at: Timestamp.fromDate(new Date("2026-11-27T18:15:00Z")),
    });
    batch.create(collection.doc("non-plan-target"), {
      ...event, actor_id: "other", target_type: "intake", action: "intake.reviewed",
    });
    await batch.commit();
    const filters = {
      actor_id: "dietitian", client_id: "client", dietitian_id: "dietitian",
      action: "plan.revised", status: "draft", from: "2026-11-27", through: "2026-11-27",
    };
    const search = (query = {}) => request(api).get("/admin/audit-events").set(bearer("ceo")).query(query);
    const sparse = (await search(filters).expect(200)).body.data;
    assert.deepEqual(sparse.events, []);
    assert.equal(sparse.next_cursor, "distractor-000");
    const first = (await search({ ...filters, after: sparse.next_cursor }).expect(200)).body.data;
    const second = (await search({ ...filters, after: first.next_cursor }).expect(200)).body.data;
    const results = [...first.events, ...second.events];
    assert.equal(first.events.length, 50);
    assert.equal(second.next_cursor, null);
    assert.deepEqual(results.map(row => row.id), ids.reverse());
    assert.equal(results[0].occurred_at, "2026-11-26T18:15:00.000Z");
    assert.equal(results[0].actor_name, event.actor_name);
    assert.equal(results[0].version, 2);
    assert(!Object.hasOwn(results[0], "private_fixture_field"));
    const timeline = (await search({
      plan_id: event.target_id, from: filters.from, through: filters.through,
    }).expect(200)).body.data;
    assert.deepEqual(timeline.events.map((row: { target_type: string }) => row.target_type), Array(50).fill("plan"));
    await search({ from: "2026-02-30" }).expect(400);
  });
  it("blocks self escalation and ordinary profile role/status edits", async () => {
    denied(await request(api).patch("/profile/me").set(bearer("client")).send({ role: "admin" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ role: "client" }));
    denied(await request(api).patch("/admin/users/ceo").set(bearer("ceo")).send({ account_status: "inactive" }));
    await request(api).patch("/profile/me").set(bearer("client")).send({ full_name: "Updated Client" }).expect(200);
    assert.equal((await accounts.get("client")).role, "client");
    for (const role of [null, "", "CEO", ["client", "staff"]]) {
      await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role }).expect(400);
    }
  });
  it("applies a role change on the next request using the SAME old ID token and audits before/after", async () => {
    const tokenBefore = tokens.staff;
    denied(await request(api).get("/admin/users").set(bearer("staff")));
    denied(await request(api).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "admin" }).expect(200);
    assert.equal(tokens.staff, tokenBefore);
    await request(api).get("/admin/users").set(bearer("staff")).expect(200);
    await request(api).get("/ADMIN/USERS/").set(bearer("staff")).expect(200);
    await request(api).head("/ADMIN/USERS/").set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "client" }).expect(200);
    denied(await request(api).get("/admin/users").set(bearer("staff")));
    denied(await request(api).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(api).head("/ADMIN/USERS/").set(bearer("staff")).expect(403);
    const session = await request(api).get("/session").set(bearer("staff")).expect(200);
    assert.equal(session.body.data.account.role, "client");
    assert(session.body.data.permissions.includes("manage_own_membership"));
    assert(!session.body.data.permissions.includes("manage_user_roles"));
    const logs = await db.collection("audit_logs").where("result", "==", "ALLOWED").get();
    assert.equal(logs.size, 2);
    const changes = logs.docs.map(doc => doc.data());
    assert(changes.some(row => row.previous_role === "staff" && row.new_role === "admin"));
    assert(changes.some(row => row.previous_role === "admin" && row.new_role === "client"));
    for (const row of changes) { assert.equal(row.user_id, "ceo"); assert.equal(row.record_id, "staff"); assert(row.timestamp instanceof Timestamp); }
  });
  it("deactivation denies the next request and activation restores the account", async () => {
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "inactive" }).expect(200);
    denied(await request(api).get("/session").set(bearer("staff")));
    denied(await request(api).get("/notifications").set(bearer("staff")));
    await request(api).head("/NOTIFICATIONS/").set(bearer("staff")).expect(403);
    const ownDoc = "http://" + dbHost + "/v1/projects/" + project + "/databases/(default)/documents/users/staff";
    assert.equal((await fetch(ownDoc, { headers: bearer("staff") })).status, 403);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ account_status: "active" }).expect(200);
    await request(api).get("/session").set(bearer("staff")).expect(200);
  });
  it("enforces assignment, role revision, owner identity and consent before reading records", async () => {
    const assignment = "/admin/clients/client/assignment";
    await request(api).put(assignment).set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    const assigned = await request(api).get("/clients/assigned").set(bearer("staff")).expect(200);
    assert.deepEqual(assigned.body.data.clients.map((row: { id: string }) => row.id), ["client"]);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    denied(await request(api).get("/clients/other/profile").set(bearer("staff")));
    const path = "/clients/client/records/nutrition-records";
    await request(api).post(path).set(bearer("client")).send({ food_name: "Rice", calories: 250 }).expect(201);
    await request(api).get(path).set(bearer("client")).expect(200);
    for (const uid of ["other", "staff", "ceo", "dietitian"]) denied(await request(api).get(path).set(bearer(uid)));
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_nutrition_records: true }).expect(200);
    await request(api).get(path).set(bearer("dietitian")).expect(200);
    await request(api).get(path).set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian")));
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo")).send({ role: "dietitian" }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian"))); // old assignment remains revoked
    await request(api).put(assignment).set(bearer("ceo")).send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).get(path).set(bearer("dietitian")).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client")).send({ share_nutrition_records: false }).expect(200);
    denied(await request(api).get(path).set(bearer("dietitian")));
  });
  it("enforces record ownership for case variants, trailing slashes and HEAD requests", async () => {
    await request(api).post("/clients/client/records/nutrition-records").set(bearer("client"))
      .send({ food_name: "Rice", calories: 250 }).expect(201);
    for (const path of ["/clients/client/records/nutrition-records/", "/CLIENTS/client/RECORDS/nutrition-records/"]) {
      const owned = await request(api).get(path).set(bearer("client")).expect(200);
      assert.equal(owned.body.data.records.length, 1);
      denied(await request(api).get(path).set(bearer("other")));
      await request(api).head(path).set(bearer("other")).expect(403);
      await request(api).head(path).set(bearer("client")).expect(200);
    }
    const data = { sender_id: "client", recipient_id: "client", assignee_id: "client",
      participant_ids: ["client"], title: "Owned record", body: "Private content" };
    for (const collection of ["payments", "tasks", "conversations", "messages"]) {
      await db.collection(collection).doc("MixedCase_Record").set(data);
      const path = "/" + collection.toUpperCase() + "/MixedCase_Record/";
      await request(api).get(path).set(bearer("client")).expect(200);
      for (const uid of ["other", "staff", "dietitian"]) {
        denied(await request(api).get(path).set(bearer(uid)));
        await request(api).head(path).set(bearer(uid)).expect(403);
      }
    }
  });
  it("invalidates care-team grants after client role/status changes even with unchanged tokens", async () => {
    const assignment = "/admin/clients/client/assignment";
    const team = { dietitian_id: "dietitian", staff_ids: ["staff"] };
    await request(api).put(assignment).set(bearer("ceo")).send(team).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    const records = "/CLIENTS/client/RECORDS/nutrition-records/";
    const profile = "/CLIENTS/client/PROFILE/";
    await request(api).get(records).set(bearer("dietitian")).expect(200);
    await request(api).get(profile).set(bearer("staff")).expect(200);
    const before = { client: tokens.client, staff: tokens.staff, dietitian: tokens.dietitian };
    await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    denied(await request(api).get(records).set(bearer("client")));
    denied(await request(api).get(records).set(bearer("dietitian")));
    await request(api).patch("/admin/users/client").set(bearer("ceo")).send({ role: "client" }).expect(200);
    denied(await request(api).get(records).set(bearer("dietitian")));
    denied(await request(api).get(profile).set(bearer("staff")));
    await request(api).get(records).set(bearer("client")).expect(200);
    await request(api).put(assignment).set(bearer("ceo")).send(team).expect(200);
    await request(api).get(records).set(bearer("dietitian")).expect(200);
    await request(api).get(profile).set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    for (const uid of ["client", "dietitian"]) denied(await request(api).get(records).set(bearer(uid)));
    denied(await request(api).get(profile).set(bearer("staff")));
    assert.deepEqual({ client: tokens.client, staff: tokens.staff, dietitian: tokens.dietitian }, before);
  });
  it("only an assigned dietitian can create/edit plans, and only authorized accounts can read them", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    const path = "/clients/client/diet-plans";
    const fields = { title: "Week one", description: "Daily nutrition plan." };
    for (const uid of ["client", "staff", "ceo"]) denied(await request(api).post(path).set(bearer(uid)).send(fields));
    denied(await request(api).post("/clients/other/diet-plans").set(bearer("dietitian")).send(fields));
    const created = await request(api).post(path).set(bearer("dietitian")).send(fields).expect(201);
    const id = created.body.data.plan.id as string;
    await request(api).patch(path + "/" + id).set(bearer("dietitian")).send({ ...fields, title: "Updated plan" }).expect(200);
    await request(api).get("/diet-plans/" + id).set(bearer("client")).expect(200);
    denied(await request(api).get("/diet-plans/" + id).set(bearer("dietitian")));
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await request(api).get("/DIET-PLANS/" + id + "/").set(bearer("dietitian")).expect(200);
    for (const uid of ["other", "ceo"]) denied(await request(api).get("/diet-plans/" + id).set(bearer(uid)));
    for (const path of ["/clients/client/diet-plans", "/CLIENTS/client/DIET-PLANS/", "/DIET-PLANS/" + id + "/"]) {
      await request(api).get(path).set(bearer("staff")).expect(200);
      await request(api).head(path).set(bearer("staff")).expect(200);
      await request(api).get(path).set(bearer("client")).expect(200);
    }
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: false }).expect(200);
    for (const uid of ["staff", "dietitian"]) {
      denied(await request(api).get("/diet-plans/" + id).set(bearer(uid)));
      denied(await request(api).get(path).set(bearer(uid)));
    }
  });
  it("denies direct Firestore role escalation, other-account reads and audit writes/deletes", async () => {
    const base = "http://" + dbHost + "/v1/projects/" + project + "/databases/(default)/documents/";
    const headers = { ...bearer("client"), "Content-Type": "application/json" };
    assert.equal((await fetch(base + "users/client", { headers })).status, 403);
    const signal = await fetch(base + "account_access/client", { headers });
    assert.equal(signal.status, 200);
    const signalJson = JSON.stringify(await signal.json());
    assert(!signalJson.includes("full_name") && !signalJson.includes("account_status"));
    assert.equal((await fetch(base + "account_access/other", { headers })).status, 403);
    assert.equal((await fetch(base + "users/other", { headers })).status, 403);
    assert.equal((await fetch(base + "users/client?updateMask.fieldPaths=role", { method: "PATCH", headers,
      body: JSON.stringify({ fields: { role: { stringValue: "admin" } } }) })).status, 403);
    const id = (await db.collection("audit_logs").add({ timestamp: Timestamp.now(), result: "DENIED" })).id;
    for (const method of ["GET", "DELETE", "PATCH"]) {
      assert.equal((await fetch(base + "audit_logs/" + id, { method, headers,
        ...(method === "PATCH" ? { body: JSON.stringify({ fields: { result: { stringValue: "ALLOWED" } } }) } : {}) })).status, 403);
    }
    assert.equal((await accounts.get("client")).role, "client");
  });
  it("blocks unverified email accounts from protected data while keeping account provisioning available", async () => {
    await auth.updateUser("client", { emailVerified: false });
    // Force a new sign-in so this is a genuine unverified Firebase token.
    const response = await fetch("http://" + authHost + "/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: "client@fitnep.test", password: "Password!123", returnSecureToken: true }),
    });
    tokens.client = (await response.json() as { idToken: string }).idToken;
    for (const path of ["/session", "/SESSION/", "/PROFILE/ME/"]) {
      await request(api).get(path).set(bearer("client")).expect(200);
    }
    await request(api).patch("/PROFILE/ME/").set(bearer("client")).send({ full_name: "Unverified Client" }).expect(200);
    await request(api).post("/AUTHORIZATION/CHECK/").set(bearer("client")).send({ permission: "view_dashboard" }).expect(200);
    denied(await request(api).post("/AUTHORIZATION/CHECK/").set(bearer("client")).send({ permission: "manage_user_roles" }));
    for (const path of ["/notifications", "/NOTIFICATIONS/", "/CLIENTS/client/RECORDS/nutrition-records/"]) {
      denied(await request(api).get(path).set(bearer("client")));
      await request(api).head(path).set(bearer("client")).expect(403);
    }
  });
  it("the serverless host adapter enforces the same backend permissions", async () => {
    const hosted = createFitnepApi();
    denied(await request(hosted).get("/admin/users").set(bearer("staff")));
    denied(await request(hosted).get("/ADMIN/USERS/").set(bearer("staff")));
    await request(hosted).head("/ADMIN/AUDIT-LOGS/").set(bearer("staff")).expect(403);
    await request(hosted).get("/admin/users").set(bearer("ceo")).expect(200);
    await request(hosted).get("/ADMIN/USERS/").set(bearer("ceo")).expect(200);
  });
  it("audit resources and IDs never copy credential-like paths", async () => {
    const credential = "xkeysib-" + "a".repeat(60);
    denied(await request(api).patch("/admin/users/" + credential).set(bearer("client")).send({ role: "admin" }));
    const logs = await db.collection("audit_logs").get();
    assert.equal(logs.size, 1);
    assert.equal(logs.docs[0]!.get("resource"), "admin_user_management");
    assert.equal(logs.docs[0]!.get("record_id"), null);
    assert(!JSON.stringify(logs.docs[0]!.data()).includes(credential));
  });
  it("checks each workflow's owner fields and restricts financial data to its owner or authorized business admin", async () => {
    const data = { sender_id: "staff", recipient_id: "client", assignee_id: "client",
      participant_ids: ["client", "other"], title: "Protected record", body: "Record details" };
    for (const collection of ["payments", "tasks", "conversations", "messages"]) {
      await db.collection(collection).doc("record").set(data);
    }
    for (const collection of ["payments", "tasks", "conversations"]) {
      denied(await request(api).get("/" + collection + "/record").set(bearer("staff")));
    }
    denied(await request(api).get("/messages/record").set(bearer("staff")));
    denied(await request(api).get("/conversations/record").set(bearer("client"))); // two client owners are ambiguous
    await db.collection("messages").doc("record").update({ client_id: "client" });
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await request(api).get("/messages/record").set(bearer("staff")).expect(200);
    await request(api).get("/payments/record").set(bearer("client")).expect(200);
    await request(api).get("/payments/record").set(bearer("ceo")).expect(200);
  });
  it("allows assignment without a package and rejects stale dietitian grants across both APIs", async () => {
    const legacy = "/admin/clients/client/assignment";
    const current = "/admin/client-assignments/client";
    const team = { dietitian_id: "dietitian", staff_ids: ["staff"] };
    await db.doc("customer_purchases/client/purchases/active-package").delete();
    const eligible = await request(api).get(current + "/eligibility").set(bearer("ceo")).expect(200);
    assert.equal(eligible.body.data.eligibility.package_status, "none");
    assert.equal(eligible.body.data.eligibility.can_assign, true);
    await request(api).put(legacy).set(bearer("ceo")).send(team).expect(200);
    const version = (await db.doc("client_assignments/client").get()).get("version");
    await request(api).put(current).set(bearer("ceo")).send({ dietitian_id: "dietitian" }).expect(200);
    assert.equal((await db.doc("client_assignments/client").get()).get("version"), version);
    assert.deepEqual((await db.doc("client_assignments/client").get()).get("team_member_ids"), ["staff"]);
    await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")).expect(200);
    const counts = async () => (await request(api).get("/admin/client-assignments/dietitian-counts")
      .set(bearer("ceo")).expect(200)).body.data.counts;
    assert.deepEqual(await counts(), { dietitian: 1 });
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    assert.deepEqual(await counts(), {});
    const inactiveProfile = await request(api).get("/admin/clients/client").set(bearer("ceo")).expect(200);
    assert.equal(inactiveProfile.body.data.client.assignedDietitianId, "");
    denied(await request(api).get("/clients/client/profile").set(bearer("staff")));
    await request(api).patch("/admin/users/dietitian").set(bearer("ceo"))
      .send({ account_status: "active" }).expect(200);
    assert.deepEqual(await counts(), {}); // reactivation cannot revive the old grant
    denied(await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")));
    await request(api).put(current).set(bearer("ceo")).send({ dietitian_id: "dietitian" }).expect(200);
    assert.deepEqual(await counts(), { dietitian: 1 });
    assert.deepEqual((await db.doc("client_assignments/client").get()).get("team_member_ids"), []);
    denied(await request(api).get("/clients/client/profile").set(bearer("staff")));
    await request(api).put(legacy).set(bearer("ceo")).send(team).expect(200);
    await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")).expect(200);
    await request(api).get("/clients/client/profile").set(bearer("staff")).expect(200);
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "inactive" }).expect(200);
    assert.deepEqual(await counts(), {});
    denied(await request(api).get("/dietitian/assigned-clients/client").set(bearer("dietitian")));
    await request(api).patch("/admin/users/client").set(bearer("ceo"))
      .send({ account_status: "active" }).expect(200);
    assert.deepEqual(await counts(), {});
  });
  it("saves assignments for inactive clients through both APIs and activates only the saved grant", async () => {
    const legacy = "/admin/clients/other/assignment";
    const current = "/admin/client-assignments/other";
    const status = (account_status: "active" | "inactive") => request(api)
      .patch("/admin/clients/other/status").set(bearer("ceo")).send({ account_status }).expect(200);
    const adminProfile = async () => (await request(api).get("/admin/clients/other")
      .set(bearer("ceo")).expect(200)).body.data.client;
    const dietitianProfile = () => request(api).get("/dietitian/assigned-clients/other").set(bearer("dietitian"));
    const assignDietitian = () => request(api).put(current).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian" }).expect(200);

    await status("inactive");
    await request(api).put(legacy).set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    assert.equal((await adminProfile()).assignedDietitianId, "dietitian");
    denied(await dietitianProfile());
    await request(api).put(legacy).set(bearer("ceo"))
      .send({ dietitian_id: null, staff_ids: [] }).expect(200);
    assert.equal((await adminProfile()).assignedDietitianId, "");

    await assignDietitian();
    const assignment = db.doc("client_assignments/other");
    const version = (await assignment.get()).get("version");
    assert.equal(version, 3);
    await assignDietitian();
    assert.equal((await assignment.get()).get("version"), version);
    assert.equal((await adminProfile()).assignedDietitianId, "dietitian");
    const careTeam = await request(api).get(legacy).set(bearer("ceo")).expect(200);
    assert.equal(careTeam.body.data.assignment.dietitian_id, "dietitian");
    assert.equal((await db.doc(`client_assignment_history/other_v${version}`).get()).get("dietitian_id"), "dietitian");
    denied(await dietitianProfile());

    await status("active");
    await dietitianProfile().expect(200);
    await status("inactive");
    await assignDietitian();
    for (const role of ["staff", "client"]) {
      await request(api).patch("/admin/users/other").set(bearer("ceo")).send({ role }).expect(200);
    }
    await status("active");
    assert.equal((await adminProfile()).assignedDietitianId, "");
    denied(await dietitianProfile());
  });
  it("audits plans and conversations before returning content and revokes stale support grants", async () => {
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await db.doc("client_assignments/client").update({
      team_member_ids: ["staff", "ceo"], team_member_role_revisions: { staff: 0, ceo: 0 },
    });
    await request(api).patch("/privacy/preferences").set(bearer("client"))
      .send({ share_nutrition_records: true }).expect(200);
    await db.doc("diet_plans/plan").set({ client_id: "client", title: "Clinical plan", description: "Sensitive plan details" });
    await db.doc("conversations/thread").set({ client_id: "client",
      participant_ids: ["client", "dietitian", "staff", "ceo"], body: "Sensitive conversation" });
    const paths = ["/clients/client/diet-plans", "/diet-plans/plan", "/conversations/thread"];
    for (const uid of ["client", "dietitian", "staff", "ceo"]) {
      for (const path of paths) {
        const result = await request(api).get(path).set(bearer(uid)).expect(200);
        const events = await db.collection("audit_events").where("correlation_id", "==", result.headers["x-request-id"]).get();
        assert.equal(events.size, 1);
        const event = events.docs[0]!;
        assert.equal(event.get("actor_id"), uid);
        assert.equal(event.get("action"), "health.read");
        assert.equal(event.get("client_id"), "client");
        assert(!JSON.stringify(event.data()).includes("Sensitive"));
        if (path === paths[0]) assert.deepEqual(event.get("record_ids"), ["plan"]);
      }
    }
    for (const path of paths) denied(await request(api).get(path).set(bearer("other")));
    const dependencies = createFitnepDependencies(auth, db);
    const unavailable = createNotificationApp({ ...dependencies,
      privateRecordsStore: new FirestorePrivateRecordsStore(db, dependencies.privacyPreferencesRepository, {
        appendInTransaction() { throw new AuditUnavailableError(); },
      }),
    });
    const successfulReads = await db.collection("audit_events").where("action", "==", "health.read").get();
    for (const path of paths) {
      const result = await request(unavailable).get(path).set(bearer("staff")).expect(503);
      assert(!JSON.stringify(result.body).includes("Sensitive"));
    }
    assert.equal((await db.collection("audit_events").where("action", "==", "health.read").get()).size, successfulReads.size);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "client" }).expect(200);
    await request(api).patch("/admin/users/staff").set(bearer("ceo")).send({ role: "staff" }).expect(200);
    for (const path of paths) denied(await request(api).get(path).set(bearer("staff")));
    await db.doc("privacy_acceptances/client").update({ policy_version: "1" });
    for (const uid of ["dietitian", "ceo"]) {
      for (const path of paths) denied(await request(api).get(path).set(bearer(uid)));
    }
    await request(api).get(paths[1]!).set(bearer("client")).expect(200);
  });
  it("previews and applies migration without overwriting existing roles", async () => {
    await auth.createUser({ uid: "legacy", email: "legacy@fitnep.test", password: "Password!123" });
    await auth.setCustomUserClaims("legacy", { role: "staff" });
    const execute = promisify(execFile);
    const preview = await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project]);
    assert.match(preview.stdout, /"mode":"preview"/);
    assert.equal((await db.collection("users").doc("legacy").get()).exists, false);
    const applied = await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project, "--apply"]);
    assert.match(applied.stdout, /"migrated":1/);
    assert.equal((await accounts.get("legacy")).role, "staff");
    assert.equal((await accounts.get("ceo")).role, "admin");
    await assert.rejects(execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project,
      "--apply", "--bootstrap-admin=client"]));
    assert.equal((await accounts.get("client")).role, "client");
    await db.collection("users").doc("ceo").update({ role: "client" });
    await execute(process.execPath, ["scripts/migrate-rbac.cjs", "--project=" + project,
      "--apply", "--bootstrap-admin=client"]);
    assert.equal((await accounts.get("client")).role, "admin");
    assert.equal((await accounts.get("ceo")).role, "client");
  });
  it("serves onboarding progress to the client and only their assigned staff", async () => {
    const own = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    const progress = own.body.data.onboarding;
    assert.deepEqual(progress.steps.map((step: { key: string }) => step.key),
      ["registration", "package", "payment", "intake", "consultation", "plan"]);
    assert.deepEqual(progress.steps.map((step: { state: string }) => step.state),
      ["completed", "completed", "completed", "not_started", "not_started", "not_started"]);
    assert.equal(progress.current_step, "intake");
    assert.equal(progress.completed_count, 3);
    assert.equal(progress.total, 6);

    for (const uid of ["dietitian", "staff", "ceo"]) {
      denied(await request(api).get("/onboarding/me").set(bearer(uid)));
    }
    denied(await request(api).get("/clients/client/onboarding").set(bearer("dietitian")));
    denied(await request(api).get("/clients/client/onboarding").set(bearer("client")));

    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    denied(await request(api).get("/clients/client/onboarding").set(bearer("other")));
    for (const uid of ["dietitian", "staff"]) {
      const assigned = await request(api).get("/clients/client/onboarding").set(bearer(uid)).expect(200);
      const steps = assigned.body.data.onboarding.steps;
      assert.equal(assigned.body.data.onboarding.current_step, "intake");
      assert.equal(steps[3].state, "not_started");
      assert.equal(steps[3].redacted, true);
      assert.equal(steps[5].redacted, true);
    }
  });
  it("schedules and cancels consultations for the care team", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/dietitian").update({ full_name: "Assigned Dietitian" });
    const scheduledAt = new Date(Date.now() + 2 * 86_400_000).toISOString();
    const body = { scheduled_at: scheduledAt, duration_minutes: 45, mode: "video",
      location: "https://meet.example.test/room", notes: "Bring your intake notes." };

    denied(await request(api).post("/clients/client/consultations").set(bearer("staff")).send(body));
    denied(await request(api).post("/clients/client/consultations").set(bearer("other")).send(body));
    const past = await request(api).post("/clients/client/consultations").set(bearer("dietitian"))
      .send({ ...body, scheduled_at: new Date(Date.now() - 3_600_000).toISOString() });
    assert.equal(past.status, 400);

    const created = await request(api).post("/clients/client/consultations").set(bearer("dietitian"))
      .send(body).expect(201);
    const consultation = created.body.data.consultation;
    assert.equal(consultation.status, "scheduled");
    assert.equal(consultation.mode, "video");
    assert.equal(consultation.duration_minutes, 45);
    assert.equal(consultation.dietitian_name, "Assigned Dietitian");

    const own = await request(api).get("/consultations/me").set(bearer("client")).expect(200);
    assert.equal(own.body.data.consultations.length, 1);
    assert.equal(own.body.data.consultations[0].id, consultation.id);
    assert.equal(own.body.data.consultations[0].dietitian_name, "Assigned Dietitian");
    denied(await request(api).get("/consultations/me").set(bearer("dietitian")));
    denied(await request(api).get("/clients/client/consultations").set(bearer("staff")));
    const admin = await request(api).get("/clients/client/consultations").set(bearer("ceo")).expect(200);
    assert.equal(admin.body.data.consultations.length, 1);
    const assigned = await request(api).get("/clients/client/consultations").set(bearer("dietitian")).expect(200);
    assert.equal(assigned.body.data.consultations.length, 1);

    const detail = await request(api).get("/consultations/" + consultation.id)
      .set(bearer("client")).expect(200);
    assert.equal(detail.body.data.consultation.id, consultation.id);
    assert.equal(detail.body.data.consultation.dietitian_name, "Assigned Dietitian");
    await request(api).get("/consultations/" + consultation.id).set(bearer("dietitian")).expect(200);
    await request(api).get("/consultations/" + consultation.id).set(bearer("ceo")).expect(200);
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("other")));
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("staff")));
    await request(api).get("/consultations/missing-consultation").set(bearer("client")).expect(404);

    const progress = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(progress.body.data.onboarding.steps[4].state, "completed");

    const rescheduledAt = new Date(Date.now() + 3 * 86_400_000).toISOString();
    const rescheduled = await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("dietitian")).send({ ...body, scheduled_at: rescheduledAt }).expect(200);
    assert.equal(rescheduled.body.data.consultation.scheduled_at, rescheduledAt);
    const notifications = await db.collection("notifications").where("recipient_id", "==", "client").get();
    assert.equal(notifications.docs.filter(doc => doc.get("type") === "consultation").length, 2);

    const cancelled = await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);
    assert.equal(cancelled.body.data.consultation.status, "cancelled");
    const after = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(after.body.data.onboarding.steps[4].state, "not_started");
    denied(await request(api).patch("/consultations/" + consultation.id)
      .set(bearer("staff")).send({ status: "cancelled" }));
    // A cancelled consultation is still readable by its owner, while an
    // unassigned dietitian can no longer open it.
    await request(api).get("/consultations/" + consultation.id).set(bearer("client")).expect(200);
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: null, staff_ids: [] }).expect(200);
    denied(await request(api).get("/consultations/" + consultation.id).set(bearer("dietitian")));
  });
  it("rejects consultation scheduling before the client submits their intake", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    const scheduledAt = new Date(Date.now() + 2 * 86_400_000).toISOString();
    const body = { scheduled_at: scheduledAt, duration_minutes: 45, mode: "video",
      location: "https://meet.example.test/room", notes: "Bring your intake notes." };
    const beforeIntake = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body);
    assert.equal(beforeIntake.status, 409);
    assert.equal(beforeIntake.body.error, "The client has not submitted their intake.");

    // An intake draft is not a submission, so scheduling stays rejected.
    await db.doc("client_intakes/client").set({ client_id: "client", version: 0, status: "draft" });
    const draftOnly = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body);
    assert.equal(draftOnly.status, 409);
    assert.equal(draftOnly.body.error, "The client has not submitted their intake.");

    // Once the intake is submitted, the care team can schedule.
    await db.doc("client_intakes/client").update({ status: "submitted" });
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(body).expect(201);
    assert.equal(created.body.data.consultation.status, "scheduled");
  });
  it("serves a dietitian only the agenda of currently assigned clients", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/dietitian").update({ full_name: "Assigned Dietitian" });
    await db.doc("users/client").update({ full_name: "Client One" });
    const day = 86_400_000;
    const attendance = (offset: number) =>
      videoBody(new Date(Date.now() + offset * day).toISOString());

    const scheduled = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(1)).expect(201);
    const completed = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(2)).expect(201);
    // Completion is only allowed once the appointment has started, so move the
    // stored appointment into the past before closing it.
    await db.doc("consultations/" + completed.body.data.consultation.id).update({
      scheduled_at: Timestamp.fromDate(new Date(Date.now() - 2 * day)),
    });
    await request(api).patch("/consultations/" + completed.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "completed" }).expect(200);
    const cancelled = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian")).send(attendance(3)).expect(201);
    await request(api).patch("/consultations/" + cancelled.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);

    const agenda = await request(api).get("/dietitian/consultations")
      .set(bearer("dietitian")).expect(200);
    const rows = agenda.body.data.consultations as Record<string, unknown>[];
    assert.equal(rows.length, 3);
    assert(rows.every(row => row.client_name === "Client One"));
    assert(rows.every(row => row.location === "https://meet.example.test/room"));
    assert.deepEqual(rows.map(row => row.status).sort(), ["cancelled", "completed", "scheduled"]);
    assert(rows.some(row => row.id === scheduled.body.data.consultation.id));

    for (const uid of ["client", "other", "staff", "ceo"]) {
      denied(await request(api).get("/dietitian/consultations").set(bearer(uid)));
    }

    const secondDietitian = await extraDietitian("agenda-dietitian");
    const empty = await request(api).get("/dietitian/consultations")
      .set({ Authorization: "Bearer " + secondDietitian }).expect(200);
    assert.deepEqual(empty.body.data.consultations, []);

    // Reassigning the client moves the whole agenda to the new dietitian.
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "agenda-dietitian", staff_ids: [] }).expect(200);
    const former = await request(api).get("/dietitian/consultations")
      .set(bearer("dietitian")).expect(200);
    assert.deepEqual(former.body.data.consultations, []);
    const current = await request(api).get("/dietitian/consultations")
      .set({ Authorization: "Bearer " + secondDietitian }).expect(200);
    assert.equal(current.body.data.consultations.length, 3);
  });
  it("lets only the assigned dietitian complete a scheduled consultation", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    const day = 86_400_000;
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + day).toISOString())).expect(201);
    const id: string = created.body.data.consultation.id;
    const secondDietitian = await extraDietitian("completion-dietitian");

    for (const uid of ["client", "staff", "ceo", "other"]) {
      denied(await request(api).patch("/consultations/" + id).set(bearer(uid))
        .send({ status: "completed" }));
    }
    denied(await request(api).patch("/consultations/" + id)
      .set({ Authorization: "Bearer " + secondDietitian }).send({ status: "completed" }));
    const mixed = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed", notes: "Changed with completion" });
    assert.equal(mixed.status, 400);
    await request(api).get("/consultations/" + id).set(bearer("client"))
      .expect(res => assert.equal(res.body.data.consultation.status, "scheduled"));

    // A future appointment cannot be closed before it happens.
    const early = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" });
    assert.equal(early.status, 409);
    assert.equal((await request(api).get("/consultations/" + id).set(bearer("client")))
      .body.data.consultation.status, "scheduled");
    await db.doc("consultations/" + id).update({
      scheduled_at: Timestamp.fromDate(new Date(Date.now() - 3_600_000)),
    });

    const completed = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" }).expect(200);
    assert.equal(completed.body.data.consultation.status, "completed");
    assert.equal(completed.body.data.consultation.completed_by, "dietitian");
    assert.equal(typeof completed.body.data.consultation.completed_at, "string");
    const stored = await db.doc("consultations/" + id).get();
    assert(stored.get("completed_at") instanceof Timestamp);
    assert.equal(stored.get("completed_by"), "dietitian");

    // Completing finishes the consultation step and keeps it finished.
    const progress = await request(api).get("/onboarding/me").set(bearer("client")).expect(200);
    assert.equal(progress.body.data.onboarding.steps[4].state, "completed");

    const repeat = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "completed" });
    assert.equal(repeat.status, 409);
    const cancelCompleted = await request(api).patch("/consultations/" + id)
      .set(bearer("dietitian")).send({ status: "cancelled" });
    assert.equal(cancelCompleted.status, 409);

    // A cancelled consultation can never be marked completed.
    const second = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + 2 * day).toISOString())).expect(201);
    await request(api).patch("/consultations/" + second.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "cancelled" }).expect(200);
    const cancelThenComplete = await request(api).patch("/consultations/" + second.body.data.consultation.id)
      .set(bearer("dietitian")).send({ status: "completed" });
    assert.equal(cancelThenComplete.status, 409);
  });
  it("notifies the client and assigned dietitian once when a consultation is cancelled", async () => {
    await db.doc("client_assignments/client").set({
      active: true, client_id: "client", dietitian_id: "dietitian", staff_ids: ["staff"],
    });
    await seedSubmittedIntake("client");
    await db.doc("users/client").update({ full_name: "Client One" });
    const created = await request(api).post("/clients/client/consultations")
      .set(bearer("dietitian"))
      .send(videoBody(new Date(Date.now() + 86_400_000).toISOString())).expect(201);
    const id: string = created.body.data.consultation.id;

    denied(await request(api).patch("/consultations/" + id).set(bearer("staff"))
      .send({ status: "cancelled" }));
    await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "cancelled" }).expect(200);

    const notifications = await db.collection("notifications").get();
    const cancelled = notifications.docs.filter(doc =>
      doc.get("type") === "consultation" && String(doc.get("event_key")).includes(":cancelled:"));
    assert.equal(cancelled.length, 2);
    const toClient = cancelled.find(doc => doc.get("recipient_id") === "client")!;
    const toDietitian = cancelled.find(doc => doc.get("recipient_id") === "dietitian")!;
    assert.equal(toClient.get("reference_id"), id);
    assert.match(toClient.get("message"), /cancelled/);
    assert.match(toClient.get("message"), /NPT/);
    assert.equal(toDietitian.get("reference_id"), id);
    assert.match(toDietitian.get("message"), /Client One/);
    assert.notEqual(toClient.get("event_key"), toDietitian.get("event_key"));

    // A second cancellation is rejected and never adds another notification.
    const repeat = await request(api).patch("/consultations/" + id).set(bearer("dietitian"))
      .send({ status: "cancelled" });
    assert.equal(repeat.status, 409);
    assert.equal((await db.collection("notifications").get()).size, notifications.size);

    // The cancelled appointment is still reachable from the notification.
    const detail = await request(api).get("/consultations/" + id).set(bearer("client")).expect(200);
    assert.equal(detail.body.data.consultation.status, "cancelled");
    await request(api).get("/consultations/" + id).set(bearer("dietitian")).expect(200);
  });
});
