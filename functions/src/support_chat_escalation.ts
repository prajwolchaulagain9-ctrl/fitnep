import { onCall, HttpsError } from "firebase-functions/v2/https";
import { getAuth } from "firebase-admin/auth";
import { getFirestore, FieldValue, Timestamp } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { createHash } from "node:crypto";
import { identifier } from "./account_service";
import { getCurrentAssignment } from "./account_service";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";

const db = getFirestore();
const notificationRepository = new FirestoreNotificationRepository(db);

/**
 * Cloud Function: escalateToDietitian
 *
 * Authorized staff members escalate a client's support conversation to their
 * currently assigned dietitian. All authorization and assignment checks are
 * performed server-side — the Flutter application never supplies a dietitian ID.
 *
 * Input: { clientId: string, reason: string }
 * Output: { escalationId: string, dietitianId: string, conversationId: string }
 */
export const escalateToDietitian = onCall(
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
    if (callerData.role !== "staff" && callerData.role !== "dietitian" && callerData.role !== "admin") {
      throw new HttpsError("permission-denied", "Only care team members can escalate to a dietitian.");
    }
    if (callerData.account_status !== "active") {
      throw new HttpsError("permission-denied", "Account is not active.");
    }

    // 3. Validate input — clientId and reason are required. dietitianId is
    //    never accepted from the client; it is determined server-side.
    const clientId = identifier(request.data.clientId);
    const reason = request.data.reason;
    if (typeof reason !== "string" || reason.trim().length === 0) {
      throw new HttpsError("invalid-argument", "Escalation reason is required.");
    }
    const trimmedReason = reason.trim();

    // 4. Verify the staff member is on the client's care team (server-side
    //    assignment lookup — never trusts client-supplied assignments).
    const assignment = await getCurrentAssignment(db, clientId);
    if (!assignment) {
      throw new HttpsError("not-found", "No active assignment found for this client.");
    }
    const isOnTeam = assignment.team.teamMemberIds.includes(uid);
    if (!isOnTeam) {
      throw new HttpsError("permission-denied", "You are not on this client's care team.");
    }

    // 5. Retrieve the client's current assigned dietitian from the
    //    authoritative database. Never trusts a dietitian ID from Flutter.
    const dietitianId = assignment.team.dietitianId;
    if (!dietitianId) {
      throw new HttpsError("failed-precondition", "No dietitian is assigned to this client.");
    }

    // 6. Verify the assigned dietitian is valid and active.
    const dietitianDoc = await db.collection("users").doc(dietitianId).get();
    if (!dietitianDoc.exists) {
      throw new HttpsError("not-found", "Assigned dietitian account not found.");
    }
    const dietitianData = dietitianDoc.data()!;
    if (dietitianData.role !== "dietitian" || dietitianData.account_status !== "active") {
      throw new HttpsError("failed-precondition", "Assigned dietitian is not active.");
    }

    // 7. Check the client's Support Chat sharing preference.
    const prefsDoc = await db
        .collection("users")
        .doc(clientId)
        .collection("preferences")
        .doc("notifications")
        .get();
    let shareSupportChat = false;
    if (prefsDoc.exists) {
      const prefsData = prefsDoc.data();
      if (prefsData && typeof prefsData["share_support_chat"] === "boolean") {
        shareSupportChat = prefsData["share_support_chat"] === true;
      }
    }
    if (!shareSupportChat) {
      throw new HttpsError("permission-denied", "The client has not enabled Support Chat sharing.");
    }

    // 8. Check for duplicate escalation — if already escalated to the same
    //    dietitian, reject to avoid duplicate records/notifications.
    const conversationRef = db.collection("conversations").doc(clientId);
    const conversationSnapshot = await conversationRef.get();
    if (!conversationSnapshot.exists) {
      throw new HttpsError("not-found", "Support conversation not found.");
    }
    const conversationData = conversationSnapshot.data()!;
    if (conversationData.dietitian_id === dietitianId && conversationData.escalated_at) {
      throw new HttpsError("already-exists", "This conversation is already escalated to the assigned dietitian.");
    }

    // 9. Generate a deterministic escalation ID to prevent duplicates.
    const escalationId = createEscalationId(clientId, uid, trimmedReason);

    // 10. Write escalation information to the existing conversation document.
    //     Does not create a new conversation.
    await conversationRef.update({
      dietitian_id: dietitianId,
      escalated_at: FieldValue.serverTimestamp(),
      escalation_reason: trimmedReason,
      updated_at: FieldValue.serverTimestamp(),
    });

    // 11. Create an immutable escalation audit record.
    await conversationRef.collection("escalation_audit").add({
      conversation_id: clientId,
      client_id: clientId,
      escalating_staff_uid: uid,
      dietitian_uid: dietitianId,
      reason: trimmedReason,
      escalated_at: FieldValue.serverTimestamp(),
      escalation_status: "escalated",
    });

    // 12. Create a notification record for the dietitian (visible in the
    //     notifications UI even if FCM delivery fails).
    const eventKey = `support-chat:escalation:${escalationId}:${dietitianId}`;
    await notificationRepository.createIfAbsent({
      id: escalationId,
      recipientId: dietitianId,
      title: "New Client Support Escalation",
      message: `${callerData.full_name ?? "Support Staff"} has escalated a concern for a client.`,
      type: "message",
      referenceId: clientId,
      eventKey,
      createdAt: new Date().toISOString(),
    });

    // 13. Send FCM notification to the dietitian's device tokens.
    //     Missing or invalid tokens are handled gracefully — the notification
    //     record already exists and will be visible when the dietitian polls.
    const fcmTokens = await getFCMTokens(dietitianId);
    if (fcmTokens.length > 0) {
      try {
        const response = await getMessaging().sendEachForMulticast({
          tokens: fcmTokens,
          notification: {
            title: "New Client Support Escalation",
            body: `${callerData.full_name ?? "Support Staff"} has escalated a concern for a client.`,
          },
          data: {
            conversationId: clientId,
            escalationId,
            type: "support_chat_escalation",
          },
        });
        if (response.failureCount > 0) {
          // Some tokens may be invalid — clean them up.
          for (let i = 0; i < response.responses.length; i++) {
            const responseItem = response.responses[i];
            if (!responseItem?.success) {
              const error = responseItem?.error;
              const errorCode = error?.code;
              if (errorCode === "messaging/invalid-registration-token" ||
                  errorCode === "messaging/registration-token-not-registered") {
                const token = fcmTokens[i];
                if (token) {
                  await db
                      .collection("users")
                      .doc(dietitianId)
                      .collection("fcmTokens")
                      .doc(token)
                      .delete();
                }
              }
            }
          }
        }
      } catch (error) {
        // FCM delivery failure does not fail the escalation — the notification
        // record is already persisted and visible in the notifications UI.
        console.error("FCM delivery failed for escalation", escalationId, error);
      }
    }

    return {
      escalationId,
      dietitianId,
      conversationId: clientId,
    };
  }
);

/**
 * Creates a deterministic escalation ID from clientId, staff UID, and reason.
 * The same inputs always produce the same ID, preventing duplicate escalations.
 */
function createEscalationId(clientId: string, staffUid: string, reason: string): string {
  const data = JSON.stringify([clientId, staffUid, reason]);
  return createHash("sha256").update(data).digest("hex");
}

/**
 * Retrieves the dietitian's FCM device tokens from Firestore.
 * Returns an empty list when no tokens are stored.
 */
async function getFCMTokens(userId: string): Promise<string[]> {
  const snapshot = await db
      .collection("users")
      .doc(userId)
      .collection("fcmTokens")
      .get();
  return snapshot.docs
      .map((doc) => doc.id)
      .filter((token) => typeof token === "string" && token.length > 0);
}
