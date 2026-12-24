import { randomUUID } from "node:crypto";
import { FieldValue, Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { AuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import {
  SupportChatError, SupportChatService, escalationStatus, isSupportChatRecord,
  runSupportChatTransaction, supportChatCollection, supportChatErrors,
} from "./support_chat";

export class SupportChatEscalationService {
  private readonly chat: SupportChatService;

  constructor(private readonly db: Firestore, audit: Pick<AuditWriter, "appendInTransaction">) {
    this.chat = new SupportChatService(db, audit);
  }

  async inbox(actor: AuthenticatedUser) {
    if (actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    const snapshots = await this.db.collection("client_assignments").where("dietitian_id", "==", actor.uid).get();
    const requests = await Promise.all(snapshots.docs.map(async ({ id }) => {
      try {
        return await this.state(actor, id);
      } catch (error) {
        if (error instanceof PrivateRecordAuthorizationError) return null;
        throw error;
      }
    }));
    return requests.filter(request => request !== null)
      .sort((left, right) => Number(left.status === "resolved") - Number(right.status === "resolved") ||
        right.escalated_at.localeCompare(left.escalated_at));
  }

  state(actor: AuthenticatedUser, clientId: string) {
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const data = (await transaction.get(this.reference(clientId))).data();
      if (!isSupportChatRecord(data)) return null;
      const status = escalationStatus(data);
      if (!status) return null;
      const assignment = await getCurrentAssignment(this.db, clientId, transaction);
      if (status !== "resolved" && assignment?.team.dietitianId !== data!.dietitian_id) return null;
      return {
        client_id: clientId,
        client_name: assignment?.client.full_name || clientId,
        escalated_at: (data!.escalated_at as Timestamp).toDate().toISOString(),
        status,
        ...(actor.role === "client" ? {} : { reason: data!.escalation_reason }),
      };
    });
  }

  change(actor: AuthenticatedUser, clientId: string, action: "escalate" | "resolve", input: unknown) {
    const requiredRole = action === "escalate" ? "staff" : "dietitian";
    if (actor.role !== requiredRole) throw new PrivateRecordAuthorizationError();
    const payload = input as Record<string, unknown> | null;
    const field = action === "escalate" ? "reason" : "summary";
    const text = payload?.[field];
    if (typeof text !== "string" || !text.trim() || text.length > 1000 ||
        Object.keys(payload!).some(key => key !== field)) {
      throw new AccountInputError("Enter between 1 and 1000 characters.");
    }
    const reference = this.reference(clientId);
    const id = randomUUID();
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "send");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared || prepared.create) throw supportChatErrors.locked();
      const data = prepared.data;
      const assignment = await getCurrentAssignment(this.db, clientId, transaction);
      if (!assignment || !assignmentIncludesActor(actor, assignment)) throw new PrivateRecordAuthorizationError();
      const dietitianId = assignment.team.dietitianId;
      const current = escalationStatus(data);
      const active = current !== null && current !== "resolved" && data.dietitian_id === dietitianId;
      if (action === "escalate" && active) {
        throw new SupportChatError(409, "escalation-active", "This client already has an open escalation.");
      }
      if (action === "resolve" && !active) {
        throw new SupportChatError(409, "escalation-closed", "This escalation is already closed.");
      }
      const now = Timestamp.now();
      const status = action === "escalate" ? "escalated" : "resolved";
      const recipientId = action === "escalate" ? dietitianId : clientId;
      await new FirestoreNotificationRepository(this.db).createManyInTransaction(transaction, [{
        id, recipientId, type: "support_chat_escalation", referenceId: clientId,
        title: action === "escalate" ? "New support escalation" : "Support escalation resolved",
        message: action === "escalate"
          ? "A staff member asked you to review a client concern."
          : "Your care team resolved your support escalation.",
        eventKey: `support-chat:${status}:${id}`,
        createdAt: now.toDate().toISOString(),
      }]);
      transaction.update(reference, action === "escalate" ? {
        dietitian_id: dietitianId, escalation_id: id, escalation_status: status, escalated_at: now,
        escalating_staff_uid: actor.uid, escalation_reason: text.trim(),
        visibility_revision: FieldValue.increment(1),
      } : { escalation_status: status });
      transaction.create(reference.collection("escalation_audit").doc(id), {
        conversation_id: clientId, client_id: clientId, dietitian_uid: dietitianId,
        escalating_staff_uid: action === "escalate" ? actor.uid : data.escalating_staff_uid ?? "",
        escalated_at: action === "escalate" ? now : data.escalated_at,
        escalation_status: status,
        reason: action === "escalate" ? text.trim() : "",
        ...(action === "resolve" ? { resolved_by_uid: actor.uid, resolved_at: now, resolution_summary: text.trim() } : {}),
      });
    });
  }

  markInProgress(actor: AuthenticatedUser, clientId: string) {
    if (actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const data = (await transaction.get(this.reference(clientId))).data();
      if (!data || !isSupportChatRecord(data)) return;
      const current = escalationStatus(data);
      // Idempotent: already in progress or resolved → no change.
      if (current === "in_progress" || current === "resolved") return;
      // Only transition from escalated.
      if (current !== "escalated") return;
      // Verify the actor is the assigned dietitian.
      const assignment = await getCurrentAssignment(this.db, clientId, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid) {
        throw new PrivateRecordAuthorizationError();
      }
      const now = Timestamp.now();
      // Preserve the original escalation timestamp.
      const originalEscalatedAt = data.escalated_at as Timestamp;
      transaction.update(this.reference(clientId), {
        escalation_status: "in_progress",
        escalated_at: originalEscalatedAt,
        visibility_revision: FieldValue.increment(1),
      });
      const id = randomUUID();
      await new FirestoreNotificationRepository(this.db).createManyInTransaction(transaction, [{
        id, recipientId: clientId, type: "support_chat_escalation", referenceId: clientId,
        title: "Support escalation under review",
        message: "The dietitian has opened this conversation.",
        eventKey: `support-chat:in_progress:${id}`,
        createdAt: now.toDate().toISOString(),
      }]);
      transaction.create(this.reference(clientId).collection("escalation_audit").doc(id), {
        conversation_id: clientId, client_id: clientId, dietitian_uid: actor.uid,
        escalating_staff_uid: data.escalating_staff_uid ?? "",
        escalated_at: originalEscalatedAt,
        escalation_status: "in_progress",
        reason: "",
      });
    });
  }

  audit(actor: AuthenticatedUser, clientId: string) {
    if (actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const records = await transaction.get(
        this.reference(clientId).collection("escalation_audit").where("dietitian_uid", "==", actor.uid),
      );
      return records.docs.map(record => {
        const { escalated_at, resolved_at, ...data } = record.data();
        return { ...data, id: record.id, escalated_at: escalated_at.toDate().toISOString(),
          resolved_at: resolved_at?.toDate().toISOString() ?? null };
      }).sort((left, right) => (right.resolved_at ?? right.escalated_at)
        .localeCompare(left.resolved_at ?? left.escalated_at));
    });
  }

  private reference(clientId: string) {
    return this.db.collection(supportChatCollection).doc(clientId);
  }
}
