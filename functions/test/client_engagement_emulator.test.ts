import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it, TestContext } from "node:test";
import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Auth, getAuth } from "firebase-admin/auth";
import { Firestore, getFirestore, Timestamp } from "firebase-admin/firestore";
import request from "supertest";

import { createFitnepDependencies } from "../src/api_factory";
import { UserRole } from "../src/domain";
import { createNotificationApp } from "../src/http_app";
import { nepalCalendarDate, nepalOffsetMinutes } from "../src/nepal_time";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "../src/privacy_policy_acceptance";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = "demo-fitnep";
const suite = authHost && dbHost ? describe : describe.skip;
const dayMillis = 86_400_000;
const requestId = (label: string) => `request-${label}`.padEnd(24, "0");

suite("Given client water tracking, when goals or records change, then assignment and ownership rules apply", () => {
  let app: App;
  let auth: Auth;
  let db: Firestore;
  let api: ReturnType<typeof createNotificationApp>;
  let tokens: Record<string, string>;
  let today = "";

  before(() => {
    assert.match(authHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    assert.match(dbHost!, /^(127\.0\.0\.1|localhost):\d+$/);
    app = initializeApp({ projectId: project }, "client-engagement");
    auth = getAuth(app);
    db = getFirestore(app);
  });
  after(async () => { await deleteApp(app); });

  beforeEach(async () => {
    const reset = await fetch(`http://${authHost}/emulator/v1/projects/${project}/accounts`, { method: "DELETE" });
    assert.ok(reset.ok);
    await resetFirestoreEmulator(dbHost!, project);
    const dependencies = createFitnepDependencies(auth, db);
    api = createNotificationApp(dependencies);
    tokens = {};
    const users: [string, UserRole][] = [["ceo", "admin"], ["staff", "staff"], ["dietitian", "dietitian"],
      ["other-dietitian", "dietitian"], ["client", "client"], ["other-client", "client"]];
    for (const [uid, role] of users) {
      const email = `${uid}@fitnep.test`;
      await auth.createUser({ uid, email, password: "Password!123", emailVerified: true });
      await auth.setCustomUserClaims(uid, { role });
      await dependencies.accounts.provision(await auth.getUser(uid));
      if (role === "client") {
        await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid,
          { age: 21, privacy_policy_accepted: true, privacy_policy_version: privacyPolicyVersion });
        await db.doc(`customer_purchases/${uid}/purchases/active-package`).set({ is_active: true,
          purchased_at: Timestamp.fromMillis(Date.now() - 30 * dayMillis),
          expires_at: Timestamp.fromMillis(Date.now() + 30 * dayMillis) });
      }
      const signedIn = await fetch(
        `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo`,
        { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ email, password: "Password!123", returnSecureToken: true }) });
      tokens[uid] = (await signedIn.json() as { idToken: string }).idToken;
    }
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "dietitian", staff_ids: ["staff"] }).expect(200);
    await setSharing(true);
    today = nepalCalendarDate(Date.now());
  });

  const bearer = (uid: string) => ({ Authorization: "Bearer " + tokens[uid] });
  const dateAt = (days: number) => new Date(Date.parse(today) + days * dayMillis).toISOString().slice(0, 10);
  /** A Nepal wall-clock time, `days` from today. */
  const nepal = (days: number, time: string) =>
    Date.parse(`${dateAt(days)}T${time}Z`) - nepalOffsetMinutes * 60_000;
  const setSharing = (share_nutrition_records: boolean) => request(api).patch("/privacy/preferences")
    .set(bearer("client")).send({ share_nutrition_records }).expect(200);

  /** Runs the whole test ten days ago, so it can move past midnight without its sign-in tokens expiring. */
  function tenDaysAgo(context: TestContext) {
    const real = Date.now.bind(Date);
    context.mock.method(Date, "now", () => real() - 10 * dayMillis);
    today = nepalCalendarDate(Date.now());
  }
  /** Runs one step at another time of the backend's clock. */
  async function at<T>(instant: number, run: () => Promise<T>): Promise<T> {
    const previous = Date.now;
    Date.now = () => instant;
    try { return await run(); } finally { Date.now = previous; }
  }

  const water = (amount_ml: number, id: string, uid = "client", clientId = "client") => request(api)
    .post(`/clients/${clientId}/water-intake`).set(bearer(uid)).send({ amount_ml, request_id: requestId(id) });
  const undo = (entry_id: string, uid = "client") => request(api).post("/clients/client/water-intake/undo")
    .set(bearer(uid)).send({ entry_id });
  const tracker = async () => (await request(api).get("/clients/client/water-intake").set(bearer("client"))
    .expect(200)).body.data;
  const target = (target_ml: number, revision: number, uid = "dietitian") => request(api)
    .put("/dietitian/assigned-clients/client/water-target").set(bearer(uid)).send({ target_ml, revision });
  const entries = (date = today) => db.collection(`client_water_intake/client/days/${date}/entries`).get();

  it("Given a client water target, when a dietitian changes it, then only the assigned dietitian can set it for the next Nepal day", async context => {
    tenDaysAgo(context);
    const read = (uid: string) => request(api).get("/dietitian/assigned-clients/client/water-target").set(bearer(uid));
    assert.deepEqual((await read("dietitian").expect(200)).body.data, { today, revision: 0,
      current: { target_ml: 2000, source: "default", effective_from: null }, next: null });
    for (const uid of ["other-dietitian", "staff", "ceo", "client", "other-client"]) {
      await read(uid).expect(403);
      await target(3000, 0, uid).expect(403);
    }
    for (const target_ml of [499, 6001, 2500.5, "2500"]) await target(target_ml as number, 0).expect(400);
    const saved = (await target(2600, 0).expect(200)).body.data;
    assert.deepEqual([saved.revision, saved.current.source, saved.next], [1, "default",
      { target_ml: 2600, effective_from: dateAt(1) }]);
    // Two dietitian windows: the older one is refused instead of overwriting.
    assert.equal((await target(3000, 0).expect(409)).body.code, "target-changed");
    assert.equal((await target(2600, 1).expect(200)).body.data.revision, 1);
    assert.equal((await target(2800, 1).expect(200)).body.data.next.target_ml, 2800);

    const now = await tracker();
    assert.deepEqual([now.target_ml, now.target_source, now.next_target.target_ml], [2000, "default", 2800]);
    await water(1000, "before").expect(201);
    const tomorrow = await at(nepal(1, "09:00:00"), async () => {
      await water(500, "after").expect(201); return tracker();
    });
    assert.deepEqual([tomorrow.target_ml, tomorrow.target_source, tomorrow.next_target], [2800, "dietitian", null]);
    // Today keeps the goal it had.
    assert.deepEqual(tomorrow.week.slice(-2).map((day: { target_ml: number }) => day.target_ml), [2000, 2800]);

    assert.equal((await db.collection("client_water_targets/client/history").get()).size, 2);
    const audits = await db.collection("audit_events").where("action", "==", "water_target.updated").get();
    assert.deepEqual(audits.docs.map(event => event.get("actor_id")), ["dietitian", "dietitian"]);
    // Generated IDs and timestamp digits can coincidentally contain a target amount.
    for (const event of audits.docs) {
      const { id, correlation_id, occurred_at, ...payload } = event.data();
      assert.equal(id, event.id);
      assert.match(correlation_id, /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i);
      assert.ok(occurred_at instanceof Timestamp);
      assert.doesNotMatch(JSON.stringify(payload), /2600|2800/);
    }
    // Without nutrition sharing, or once reassigned, the dietitian loses both.
    await setSharing(false);
    await read("dietitian").expect(403);
    await target(3100, 2).expect(403);
    await setSharing(true);
    await request(api).put("/admin/clients/client/assignment").set(bearer("ceo"))
      .send({ dietitian_id: "other-dietitian", staff_ids: ["staff"] }).expect(200);
    await read("dietitian").expect(403);
    await target(3100, 2).expect(403);
    assert.equal((await read("other-dietitian").expect(200)).body.data.revision, 2);
  });

  // These records are private to the client, whatever they share. Badges are written by the server only, so
  // nobody can award one directly.
  it("Given two clients, when they access water records, goals and badges, then each sees only their own", async () => {
    const saved = await water(250, "own").expect(201);
    for (const uid of ["other-client", "staff", "dietitian", "ceo"]) {
      await request(api).get("/clients/client/water-intake").set(bearer(uid)).expect(403);
      await request(api).get("/clients/client/engagement").set(bearer(uid)).expect(403);
      await water(250, "foreign", uid).expect(403);
      await undo("any-entry", uid).expect(403);
    }
    await request(api).get("/clients/client/engagement").expect(401);
    const base = `http://${dbHost}/v1/projects/${project}/databases/(default)/documents/`;
    for (const path of ["client_engagement/client", "client_engagement/client/badges/hydration_hero",
      `client_engagement/client/days/${today}`, "client_water_targets/client", "client_water_targets/client/history/1",
      `client_water_intake/client/days/${today}`, `client_water_intake/client/requests/${saved.body.data.entry.id}`]) {
      for (const uid of ["client", "dietitian", "staff", "ceo"]) {
        assert.equal((await fetch(base + path, { headers: bearer(uid) })).status, 403, `${uid} read ${path}`);
        assert.equal((await fetch(base + path, { method: "PATCH",
          headers: { ...bearer(uid), "Content-Type": "application/json" },
          body: JSON.stringify({ fields: { status: { stringValue: "earned" } } }) })).status, 403, `${uid} wrote ${path}`);
      }
    }
    // Recording needs the current privacy acceptance, like meals.
    await db.doc("privacy_acceptances/client").delete();
    await water(250, "no-privacy").expect(403);
    assert.equal((await entries()).size, 1);
  });
});
