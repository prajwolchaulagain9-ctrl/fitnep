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
 * `conversations/{clientId}`, marked `kind: "support_chat"`. Messages are at
 * `conversations/{clientId}/messages/{messageId}` (`support_chat_messages.ts`,
 * Phase B4); read state (`conversations/{clientId}/read_state/{uid}`) is
 * reserved for a later task.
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

export type SupportChatAccess = "read" | "send" | "download";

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

/**
 * A Support Chat request that cannot go ahead, with its HTTP status and stable
 * API `code`. `retryAfterSeconds` becomes the `Retry-After` header.
 */
export class SupportChatError extends Error {
  constructor(
    readonly statusCode: 404 | 409 | 429 | 503, readonly code: string, message: string, readonly retryAfterSeconds?: number,
  ) {
    super(message);
  }
}

/** A stored document at the conversation path that is not a valid Support Chat record. */
export class SupportChatUnavailableError extends SupportChatError {
  constructor() {
    super(503, "unavailable", "Support Chat is temporarily unavailable.");
  }
}

export const supportChatErrors = {
  locked: () => new SupportChatError(409, "support-chat-locked",
    "Support Chat opens after your first diet plan is published."),
  messageNotFound: () => new SupportChatError(404, "message-not-found", "This message is unavailable."),
  messageAlreadySeen: () => new SupportChatError(409, "message-already-seen",
    "This message was seen. You can still delete it for yourself."),
  messageRemoved: () => new SupportChatError(409, "message-removed", "This message was already deleted."),
  requestConflict: (type: "text" | "attachment" = "text") => new SupportChatError(409, "request-conflict",
    type === "attachment" ? "This upload ID is already in use for a different attachment."
      : "This message was already sent with different text."),
  /** Only from the sender's committed rate log, never from transaction contention. */
  rateLimited: (retryAfterSeconds: number) => new SupportChatError(429, "rate-limited",
    "You are sending messages too quickly. Wait a moment and try again.",
    Math.max(1, Math.ceil(retryAfterSeconds))),
  /** Contention outlasted the bounded attempts: nothing was saved, so the same request can be sent again. */
  busy: () => new SupportChatError(503, "support-chat-busy", "Chat is busy. Try sending again.", 1),
};

/** The client's 403 code when sending with Support Chat consent off. */
export const supportChatSharingRequired = {
  code: "support-chat-sharing-required",
  error: "Turn on Support Chat in Privacy preferences to send messages.",
} as const;

export const supportChatAttachmentSharingRequired = {
  code: supportChatSharingRequired.code,
  error: "Turn on Support Chat in Privacy preferences to download attachments.",
} as const;

export function isSupportChatSharingRequired(
  role: string | undefined, permission: string | undefined, error: unknown,
): boolean {
  return role === "client" && permission === "use_support_chat" &&
    error instanceof PrivateRecordAuthorizationError && error.disabledSharingChoice === "shareSupportChat";
}

/** Attempts for Support Chat write transactions (the Firestore default, stated explicitly). */
export const supportChatTransactionAttempts = 5;

/** Firestore gives up on a contended transaction with ABORTED (gRPC code 10). */
export function isTransactionContention(error: unknown): boolean {
  const code = (error as { code?: unknown } | null)?.code;
  return code === 10 || code === "aborted" || code === "ABORTED";
}

/**
 * Runs a Support Chat write transaction with bounded attempts. Contention that
 * outlasts them becomes `support-chat-busy` (503), never `rate-limited`;
 * Support Chat errors thrown by the transaction pass through unchanged.
 */
export async function runSupportChatTransaction<T>(
  db: Pick<Firestore, "runTransaction">, update: (transaction: Transaction) => Promise<T>,
): Promise<T> {
  try {
    return await db.runTransaction(update, { maxAttempts: supportChatTransactionAttempts });
  } catch (error) {
    if (!(error instanceof SupportChatError) && isTransactionContention(error)) throw supportChatErrors.busy();
    throw error;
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
   * own conversation (sending and downloading need Support Chat consent);
   * staff only when currently on the care team, the client has
   * accepted the privacy policy and Support Chat consent is on. Dietitians
   * also need an escalation assigned to them. Only active escalations allow replies.
   */
  async authorize(
    transaction: Transaction, actor: AuthenticatedUser, clientId: string, access: SupportChatAccess,
  ): Promise<{ canSend: boolean; fullName: string }> {
    const account = accountFrom(actor.uid, (await transaction.get(this.db.collection("users").doc(actor.uid))).data());
    if (!accountMatchesActor(account, actor)) throw new PrivateRecordAuthorizationError();
    const preferences = new FirestorePrivacyPreferencesRepository(this.db);
    // The stored account name, as it is now: the sender name on a message.
    const fullName = account.full_name.trim();

    if (actor.role === "client") {
      if (actor.uid !== clientId) throw new PrivateRecordAuthorizationError();
      const consent = (await preferences.getForClient(clientId, transaction)).shareSupportChat;
      if (access !== "read" && !consent) {
        const reason = access === "download" ? supportChatAttachmentSharingRequired : supportChatSharingRequired;
        throw new PrivateRecordAuthorizationError(reason.error, "shareSupportChat");
      }
      return { canSend: consent, fullName };
    }
    if (actor.role !== "staff" && actor.role !== "dietitian") throw new PrivateRecordAuthorizationError();
    if (actor.role === "dietitian" && access === "download") throw new PrivateRecordAuthorizationError();

    await new PrivateRecordAccessService({
      getCurrentTeam: async id => {
        const assignment = await getCurrentAssignment(this.db, id, transaction);
        return assignment && assignmentIncludesActor(actor, assignment) ? assignment.team : null;
      },
    }, {
      getForClient: id => preferences.getForClient(id, transaction),
    }, {
      hasCurrentAcceptance: id => new FirestorePrivacyAcceptanceStore(this.db).hasCurrentAcceptance(id, transaction),
    }).assertCanRead(actor, clientId, healthSharingChoices["support-chat"], false);
    if (actor.role === "dietitian") {
      const data = (await transaction.get(this.db.collection(supportChatCollection).doc(clientId))).data();
      const status = escalationStatus(data);
      if (!isSupportChatRecord(data) || data!.client_id !== clientId || data!.dietitian_id !== actor.uid || !status) {
        throw new PrivateRecordAuthorizationError();
      }
      if (access === "send" && status === "resolved") {
        throw new SupportChatError(409, "escalation-closed", "This escalation is closed.");
      }
      return { canSend: status !== "resolved", fullName };
    }
    return { canSend: true, fullName };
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
    const prepared = await this.prepareConversation(transaction, clientId);
    if (!prepared) return null;
    if (prepared.create) this.createConversation(transaction, actor, clientId, correlationId, prepared.data);
    return toConversation(clientId, prepared.data);
  }

  /**
   * Reads only: the stored conversation, or the one the first valid
   * publication unlocks (`create: true`, not yet written), or null while
   * locked. A stored document that is not this client's Support Chat throws.
   */
  async prepareConversation(
    transaction: Transaction, clientId: string,
  ): Promise<{ data: DocumentData; create: boolean } | null> {
    const snapshot = await transaction.get(this.db.collection(supportChatCollection).doc(clientId));
    if (snapshot.exists) {
      toConversation(clientId, snapshot.data());
      return { data: snapshot.data()!, create: false };
    }
    const first = await firstValidPublication(this.db, clientId, transaction);
    if (!first) return null;
    return { data: supportChatRecord(clientId, Timestamp.now(), first.planId, first.publishedAt), create: true };
  }

  /** Writes a prepared new conversation (with any extra fields) and its one creation event. */
  createConversation(
    transaction: Transaction, actor: AuthenticatedUser, clientId: string, correlationId: string,
    data: DocumentData, extra: DocumentData = {},
  ): void {
    transaction.create(this.db.collection(supportChatCollection).doc(clientId), { ...data, ...extra });
    this.audit.appendInTransaction(transaction, {
      actor, action: "chat.conversation_created", outcome: "succeeded",
      targetType: "support_chat", targetId: clientId, clientId, correlationId,
    });
  }
}

export function toConversation(clientId: string, data: DocumentData | undefined): SupportChatConversation {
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

export function escalationStatus(data: DocumentData | undefined): "escalated" | "in_progress" | "resolved" | null {
  if (!(data?.escalated_at instanceof Timestamp) || typeof data.dietitian_id !== "string") return null;
  return data.escalation_status === "resolved" || data.escalation_status === "in_progress"
    ? data.escalation_status : "escalated";
}

export function dietitianEscalationId(data: DocumentData): string {
  return data.escalation_id ?? `legacy-${(data.escalated_at as Timestamp).toMillis()}`;
}
