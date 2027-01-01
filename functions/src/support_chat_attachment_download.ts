import type { Firestore, Transaction } from "firebase-admin/firestore";

import { AccountInputError } from "./account_service";
import type { AuditWriter } from "./audit";
import type { AuthenticatedUser } from "./domain";
import { chatPreferences, runSupportChatTransaction, supportChatCollection, supportChatErrors, SupportChatService } from "./support_chat";
import {
  attachmentNotFound, attachmentStorageNotConfigured, maxSupportChatAttachmentBytes, type SupportChatAttachmentStorage,
} from "./support_chat_attachment_storage";
import { attachmentMessageType, visibleSupportChatMessage } from "./support_chat_messages";

export const supportChatAttachmentFilePath = "/support-chat/:clientId/attachments/:messageId";

export class SupportChatAttachmentDownloadService {
  private readonly chat: SupportChatService;

  constructor(
    private readonly db: Firestore,
    private readonly audit: Pick<AuditWriter, "appendInTransaction">,
    private readonly storage?: Pick<SupportChatAttachmentStorage, "read">,
  ) {
    this.chat = new SupportChatService(db, audit);
  }

  async download(actor: AuthenticatedUser, clientId: string, messageId: string, correlationId: string) {
    if (!/^[a-f0-9]{64}$/.test(messageId)) throw new AccountInputError("Supply a valid attachment message ID.");

    const reference = this.db.collection(supportChatCollection).doc(clientId).collection("messages").doc(messageId);
    const load = async (transaction: Transaction) => {
      await this.chat.authorize(transaction, actor, clientId, "download");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();

      const snapshot = await transaction.get(reference);
      const data = snapshot.data();
      const message = visibleSupportChatMessage(messageId, clientId, data, actor.uid,
        chatPreferences(prepared.data, actor.uid).cleared_through);
      const assetId: unknown = data?.attachment_asset_id;
      if (message?.type !== attachmentMessageType || !snapshot.updateTime ||
          typeof assetId !== "string" || !/^[a-f0-9]{64}$/.test(assetId) ||
          message.attachment.size_bytes > maxSupportChatAttachmentBytes) {
        throw attachmentNotFound();
      }
      return { assetId, details: message.attachment, updatedAt: snapshot.updateTime };
    };

    const attachment = await runSupportChatTransaction(this.db, load);
    if (!this.storage) throw attachmentStorageNotConfigured();
    const bytes = await this.storage.read(attachment.assetId, attachment.details);

    // Recheck access and the attachment after storage I/O, before sending any bytes.
    await runSupportChatTransaction(this.db, async transaction => {
      const current = await load(transaction);
      if (!current.updatedAt.isEqual(attachment.updatedAt)) throw attachmentNotFound();
      this.audit.appendInTransaction(transaction, {
        actor, action: "chat.read", outcome: "succeeded", targetType: "support_chat",
        targetId: clientId, clientId, recordIds: [messageId], correlationId,
      });
    });
    return { bytes, details: attachment.details };
  }
}
