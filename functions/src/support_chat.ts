import { randomUUID } from "node:crypto";
import { DocumentData, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { accountFrom, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { AuditWriter } from "./audit";
import { healthSharingChoices } from "./audited_health_reads";
import { AuthenticatedUser } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { PrivateRecordAccessService, PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { firstValidPublication, supportChatRecord } from "./support_chat_unlock";

/**
 * Support Chat foundation (Phase B3). One conversation per client at
 * `conversations/{clientId}`, marked `kind: "support_chat"`. Messages
 * (`conversations/{clientId}/messages/{messageId}`) and read state
 * (`conversations/{clientId}/read_state/{uid}`) are reserved for later tasks.
 *
 * Participants: the client and active staff on the client's current care team.
 * The assigned dietitian and admins are never routine participants.
 *
 * The unlock is recorded when the first valid plan is published
 * (`prepareSupportChatUnlock` in `support_chat_unlock.ts`, called by the plan
 * publication transaction), using `firstValidPublication`.
 */
export const supportChatKind = "support_chat";
export const supportChatCollection = "conversations";

/** True for Support Chat documents, which the legacy workflow routes must never return. */
export function isSupportChatRecord(data: Record<string, unknown> | undefined): boolean {
  return data?.kind === supportChatKind;
}

export type SupportChatAccess = "read" | "send";

export interface SupportChatConversation {
  client_id: string;
  created_at: string;
  unlocked_at: string;
  last_message_at: string | null;
  last_client_message_at: string | null;
  last_staff_message_at: string | null;
}

export type SupportChatState =
  | { status: "locked" }
  | { status: "unlocked"; can_send: boolean; conversation: SupportChatConversation };

/** A stored document at the conversation path that is not a valid Support Chat record. */
export class SupportChatUnavailableError extends Error {
  readonly statusCode = 503;
  constructor() {
    super("Support Chat is temporarily unavailable.");
  }
}

export class SupportChatService {
  constructor(
    private readonly db: Firestore,
    private readonly audit: Pick<AuditWriter, "appendInTransaction">,
  ) {}

  /**
   * Returns the chat state for an authorized actor: locked (nothing written)
   * until the conversation exists, which plan publication normally creates.
   * See `conversation` for plans published before that.
   */
  open(actor: AuthenticatedUser, clientId: string, correlationId: string = randomUUID()): Promise<SupportChatState> {
    return this.db.runTransaction(async transaction => {
      const { canSend } = await this.authorize(transaction, actor, clientId, "read");
      const conversation = await this.conversation(transaction, actor, clientId, correlationId);
      return conversation ? { status: "unlocked", can_send: canSend, conversation } : { status: "locked" };
    });
  }

  /**
   * Checks the actor on every request, inside the caller's transaction:
   * active account with the current role revision; the client only for their
   * own conversation (reading needs no consent, sending needs Support Chat
   * consent); staff only when currently on the care team, the client has
   * accepted the privacy policy and Support Chat consent is on. Dietitians
   * and admins are always refused, even when listed on the team.
   */
  async authorize(
    transaction: Transaction, actor: AuthenticatedUser, clientId: string, access: SupportChatAccess,
  ): Promise<{ canSend: boolean }> {
    const account = accountFrom(actor.uid, (await transaction.get(this.db.collection("users").doc(actor.uid))).data());
    if (!accountMatchesActor(account, actor)) throw new PrivateRecordAuthorizationError();
    const preferences = new FirestorePrivacyPreferencesRepository(this.db);

    if (actor.role === "client") {
      if (actor.uid !== clientId) throw new PrivateRecordAuthorizationError();
      const consent = (await preferences.getForClient(clientId, transaction)).shareSupportChat;
      if (access === "send" && !consent) {
        throw new PrivateRecordAuthorizationError(
          "Turn on Support Chat in Privacy preferences to send messages.", "shareSupportChat");
      }
      return { canSend: consent };
    }
    if (actor.role !== "staff") throw new PrivateRecordAuthorizationError();

    await new PrivateRecordAccessService({
      getCurrentTeam: async id => {
        const assignment = await getCurrentAssignment(this.db, id, transaction);
        return assignment && assignmentIncludesActor(actor, assignment) ? assignment.team : null;
      },
    }, {
      getForClient: id => preferences.getForClient(id, transaction),
    }, {
      hasCurrentAcceptance: id => new FirestorePrivacyAcceptanceStore(this.db).hasCurrentAcceptance(id, transaction),
    }).assertCanRead(actor, clientId, healthSharingChoices["support-chat"], false, true);
    return { canSend: true };
  }

  /**
   * The client's conversation, or null while locked. Once created it stays
   * unlocked: later package expiry, intake re-requests or onboarding changes
   * do not lock it again (access checks still run on every request).
   * Normally plan publication has already created it. For a client whose
   * plans were published before publication recorded the unlock, the first
   * request creates it from `firstValidPublication`, the same resolver the
   * publication uses. Call only after `authorize` in the same transaction.
   */
  async conversation(
    transaction: Transaction, actor: AuthenticatedUser, clientId: string, correlationId: string,
  ): Promise<SupportChatConversation | null> {
    const reference = this.db.collection(supportChatCollection).doc(clientId);
    const snapshot = await transaction.get(reference);
    if (snapshot.exists) return toConversation(clientId, snapshot.data());

    const first = await firstValidPublication(this.db, clientId, transaction);
    if (!first) return null;
    const data = supportChatRecord(clientId, Timestamp.now(), first.planId, first.publishedAt);
    transaction.create(reference, data);
    this.audit.appendInTransaction(transaction, {
      actor, action: "chat.conversation_created", outcome: "succeeded",
      targetType: "support_chat", targetId: clientId, clientId, correlationId,
    });
    return toConversation(clientId, data);
  }
}

function toConversation(clientId: string, data: DocumentData | undefined): SupportChatConversation {
  const time = (value: unknown) => value instanceof Timestamp ? value.toDate().toISOString() : null;
  const createdAt = time(data?.created_at);
  const unlockedAt = time(data?.unlocked_at);
  if (!isSupportChatRecord(data) || data!.client_id !== clientId || !createdAt || !unlockedAt ||
      typeof data!.unlocked_plan_id !== "string") {
    // Never overwrite or expose a document that is not this client's Support Chat.
    throw new SupportChatUnavailableError();
  }
  return {
    client_id: clientId, created_at: createdAt, unlocked_at: unlockedAt,
    last_message_at: time(data!.last_message_at),
    last_client_message_at: time(data!.last_client_message_at),
    last_staff_message_at: time(data!.last_staff_message_at),
  };
}
