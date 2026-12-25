import { randomUUID } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";

/** `resolved`: the dietitian finished it. `closed`: it ended without a resolution. */
export type EscalationStatus = "escalated" | "in_progress" | "resolved" | "closed";
export type EscalationCloseReason = "consent_withdrawn" | "dietitian_changed";

export function escalationStatus(data: DocumentData | undefined): EscalationStatus | null {
  if (!(data?.escalated_at instanceof Timestamp) || typeof data.dietitian_id !== "string") return null;
  const status = data.escalation_status;
  if (status === undefined || status === "escalated") return "escalated";
  // A value this version does not know never opens access.
  return status === "in_progress" || status === "resolved" ? status : "closed";
}

/** Only an open escalation gives its dietitian any access. */
export function isOpenEscalation(data: DocumentData | undefined): boolean {
  const status = escalationStatus(data);
  return status === "escalated" || status === "in_progress";
}

export function dietitianEscalationId(data: DocumentData): string {
  return data.escalation_id ?? `legacy-${(data.escalated_at as Timestamp).toMillis()}`;
}

/**
 * True while the client's latest direct reply in the open escalation has not
 * been on the dietitian's screen. `dietitian_unread_reply` is private to the
 * server and separate from the read marks staff share: it names the escalation
 * it belongs to, so one left from an earlier escalation never counts. Only the
 * dietitian of that escalation may be told.
 */
export function hasUnreadDietitianReply(data: DocumentData): boolean {
  return isOpenEscalation(data) && data.dietitian_unread_reply?.escalation_id === dietitianEscalationId(data);
}

/**
 * The dietitian's first look at a new escalation, from any page or route: moves
 * it to `in_progress`, records it and tells the client in the same transaction.
 * Does nothing once it was opened, resolved or closed. Call it after the
 * dietitian is authorized, after the transaction's other reads and before its
 * other writes. The notice carries neither the reason nor any message text.
 */
export async function recordEscalationOpened(
  db: Firestore, transaction: Transaction, clientId: string, data: DocumentData | undefined,
): Promise<void> {
  if (!data || escalationStatus(data) !== "escalated") return;
  const reference = db.collection("conversations").doc(clientId);
  const id = randomUUID();
  const now = Timestamp.now();
  await new FirestoreNotificationRepository(db).createManyInTransaction(transaction, [{
    id, recipientId: clientId, type: "support_chat_escalation", referenceId: clientId,
    title: "Support escalation under review",
    message: "Your dietitian has opened the concern support staff shared with them.",
    eventKey: `support-chat:in_progress:${id}`, createdAt: now.toDate().toISOString(),
  }]);
  transaction.update(reference, { escalation_status: "in_progress" });
  transaction.create(reference.collection("escalation_audit").doc(id), {
    conversation_id: clientId, client_id: clientId, dietitian_uid: data.dietitian_id,
    escalation_id: dietitianEscalationId(data), escalating_staff_uid: data.escalating_staff_uid ?? "",
    escalated_at: data.escalated_at, escalation_status: "in_progress", reason: "", opened_at: now,
  });
}

/**
 * Reads the client's open escalation, if any, and returns the writes that close
 * it. Call this before the transaction's first write and the result after its
 * last read. A closed escalation never reopens: staff must create a new one.
 * With `exceptDietitianId`, an escalation to that dietitian stays open.
 */
export async function prepareEscalationClosure(
  db: Firestore, transaction: Transaction, clientId: string, exceptDietitianId?: string,
): Promise<(reason: EscalationCloseReason, audit?: {
  writer: Pick<AuditWriter, "appendInTransaction">; actor: AuthenticatedUser; correlationId: string;
}) => void> {
  const reference = db.collection("conversations").doc(clientId);
  const data = (await transaction.get(reference)).data();
  if (data?.kind !== "support_chat" || !isOpenEscalation(data) || data.dietitian_id === exceptDietitianId) {
    return () => {};
  }
  return (reason, audit) => {
    transaction.update(reference, {
      escalation_status: "closed", escalation_closed_reason: reason,
      dietitian_unread_reply: FieldValue.delete(), visibility_revision: FieldValue.increment(1),
    });
    transaction.create(reference.collection("escalation_audit").doc(randomUUID()), {
      conversation_id: clientId, client_id: clientId, dietitian_uid: data.dietitian_id,
      escalation_id: dietitianEscalationId(data), escalating_staff_uid: data.escalating_staff_uid ?? "",
      escalated_at: data.escalated_at, escalation_status: "closed", reason: "",
      closed_reason: reason, closed_at: Timestamp.now(),
    });
    audit?.writer.appendInTransaction(transaction, {
      actor: audit.actor, action: "chat.escalation_closed", outcome: "succeeded", targetType: "support_chat",
      targetId: clientId, clientId, dietitianId: data.dietitian_id, status: reason,
      correlationId: audit.correlationId,
    });
  };
}
