import { randomUUID } from "node:crypto";
import { FieldValue, Firestore, Timestamp } from "firebase-admin/firestore";
import { AccountInputError, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { AuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { acceptsDietitianEscalation } from "./privacy_preferences_repository";
import {
  SupportChatError, SupportChatService, isSupportChatRecord,
  runSupportChatTransaction, supportChatCollection, supportChatErrors,
} from "./support_chat";
import {
  escalationStatus, hasUnreadDietitianReply, isOpenEscalation, prepareEscalationClosure, recordEscalationOpened,
} from "./support_chat_escalation_state";
import { visibleSupportChatMessage } from "./support_chat_messages";

/** Client messages staff may share in one escalation. */
export const maxEscalationMessages = 20;

/** The messages staff chose to share; none is allowed (the reason alone is shared). */
function parseMessageIds(value: unknown): string[] {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > maxEscalationMessages || new Set(value).size !== value.length ||
      value.some(id => typeof id !== "string" || !/^[a-f0-9]{64}$/.test(id))) {
    throw new AccountInputError(`Choose up to ${maxEscalationMessages} different client messages.`);
  }
  return value;
}

export class SupportChatEscalationService {
  private readonly chat: SupportChatService;

  constructor(private readonly db: Firestore, private readonly auditLog: Pick<AuditWriter, "appendInTransaction">) {
    this.chat = new SupportChatService(db, auditLog);
  }

  /** Open escalations to this dietitian. Resolved and closed ones give no access, so they are left out. */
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
      .sort((left, right) => right.escalated_at.localeCompare(left.escalated_at));
  }

  /** The latest escalation. The client reads the same reason the dietitian does. */
  state(actor: AuthenticatedUser, clientId: string) {
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const data = (await transaction.get(this.reference(clientId))).data();
      if (!isSupportChatRecord(data)) return null;
      const status = escalationStatus(data);
      if (!status) return null;
      const assignment = await getCurrentAssignment(this.db, clientId, transaction);
      if (isOpenEscalation(data) && assignment?.team.dietitianId !== data!.dietitian_id) return null;
      return {
        client_id: clientId,
        client_name: assignment?.client.full_name || clientId,
        escalated_at: (data!.escalated_at as Timestamp).toDate().toISOString(),
        status,
        reason: data!.escalation_reason,
        ...(Number.isSafeInteger(data!.escalation_message_count)
          ? { shared_message_count: data!.escalation_message_count as number } : {}),
        // For the dietitian only, and never which reply or how many.
        ...(actor.role === "dietitian" && hasUnreadDietitianReply(data!) ? { has_unread_reply: true } : {}),
      };
    });
  }

  /**
   * Staff escalate a concern to the current dietitian, or that dietitian
   * resolves it. Escalating shares the reason and the chosen client texts only:
   * each chosen message is tagged with the new escalation ID, the one value
   * dietitian reads are filtered by. The notices are stored in the same
   * transaction, so an escalation never opens access without telling the client.
   */
  change(
    actor: AuthenticatedUser, clientId: string, action: "escalate" | "resolve", input: unknown, correlationId: string,
  ) {
    const requiredRole = action === "escalate" ? "staff" : "dietitian";
    if (actor.role !== requiredRole) throw new PrivateRecordAuthorizationError();
    const payload = input as Record<string, unknown> | null;
    const field = action === "escalate" ? "reason" : "summary";
    const text = payload?.[field];
    if (typeof text !== "string" || !text.trim() || text.length > 1000 ||
        Object.keys(payload!).some(key => key !== field && !(action === "escalate" && key === "message_ids"))) {
      throw new AccountInputError("Enter between 1 and 1000 characters.");
    }
    const messageIds = action === "escalate" ? parseMessageIds(payload!.message_ids) : [];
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
      const active = isOpenEscalation(data) && data.dietitian_id === dietitianId;
      if (action === "escalate" && active) {
        throw new SupportChatError(409, "escalation-active", "This client already has an open escalation.");
      }
      if (action === "resolve" && !active) {
        throw new SupportChatError(409, "escalation-closed", "This escalation is already closed.");
      }
      if (action === "escalate" && !acceptsDietitianEscalation(
        await new FirestorePrivacyPreferencesRepository(this.db).getForClient(clientId, transaction))) {
        throw new SupportChatError(409, "escalation-consent-required",
          "The client has not agreed to the current Support Chat sharing terms yet, so concerns cannot be escalated.");
      }
      const messages = messageIds.map(messageId => reference.collection("messages").doc(messageId));
      for (const document of messages.length ? await transaction.getAll(...messages) : []) {
        // Client texts only: never staff or dietitian messages, photos, files or deleted messages.
        const message = visibleSupportChatMessage(document.id, clientId, document.data(), actor.uid);
        if (message?.type !== "text" || message.sender_role !== "client" || message.sender_id !== clientId) {
          throw new AccountInputError("Choose only text messages the client sent in this chat.");
        }
      }
      // One left open for an earlier dietitian ends here.
      const closeEarlier = action === "escalate"
        ? await prepareEscalationClosure(this.db, transaction, clientId, dietitianId) : null;
      const now = Timestamp.now();
      const status = action === "escalate" ? "escalated" : "resolved";
      // Notices never carry the reason or any message text.
      const notice = (noticeId: string, recipientId: string, title: string, message: string) => ({
        id: noticeId, recipientId, type: "support_chat_escalation" as const, referenceId: clientId, title, message,
        eventKey: `support-chat:${status}:${noticeId}`, createdAt: now.toDate().toISOString(),
      });
      await new FirestoreNotificationRepository(this.db).createManyInTransaction(transaction, action === "escalate" ? [
        notice(id, dietitianId, "New support escalation", "A staff member asked you to review a client concern."),
        notice(randomUUID(), clientId, "Concern shared with your dietitian",
          "Support staff shared a concern from your chat with your dietitian. Open Support Chat to see the reason."),
      ] : [notice(id, clientId, "Support escalation resolved", "Your care team resolved your support escalation.")]);
      closeEarlier?.("dietitian_changed", { writer: this.auditLog, actor, correlationId });
      for (const message of messages) transaction.update(message, { escalation_id: id });
      transaction.update(reference, action === "escalate" ? {
        dietitian_id: dietitianId, escalation_id: id, escalation_status: status, escalated_at: now,
        escalating_staff_uid: actor.uid, escalation_reason: text.trim(), escalation_message_count: messageIds.length,
        escalation_closed_reason: FieldValue.delete(), dietitian_unread_reply: FieldValue.delete(),
        visibility_revision: FieldValue.increment(1),
      } : { escalation_status: status, dietitian_unread_reply: FieldValue.delete() });
      transaction.create(reference.collection("escalation_audit").doc(id), {
        conversation_id: clientId, client_id: clientId, dietitian_uid: dietitianId,
        escalating_staff_uid: action === "escalate" ? actor.uid : data.escalating_staff_uid ?? "",
        escalated_at: action === "escalate" ? now : data.escalated_at,
        escalation_status: status,
        reason: action === "escalate" ? text.trim() : "",
        ...(action === "resolve" ? { resolved_by_uid: actor.uid, resolved_at: now, resolution_summary: text.trim() } : {}),
      });
      this.auditLog.appendInTransaction(transaction, {
        actor, action: action === "escalate" ? "chat.escalated" : "chat.escalation_resolved", outcome: "succeeded",
        targetType: "support_chat", targetId: clientId, clientId, dietitianId, correlationId,
        ...(messageIds.length ? { recordIds: messageIds } : {}),
      });
    });
  }

  /**
   * The dietitian opened the concern shared with them. Only an open escalation
   * to this dietitian passes `authorize`; opening it again changes nothing.
   */
  markInProgress(actor: AuthenticatedUser, clientId: string) {
    if (actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const data = (await transaction.get(this.reference(clientId))).data();
      await recordEscalationOpened(this.db, transaction, clientId, data);
    });
  }

  /** The open escalation's own record. Earlier escalations ended, and so did access to their reasons. */
  audit(actor: AuthenticatedUser, clientId: string) {
    if (actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const records = await transaction.get(
        this.reference(clientId).collection("escalation_audit").where("dietitian_uid", "==", actor.uid),
      );
      const { escalated_at: opened } = (await transaction.get(this.reference(clientId))).data()!;
      return records.docs.filter(record => record.get("escalated_at").isEqual(opened)).map(record => {
        const { escalated_at, opened_at, resolved_at, ...data } = record.data();
        return { ...data, id: record.id, escalated_at: escalated_at.toDate().toISOString(),
          opened_at: opened_at?.toDate().toISOString() ?? null,
          resolved_at: resolved_at?.toDate().toISOString() ?? null };
      }).sort((left, right) => (right.resolved_at ?? right.opened_at ?? right.escalated_at)
        .localeCompare(left.resolved_at ?? left.opened_at ?? left.escalated_at));
    });
  }

  private reference(clientId: string) {
    return this.db.collection(supportChatCollection).doc(clientId);
  }
}
