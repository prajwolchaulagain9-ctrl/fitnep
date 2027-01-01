import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";
import request from "supertest";
import { FirebaseAuthVerifier } from "../src/auth";
import { createFitnepDependencies } from "../src/api_factory";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { createNotificationApp } from "../src/http_app";
import { FirestorePackageService } from "../src/package_membership_service";
import { HostedWorkflowDelivery } from "../src/workflow_delivery";

const projectId = "demo-fitnep";
const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const suite = authHost && firestoreHost ? describe : describe.skip;

suite("Given package checkout, when a client pays and an admin verifies payment, then activation requires verified payment", () => {
  const app = initializeApp({ projectId });
  const db = getFirestore(app);
  const auth = getAuth(app);
  let now = new Date("2026-11-19T06:00:00.000Z");
  const service = new FirestorePackageService(db, () => now);
  const api = createNotificationApp({
    authVerifier: new FirebaseAuthVerifier(), notificationRepository: new FirestoreNotificationRepository(db),
    packageService: service, manualVerificationEnabled: true,
  });
  const basic = { active: true, name: "Basic", duration_days: 30, price_npr: 2500, features: ["Personalized nutrition plan", "Weekly check-ins"] };
  let a: string;
  let b: string;
  let admin: string;
  let staff: string;
  before(async () => {
    for (const [uid, role] of [["package-a", "client"], ["package-b", "client"], ["package-admin", "admin"], ["package-staff", "staff"]] as const) {
      await auth.createUser({ uid, email: `${uid}@example.test`, password: "Password123!", emailVerified: true, displayName: uid });
      await auth.setCustomUserClaims(uid, { role });
    }
    [a, b, admin, staff] = await Promise.all([token("package-a"), token("package-b"), token("package-admin"), token("package-staff")]);
  });
  beforeEach(async () => {
    now = new Date("2026-11-19T06:00:00.000Z");
    await fetch(`http://${firestoreHost}/emulator/v1/projects/${projectId}/databases/(default)/documents`, { method: "DELETE" });
    await db.collection("package_catalog").doc("basic").set(basic);
    await db.collection("package_catalog").doc("inactive").set({ ...basic, active: false });
  });
  after(async () => { await deleteApp(app); });

  // Clients must not set their own price, activate a package without payment, change the catalogue or write
  // to Firestore directly.
  it("Given a client checkout, when the client overrides price, status or identity or bypasses activation, then all attempts fail", async () => {
    for (const extra of [{ client_id: "package-b" }, { price_npr: 1 }, { status: "active" }, { start_at: now.toISOString() }, { recipient_id: "package-b" }]) assert.equal((await choose(a, "invalid-selection-01", extra)).status, 400);
    assert.equal((await choose(admin, "admin-selection-001")).status, 403);
    assert.equal((await request(api).post("/memberships/activate").auth(a, { type: "bearer" })).status, 404);
    for (const [path, body] of [["/packages/basic", { price: 1 }], ["/packages/basic/active", { is_active: false }]] as const) {
      await request(api).patch(path).auth(a, { type: "bearer" }).send(body).expect(403);
    }
    const member = (await choose(a, "secure-selection-01")).body.data.membership;
    const url = `http://${firestoreHost}/v1/projects/${projectId}/databases/(default)/documents/package_memberships/${member.id}`;
    assert.equal((await fetch(url, { headers: { Authorization: `Bearer ${a}` } })).status, 403);
    assert.equal((await fetch(url, { method: "PATCH", headers: { Authorization: `Bearer ${a}`, "Content-Type": "application/json" }, body: JSON.stringify({ fields: { status: { stringValue: "active" } } }) })).status, 403);
  });
  // The full payment path. A proof counts only for its own payment, the reviewer must confirm having checked
  // it, and repeated requests never pay, decide or adjust twice. An adjustment never rewrites the payment.
  it("Given US10/US11 checkout before intake, when proofs, decisions and adjustments repeat, then their results persist", async () => {
    const dependencies = createFitnepDependencies(auth, db);
    let checkoutApi = createNotificationApp(dependencies);
    const apiFor = () => request(checkoutApi);
    const select = (requestId = "checkout-selection-01", packageId = "basic") =>
      apiFor().post("/memberships").set(bearer(a)).send({ package_id: packageId, request_id: requestId });
    const updateOnboarding = (body: object) => apiFor().put("/profile/me/onboarding").set(bearer(a)).send(body);
    const getCheckout = () => apiFor().get("/payments/checkout").set(bearer(a)).expect(200);
    const profile = await apiFor().get("/profile/me").set(bearer(a)).expect(200);
    assert.equal(profile.body.data.onboarding.status, "required");
    await apiFor().post("/purchases").set(bearer(a)).send({ package_id: "basic", request_id: "checkout-old-purchase" }).expect(409);
    assert.equal((await getCheckout()).body.data.checkout, null);
    const selected = (await select().expect(200)).body.data.membership;
    const alias = await select("checkout-retry-00001").expect(200);
    assert.equal(alias.body.data.membership.id, selected.id);
    await apiFor().post(`/admin/memberships/${selected.id}/verify-payment`).set(bearer(admin)).send({ reference: "BYPASS" }).expect(404);
    const first = (await getCheckout()).body.data.checkout;
    assert.equal(first.amount_npr, 2500);
    assert.match(first.qr_payload, /^FITNEP-TEST-NOT-PAYABLE:/);
    assert.equal((await getCheckout()).body.data.checkout.qr_payload, first.qr_payload);
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jPZkAAAAASUVORK5CYII=", "base64");
    const sendProof = (photo: Buffer, request_id: string, expected_reference: string, membershipId = selected.id) =>
      apiFor().post(`/payments/${membershipId}/proof`).set(bearer(a)).send({
        proof_base64: photo.toString("base64"), content_type: "image/png", request_id, expected_reference,
      });
    await sendProof(Buffer.from("invalid"), "checkout-proof-00001", first.reference).expect(400);
    await sendProof(png, "checkout-proof-00001", "STALE").expect(409);
    const firstProofResponses = await Promise.all([1, 2].map(() => sendProof(png, "checkout-proof-00001", first.reference).expect(200)));
    const firstPayment = firstProofResponses[0]!.body.data.payment;
    assert.deepEqual(firstPayment, firstProofResponses[1]!.body.data.payment);
    assert.equal(firstPayment.status, "pending");
    assert.equal(firstPayment.qr_payload, first.qr_payload);
    assert.equal(firstPayment.proof_digest, undefined);
    const beforeIntake = await apiFor().get("/profile/me").set(bearer(a)).expect(200);
    assert.equal(beforeIntake.body.data.onboarding.status, "required");
    await updateOnboarding({ status: "completed", heightCm: 170, weightKg: 71, expected_client_id: "package-b" }).expect(403);
    await updateOnboarding({ status: "completed", heightCm: 170, weightKg: 501 }).expect(400);
    await updateOnboarding({ status: "draft", heightCm: 170 }).expect(200);
    const completed = await updateOnboarding({ status: "completed", weightKg: 71 }).expect(200);
    assert.deepEqual(completed.body.data.onboarding, { status: "completed", heightCm: 170, weightKg: 71, bmi: 24.6 });
    const skipped = await apiFor().put("/profile/me/onboarding").set(bearer(b)).send({ status: "skipped" }).expect(200);
    assert.equal(skipped.body.data.onboarding.status, "skipped");
    await db.doc("package_catalog/premium").set({ ...basic, name: "Premium", price_npr: 6250 });
    await select("checkout-selection-02", "premium").expect(409);
    await apiFor().get("/admin/payments").set(bearer(staff)).expect(403);
    const adminFirst = await apiFor().get("/admin/payments").set(bearer(admin)).expect(200);
    assert.equal(adminFirst.body.data.payments[0].id, firstPayment.id);
    await apiFor().patch("/admin/users/package-staff").set(bearer(admin)).send({ payments_verify: true }).expect(200);
    const staffSession = await apiFor().get("/session").set(bearer(staff)).expect(200);
    assert.equal(staffSession.body.data.account.payments_verify, true);
    await apiFor().get("/admin/payments").set(bearer(staff)).expect(200);
    const photoPath = `/payments/${firstPayment.id}/proof`;
    await apiFor().get(photoPath).expect(401);
    await apiFor().get(photoPath).set(bearer(b)).expect(403);
    const reviewerPhoto = await apiFor().get(photoPath).set(bearer(staff)).expect(200);
    assert.deepEqual(reviewerPhoto.body, png);
    assert.equal(reviewerPhoto.headers["cache-control"], "no-store");
    const rejectPath = `/admin/payments/${firstPayment.id}/reject`;
    await apiFor().post(rejectPath).set(bearer(staff)).send({ revision: 1, reason: " " }).expect(400);
    await apiFor().post(rejectPath).set(bearer(staff)).send({ revision: 1, reason: "Please use a clear proof photo." }).expect(200);
    await select("checkout-selection-02", "premium").expect(409);
    const second = (await getCheckout()).body.data.checkout;
    assert.equal(second.payment_status, "rejected");
    assert.notEqual(second.qr_payload, first.qr_payload);
    await sendProof(png, "checkout-proof-00002", second.reference).expect(409);
    const replacement = Buffer.concat([png, Buffer.alloc(36_000, 7)]);
    const paid = (await sendProof(replacement, "checkout-proof-00002", second.reference).expect(200)).body.data.payment;
    await apiFor().post(`/admin/payments/${paid.id}/verify`).set(bearer(staff)).send({ revision: 2 }).expect(400);
    await apiFor().post(`/admin/payments/${firstPayment.id}/verify`).set(bearer(staff))
      .send({ revision: 1, proof_reviewed: true }).expect(409);
    const verify = (id: string, revision: number) => apiFor().post(`/admin/payments/${id}/verify`).set(bearer(staff))
      .send({ revision, proof_reviewed: true });
    const decisions = await Promise.all([1, 2].map(() => verify(paid.id, 2).expect(200)));
    assert.deepEqual(decisions[0]!.body.data, decisions[1]!.body.data);
    const active = decisions[0]!.body.data.membership;
    assert.equal(active.status, "active");
    assert.equal(decisions[0]!.body.data.payment.reviewed_by_name, "package-staff");
    assert.equal((await select("checkout-retry-00001").expect(200)).body.data.membership.id, selected.id);
    const saved = (await db.doc(`payments/${paid.id}`).get()).data();
    const adjustPath = `/admin/payments/${paid.id}/adjustments`;
    const adjustment = { amount_delta_npr: -10.50, reason: "Accounting correction", request_id: "checkout-adjustment-1" };
    await apiFor().post(adjustPath).set(bearer(staff)).send(adjustment).expect(403);
    for (let retry = 0; retry < 2; retry++) await apiFor().post(adjustPath).set(bearer(admin)).send(adjustment).expect(200);
    assert.deepEqual((await db.doc(`payments/${paid.id}`).get()).data(), saved);
    const detail = await apiFor().get(`/payments/${paid.id}`).set(bearer(a)).expect(200);
    assert.equal(detail.body.data.adjustments.length, 1);
    assert.equal(detail.body.data.payment.qr_payload, second.qr_payload);
    const rejected = await apiFor().get(`/payments/${firstPayment.id}`).set(bearer(a)).expect(200);
    assert.equal(rejected.body.data.payment.rejection_reason, "Please use a clear proof photo.");
    const upgrade = (await select("checkout-selection-02", "premium").expect(200)).body.data.membership;
    const upgradeCheckout = (await getCheckout()).body.data.checkout;
    const upgradePayment = (await sendProof(Buffer.concat([png, Buffer.of(8)]), "checkout-proof-00003", upgradeCheckout.reference, upgrade.id)
      .expect(200)).body.data.payment;
    assert.equal(upgradePayment.amount_npr, 6250);
    const scheduled = (await verify(upgradePayment.id, 1).expect(200)).body.data.membership;
    assert.equal(scheduled.status, "scheduled");
    assert.equal(scheduled.start_at, active.end_at);
    await apiFor().patch("/admin/users/package-staff").set(bearer(admin)).send({ payments_verify: false }).expect(200);
    await apiFor().get(photoPath).set(bearer(staff)).expect(403);
    checkoutApi = createNotificationApp(createFitnepDependencies(auth, db));
    await apiFor().get(photoPath).set(bearer(admin)).expect(200);
    const history = await apiFor().get("/payments/me").set(bearer(a)).expect(200);
    assert.equal(history.body.data.payments.length, 3);
    assert.equal(await new HostedWorkflowDelivery(db).drain(), 5);
    assert.equal(await new HostedWorkflowDelivery(db).drain(), 0);
    assert.equal((await db.collection("notifications").where("recipient_id", "==", "package-a").get()).size, 5);
    assert.equal((await db.collection("audit_events").where("action", "==", "payment.verified").get()).size, 2);
    assert.equal((await db.collection("audit_events").where("action", "==", "payment.adjusted").get()).size, 1);
    const paymentUrl = `http://${firestoreHost}/v1/projects/${projectId}/databases/(default)/documents/payments/${paid.id}`;
    assert.equal((await fetch(paymentUrl, { headers: bearer(a) })).status, 403);
    assert.equal((await fetch(paymentUrl, { method: "DELETE", headers: bearer(admin) })).status, 403);
  });
  // Verifying gives access to a paid service, so only admins can do it, a receipt reference is required, and
  // two clicks at the same moment activate it once.
  it("Given manual verification, when an admin retries it, then authentication is required and one atomic change is audited", async () => {
    const selected = (await choose(b, "manual-selection-01")).body.data.membership;
    const path = `/admin/memberships/${selected.id}/verify-payment`;
    assert.equal((await request(api).get("/admin/memberships/pending")).status, 401);
    assert.equal((await request(api).get("/admin/memberships/pending").auth(b, { type: "bearer" })).status, 403);
    const list = await request(api).get("/admin/memberships/pending").auth(admin, { type: "bearer" });
    assert.equal(list.status, 200);
    assert.equal(list.body.data.memberships[0].id, selected.id);
    assert.equal((await request(api).post(path).auth(b, { type: "bearer" }).send({ reference: "RECEIPT-01" })).status, 403);
    assert.equal((await request(api).post(path).auth(admin, { type: "bearer" }).send({ reference: "" })).status, 400);
    assert.equal((await request(api).post(path).auth(admin, { type: "bearer" }).send({ reference: "RECEIPT-01", amount_npr: 1 })).status, 400);
    const responses = await Promise.all([1, 2].map(() => request(api).post(path).auth(admin, { type: "bearer" }).send({ reference: "RECEIPT-01" })));
    assert(responses.every(response => response.status === 200));
    assert.deepEqual(responses[0]!.body.data.membership, responses[1]!.body.data.membership);
    assert.equal(responses[0]!.body.data.membership.status, "active");
    const audit = (await db.collection("payments").doc(`manual_${selected.id}`).get()).data()!;
    assert.equal(audit.method, "manual");
    assert.equal(audit.verified_by, "package-admin");
    assert.equal(audit.verification_reference, "RECEIPT-01");
    assert.equal(audit.recipient_id, "package-b");
    assert.equal(audit.amount_npr, 2500);
    assert.equal((await request(api).post(path).auth(admin, { type: "bearer" }).send({ reference: "RECEIPT-02" })).status, 409);
    assert.deepEqual((await db.collection("payments").doc(`manual_${selected.id}`).get()).data(), audit);
    assert.equal((await request(api).get("/admin/memberships/pending").auth(admin, { type: "bearer" })).body.data.memberships.length, 0);
    const second = await service.select("package-b", "basic", "manual-selection-02");
    const overlap = await request(api).post(`/admin/memberships/${second.id}/verify-payment`).auth(admin, { type: "bearer" }).send({ reference: "OVERLAP-RECEIPT" });
    assert.equal(overlap.status, 409);
    assert.equal((await db.collection("payments").doc(`manual_${second.id}`).get()).exists, false);
    assert.equal((await db.collection("package_memberships").doc(second.id).get()).get("status"), "pending");
  });

  function choose(token: string, id: string, extra = {}) { return request(api).post("/memberships").auth(token, { type: "bearer" }).send({ package_id: "basic", request_id: id, ...extra }); }
});

function bearer(token: string) { return { Authorization: "Bearer " + token }; }

async function token(uid: string): Promise<string> {
  const response = await fetch(`http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ email: `${uid}@example.test`, password: "Password123!", returnSecureToken: true }) });
  const data = await response.json() as { idToken?: string };
  assert(response.ok && data.idToken);
  return data.idToken;
}
