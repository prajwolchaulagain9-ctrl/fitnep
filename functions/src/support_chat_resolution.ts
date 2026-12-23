import { onCall, HttpsError } from "firebase-functions/v2/https";
import { getAuth } from "firebase-admin/auth";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import { createHash } from "node:crypto";
import { identifier } from "./account_service";
import { getCurrentAssignment } from "./account_service";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";

const db = getFirestore();
const notificationRepository = new FirestoreNotificationRepository(db);

/**
 * Cloud Function: resolveEscalation
 *
 * Authorized staff or the assigned dietitian resolves an escalated support
 * conversation. All authorization and record-keeping are performed
 * server-side — the Flutter application never supplies actor information.
 *
 * Input: { conversationId: string, resolutionSummary: string }
 * Output: { resolutionId: string, resolvedByUid: string, conversationId: string }
 */
export const resolveEscalation = onCall(
  { region: "us-central1" },
  async (request) => {
    // 1. Verify the authenticated user's identity.
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User not authenticated.");
    }
    const uid = request.auth.uid;

    // 2. Verify the caller's account from Firestore.
    const callerDoc = await db.collection("users").doc(uid).get();
    if (!callerDoc.exists) {
      throw new HttpsError("not-found", "Caller account not found.");
    }
    const callerData = callerDoc.data()!;
    if (
      callerData.role !== "staff" &&
      callerData.role !== "dietitian" &&
      callerData.role !== "admin"
    ) {
      throw new HttpsError(
        "permission-denied",
        "Only care team members can resolve an escalation.",
      );
    }
    if (callerData.account_status !== "active") {
      throw new HttpsError("permission-denied", "Account is not active.");
    }

    // 3. Validate input — conversationId and resolutionSummary are required.
    const conversationId = identifier(request.data.conversationId);
    const resolutionSummary = request.data.resolutionSummary;
    if (
      typeof resolutionSummary !== "string" ||
      resolutionSummary.trim().length === 0
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Resolution summary is required.",
      );
    }
    const trimmedSummary = resolutionSummary.trim();

    // 4. Verify the conversation exists and is escalated.
    const conversationRef = db.collection("conversations").doc(conversationId);
    const conversationSnapshot = await conversationRef.get();
    if (!conversationSnapshot.exists) {
      throw new HttpsError("not-found", "Support conversation not found.");
    }
    const conversationData = conversationSnapshot.data()!;
    if (conversationData.escalation_status !== "escalated") {
      throw new HttpsError(
        "failed-precondition",
        "This conversation is not currently escalated.",
      );
    }

    // 5. Verify authorization: only assigned staff or assigned dietitian may
    //    resolve an escalation. Clients cannot resolve concerns.
    const clientId = conversationData.client_id;
    const staffId = conversationData.staff_id;
    const dietitianId = conversationData.dietitian_id;

    const isStaff = staffId && uid === staffId;
    const isDietitian = dietitianId && uid === dietitianId;

    if (!isStaff && !isDietitian) {
      throw new HttpsError(
        "permission-denied",
        "Only assigned staff or the assigned dietitian may resolve an escalation.",
      );
    }

    // 6. Generate a deterministic resolution ID to prevent duplicate
    //    audit records from retries.
    const resolutionId = createResolutionId(conversationId, uid);

    // 7. Check whether a resolution audit record already exists (duplicate
    //    prevention for retried requests).
    const existingResolution = await conversationRef
      .collection("escalation_audit")
      .doc(resolutionId)
      .get();
    if (existingResolution.exists) {
      return {
        resolutionId,
        resolvedByUid: uid,
        conversationId,
      };
    }

    // 8. Find the original escalating staff UID from the existing escalation
    //    audit record.
    const escalationAuditSnapshot = await conversationRef
      .collection("escalation_audit")
      .where("escalation_status", "==", "escalated")
      .limit(1)
      .get();
    const escalatingStaffUid =
      escalationAuditSnapshot.docs[0]?.data()?.escalating_staff_uid ?? "";

    // 9. Update the conversation status to resolved.
    await conversationRef.update({
      escalation_status: "resolved",
      updated_at: FieldValue.serverTimestamp(),
    });

    // 10. Create an immutable resolution audit record.
    await conversationRef.collection("escalation_audit").doc(resolutionId).set({
      conversation_id: conversationId,
      client_id: clientId,
      escalating_staff_uid: escalatingStaffUid,
      dietitian_uid: dietitianId ?? "",
      reason: "",
      escalated_at: FieldValue.serverTimestamp(),
      escalation_status: "resolved",
      resolved_by_uid: uid,
      resolved_at: FieldValue.serverTimestamp(),
      resolution_summary: trimmedSummary,
    });

    // 11. Create a notification record for the client.
    const eventKey = `support-chat:resolution:${resolutionId}:${clientId}`;
    await notificationRepository.createIfAbsent({
      id: resolutionId,
      recipientId: clientId,
      title: "Support Chat Escalation Resolved",
      message: `Your support chat escalation has been resolved by ${
        callerData.full_name ?? "a care team member"
      }.`,
      type: "message",
      referenceId: conversationId,
      eventKey,
      createdAt: new Date().toISOString(),
    });

    return {
      resolutionId,
      resolvedByUid: uid,
      conversationId,
    };
  }
);

/**
 * Creates a deterministic resolution ID from conversationId and resolver UID.
 * The same inputs always produce the same ID, preventing duplicate resolution
 * audit records from retried requests.
 */
function createResolutionId(conversationId: string, resolverUid: string): string {
  const data = JSON.stringify([conversationId, resolverUid]);
  return createHash("sha256").update(data).digest("hex");
}
