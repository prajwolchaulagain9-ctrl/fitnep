import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { createHash, randomUUID } from "node:crypto";
import { FieldValue, Firestore, Timestamp } from "firebase-admin/firestore";

import type { AuditWriter } from "./audit";
import type { AuthenticatedUser } from "./domain";
import {
  chatPreferences, runSupportChatTransaction, supportChatCollection, supportChatErrors, SupportChatService, SupportChatUnavailableError,
} from "./support_chat";
import {
  attachmentStorageNotConfigured, maxSupportChatAttachmentBytes, SupportChatAttachmentError, type SupportChatAttachmentStorage,
} from "./support_chat_attachment_storage";
import {
  attachmentMessageType, fallbackSenderNames, messageCount, nextRateLog, parseMessageRequestId,
  readSupportChatAttachmentDetails, supportChatMessageId, supportChatMessageKind, supportChatRateLimitCollection,
  toSupportChatTimelineMessage, visibleSupportChatMessage,
} from "./support_chat_messages";

const uploadLeaseMillis = 45_000;

export class SupportChatAttachmentSendService {
  private readonly chat: SupportChatService;

  constructor(
    private readonly db: Firestore,
    private readonly audit: Pick<AuditWriter, "appendInTransaction">,
    private readonly storage?: Pick<SupportChatAttachmentStorage, "write">,
  ) {
    this.chat = new SupportChatService(db, audit);
  }

  async send(actor: AuthenticatedUser, clientId: string, input: {
    requestId: unknown; fileName: unknown; contentType: unknown; body: unknown;
  }, correlationId: string) {
    const requestId = parseMessageRequestId(input.requestId);
    const bytes = input.body;
    if (Buffer.isBuffer(bytes) && bytes.length > maxSupportChatAttachmentBytes) {
      throw new SupportChatAttachmentError(413, "Chat attachments must be 5 MiB or smaller.");
    }
    const details = Buffer.isBuffer(bytes) && readSupportChatAttachmentDetails({
      file_name: input.fileName, content_type: input.contentType, size_bytes: bytes.length,
    });
    if (!details || !Buffer.isBuffer(bytes)) {
      throw new SupportChatAttachmentError(400, "Choose a valid photo, PDF, text file or voice recording.");
    }

    if (actor.role !== "client" && actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    // Attachment requests use a separate namespace from text requests.
    const messageId = supportChatMessageId(actor.uid, clientId, `attachment:${requestId}`);
    const fingerprint = createHash("sha256").update(JSON.stringify([details.file_name, details.content_type]))
      .update(bytes).digest("hex");
    const storageId = createHash("sha256").update(JSON.stringify([messageId, fingerprint])).digest("hex");
    const conversationRef = this.db.collection(supportChatCollection).doc(clientId);
    const messageRef = conversationRef.collection("messages").doc(messageId);
    const uploadRef = conversationRef.collection("attachment_uploads").doc(messageId);
    const rateRef = this.db.collection(supportChatRateLimitCollection).doc(actor.uid);
    const leaseToken = randomUUID();
    const { storage } = this;

    const readMessage = (data: Record<string, unknown> | undefined, clearedThrough: number) => {
      if (data?.deleted_for_everyone === true || data?.hidden_by_sender === true) throw supportChatErrors.messageRemoved();
      const message = toSupportChatTimelineMessage(messageId, clientId, data);
      if (message?.type !== attachmentMessageType || message.sender_id !== actor.uid) {
        throw new SupportChatUnavailableError();
      }
      if (!visibleSupportChatMessage(messageId, clientId, data, actor.uid, clearedThrough)) {
        throw supportChatErrors.messageRemoved();
      }
      if (data?.request_fingerprint !== fingerprint) throw supportChatErrors.requestConflict("attachment");
      return message;
    };

    // Reserve the request before Cloudinary I/O. Only the current lease holder uploads.
    const previous = await runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "send");
      const existing = await transaction.get(messageRef);
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();
      if (existing.exists) return readMessage(existing.data(), chatPreferences(prepared.data, actor.uid).cleared_through);
      if (!storage) throw attachmentStorageNotConfigured();

      const upload = await transaction.get(uploadRef);
      let now = upload.readTime;
      if (upload.exists) {
        if (upload.get("request_fingerprint") !== fingerprint) throw supportChatErrors.requestConflict("attachment");
        const expires = upload.get("lease_until");
        if (expires instanceof Timestamp && expires.toMillis() > now.toMillis()) throw supportChatErrors.busy();
      } else {
        const rate = await transaction.get(rateRef);
        now = rate.readTime;
        const next = nextRateLog(rate.data(), now);
        if ("retryAfterSeconds" in next) throw supportChatErrors.rateLimited(next.retryAfterSeconds);
        transaction.set(rateRef, { sent_at: next.sentAt });
      }
      transaction.set(uploadRef, {
        request_fingerprint: fingerprint, lease_token: leaseToken,
        lease_until: Timestamp.fromMillis(now.toMillis() + uploadLeaseMillis),
      });
      return null;
    });

    if (previous) return { message: previous, created: false };
    if (!storage) throw attachmentStorageNotConfigured();

    try {
      const attachment = await storage.write(storageId, details.file_name, details.content_type, bytes);
      const replay = await runSupportChatTransaction(this.db, async transaction => {
        // Sharing, role or assignment may have changed while the file uploaded.
        const { fullName } = await this.chat.authorize(transaction, actor, clientId, "send");
        const role = actor.role;
        if (role !== "client" && role !== "staff") throw new SupportChatUnavailableError();

        const existing = await transaction.get(messageRef);
        const prepared = await this.chat.prepareConversation(transaction, clientId);
        if (!prepared) throw supportChatErrors.locked();
        if (existing.exists) return readMessage(existing.data(), chatPreferences(prepared.data, actor.uid).cleared_through);
        const upload = await transaction.get(uploadRef);
        if (upload.get("lease_token") !== leaseToken) throw supportChatErrors.busy();

        const sequence = messageCount(prepared.data) + 1;
        const now = FieldValue.serverTimestamp();
        transaction.create(messageRef, {
          kind: supportChatMessageKind, client_id: clientId, sequence, type: attachmentMessageType,
          sender_id: actor.uid, sender_role: role, sender_name: fullName || fallbackSenderNames[role],
          attachment, attachment_asset_id: storageId, request_fingerprint: fingerprint, created_at: now,
        });
        const latest = {
          message_count: sequence, last_message_at: now,
          [role === "client" ? "last_client_message_at" : "last_staff_message_at"]: now,
          ...(role === "client" ? { staff_unread_message_id: messageId } : {}),
        };
        if (prepared.create) this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.data, latest);
        else transaction.update(conversationRef, latest);
        this.audit.appendInTransaction(transaction, {
          actor, action: "chat.message_sent", outcome: "succeeded",
          targetType: "support_chat", targetId: clientId, clientId, recordIds: [messageId], correlationId,
        });
        transaction.delete(uploadRef);
        return null;
      });
      if (replay) return { message: replay, created: false };
    } catch (error) {
      await runSupportChatTransaction(this.db, async transaction => {
        const upload = await transaction.get(uploadRef);
        if (upload.get("lease_token") !== leaseToken) return;
        if (error instanceof SupportChatAttachmentError && error.status < 500) {
          transaction.delete(uploadRef);
        } else {
          transaction.update(uploadRef, {
            lease_token: FieldValue.delete(), lease_until: FieldValue.delete(),
          });
        }
      }).catch(() => { /* A retry can take over after the lease expires. */ });
      throw error;
    }

    const [message, conversation] = await this.db.getAll(messageRef, conversationRef);
    return {
      message: readMessage(message?.data(), chatPreferences(conversation?.data(), actor.uid).cleared_through),
      created: true,
    };
  }
}
