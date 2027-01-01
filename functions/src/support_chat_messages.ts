import { createHash, randomUUID } from "node:crypto";
import { DocumentData, FieldPath, FieldValue, Firestore, Query, Timestamp, Transaction } from "firebase-admin/firestore";

import { AccountInputError, getCurrentAssignment } from "./account_service";
import { parseScheduledMealIdentity, ScheduledMealIdentity } from "./client_daily_meals";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { photoContentTypes } from "./private_records";
import { PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { AuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import {
  chatPreferences, isSupportChatRecord, runSupportChatTransaction, supportChatCollection, SupportChatConversation, SupportChatService,
  SupportChatError, SupportChatUnavailableError, supportChatErrors, toConversation,
} from "./support_chat";
import { dietitianEscalationId, isOpenEscalation, recordEscalationOpened } from "./support_chat_escalation_state";

/**
 * Support Chat text messages (Phase B4): input validation, the message model,
 * the per-sender rate limit, sending, and the chat state and message history
 * (`SupportChatMessageService`).
 *
 * Stored at `conversations/{clientId}/messages/{messageId}`. Edits preserve
 * the original text. A message can be hidden from one viewer's own chat, but no
 * role can delete it for everyone.
 */

export const supportChatMessageKind = "support_chat_message";
export const maxMessageCodePoints = 2000;
export const requestIdPattern = /^[A-Za-z0-9_-]{16,128}$/;
export const sendMessageKeys = ["text", "request_id", "reply_to_message_id"] as const;

export const messageTextErrors = {
  notText: "Send the message as text.",
  empty: "Write a message before sending.",
  tooLong: `Messages can be at most ${maxMessageCodePoints.toLocaleString("en-US")} characters.`,
  invalidText: "The message contains characters that cannot be sent.",
  unsupportedCharacters: "Remove control or text-direction characters from the message.",
  requestId: "Supply a valid request ID.",
  body: "Send only the message text, request ID, and optional reply message ID.",
  reply: "The original message is unavailable in this chat.",
} as const;

export type SupportChatSenderRole = "client" | "staff" | "dietitian";

/** The stored message document. Every field is set by the server. */
export interface SupportChatMessageRecord {
  kind: typeof supportChatMessageKind;
  client_id: string;
  /** 1, 2, 3 … in send order within the conversation. */
  sequence: number;
  type: "text";
  sender_id: string;
  sender_role: SupportChatSenderRole;
  /** The sender's full name when the message was sent. */
  sender_name: string;
  text: string;
  /** `messageFingerprint(text)`: tells an identical retry from a different message. */
  request_fingerprint: string;
  reply_to_message_id?: string;
  created_at: Timestamp;
}

/** A text message as the API returns it (no fingerprint). */
export interface SupportChatMessage {
  id: string;
  type: "text";
  sequence: number;
  sender_id: string;
  sender_role: SupportChatSenderRole;
  sender_name: string;
  text: string;
  reply_to_message_id?: string;
  reply_to?: SupportChatReplyQuote;
  edited_at?: string;
  created_at: string;
}

export interface SendMessageInput {
  text: string;
  requestId: string;
  replyToMessageId?: string;
}

export const messageEditWindowMillis = 5 * 60_000;
const messageIdPattern = /^[a-f0-9]{64}$/;

/** Validates text, the request ID, and an optional message reference. */
export function parseSendMessageInput(input: unknown): SendMessageInput {
  if (typeof input !== "object" || input === null || Array.isArray(input) ||
      Object.keys(input).some(key => !(sendMessageKeys as readonly string[]).includes(key))) {
    throw new AccountInputError(messageTextErrors.body);
  }
  const body = input as Record<string, unknown>;
  const text = parseMessageText(body.text);
  const requestId = parseMessageRequestId(body.request_id);
  const replyToMessageId = body.reply_to_message_id;
  if (replyToMessageId === undefined) return { text, requestId };
  if (typeof replyToMessageId !== "string" || !messageIdPattern.test(replyToMessageId)) {
    throw new AccountInputError(messageTextErrors.reply);
  }
  return { text, requestId, replyToMessageId };
}

export function parseMessageRequestId(value: unknown): string {
  if (typeof value !== "string" || !requestIdPattern.test(value)) {
    throw new AccountInputError(messageTextErrors.requestId);
  }
  return value;
}

/**
 * The text to store: CRLF becomes LF, the characters are checked, then
 * surrounding whitespace is trimmed. It must be 1–2,000 Unicode code points (an emoji is one or more code
 * points, never a UTF-16 surrogate half), well-formed UTF-16, with no C0 or C1
 * control characters other than newline and tab (DEL is refused too) and no
 * text-direction overrides or isolates (U+202A–U+202E, U+2066–U+2069).
 * Phone numbers, e-mail addresses, emoji and other Unicode text are allowed.
 */
export function parseMessageText(value: unknown): string {
  if (typeof value !== "string") throw new AccountInputError(messageTextErrors.notText);
  if (!isWellFormedUtf16(value)) throw new AccountInputError(messageTextErrors.invalidText);
  const normalized = value.replace(/\r\n/g, "\n");
  // Checked before trimming, which would otherwise drop a leading or trailing
  // vertical tab, form feed or lone CR without refusing it.
  if (hasUnsupportedCharacter(normalized)) throw new AccountInputError(messageTextErrors.unsupportedCharacters);
  const text = normalized.trim();
  if (!text) throw new AccountInputError(messageTextErrors.empty);
  if (codePointLength(text) > maxMessageCodePoints) throw new AccountInputError(messageTextErrors.tooLong);
  return text;
}

export function codePointLength(text: string): number {
  return Array.from(text).length;
}

/** True when every surrogate is part of a valid pair. */
export function isWellFormedUtf16(text: string): boolean {
  for (let index = 0; index < text.length; index++) {
    const unit = text.charCodeAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = text.charCodeAt(index + 1);
      if (!(next >= 0xdc00 && next <= 0xdfff)) return false;
      index++;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return false;
    }
  }
  return true;
}

// C0 except tab (U+0009) and newline (U+000A), DEL, C1, bidi overrides and isolates.
const unsupportedCharacter = /[\u0000-\u0008\u000B-\u001F\u007F-\u009F‪-‮⁦-⁩]/;

export function hasUnsupportedCharacter(text: string): boolean {
  return unsupportedCharacter.test(text);
}

/** The message ID: the same sender, conversation and request always give the same ID. */
export function supportChatMessageId(senderId: string, clientId: string, requestId: string): string {
  return createHash("sha256").update(JSON.stringify([senderId, clientId, "support_chat_message", requestId]))
    .digest("hex");
}

export function messageFingerprint(text: string, replyToMessageId?: string): string {
  const payload = replyToMessageId === undefined ? text : JSON.stringify([text, replyToMessageId]);
  return createHash("sha256").update(payload).digest("hex");
}

/**
 * A document without `type` that carries file metadata is not a legacy text message.
 */
const nonTextFields = ["attachment", "photo_record_id", "content_type", "meal", "photo_recorded_at", "photo"] as const;

/**
 * Whether a stored document is a legacy text message: one with no `type`
 * field at all (not `type: null` or another value), the full text-message
 * structure including its request fingerprint, and no attachment or meal-photo fields.
 * The service always stores `type`; this keeps older or hand-restored text
 * messages readable as `type: "text"` everywhere, while malformed or unknown
 * documents stay invalid.
 */
function isLegacyTextMessage(data: Record<string, unknown>): boolean {
  return !Object.prototype.hasOwnProperty.call(data, "type") &&
    typeof data.request_fingerprint === "string" && /^[a-f0-9]{64}$/.test(data.request_fingerprint) &&
    nonTextFields.every(field => !Object.hasOwn(data, field));
}

/**
 * The API shape of a stored text message, or null if the document is not a
 * valid one. `type` must be "text", or absent on a valid legacy text message
 * (`isLegacyTextMessage`); either way the result has `type: "text"`.
 */
export function toSupportChatMessage(
  id: string, clientId: string, data: Record<string, unknown> | undefined,
): SupportChatMessage | null {
  if (!data || data.kind !== supportChatMessageKind || data.client_id !== clientId ||
      (data.type !== "text" && !isLegacyTextMessage(data)) ||
      Object.hasOwn(data, "attachment") ||
      !Number.isSafeInteger(data.sequence) || (data.sequence as number) < 1 ||
      typeof data.sender_id !== "string" || !data.sender_id ||
      (data.sender_role !== "client" && data.sender_role !== "staff" && data.sender_role !== "dietitian") ||
      (data.sender_role === "dietitian" && (typeof data.escalation_id !== "string" || !data.escalation_id)) ||
      typeof data.sender_name !== "string" || typeof data.text !== "string" ||
      !(data.created_at instanceof Timestamp)) {
    return null;
  }
  return {
    id, type: "text", sequence: data.sequence as number, sender_id: data.sender_id, sender_role: data.sender_role,
    sender_name: data.sender_name, text: typeof data.edited_text === "string" ? data.edited_text : data.text,
    created_at: data.created_at.toDate().toISOString(),
    ...(data.edited_at instanceof Timestamp ? { edited_at: data.edited_at.toDate().toISOString() } : {}),
    ...(typeof data.reply_to_message_id === "string" && messageIdPattern.test(data.reply_to_message_id)
      ? { reply_to_message_id: data.reply_to_message_id } : {}),
  };
}

/**
 * Meal-photo messages (Phase B5). Every new meal-photo record becomes one
 * message in the client's conversation, created with the record. The message
 * holds identifiers and the meal it belongs to, never image bytes, text or a
 * fingerprint; the image stays in `client_records/{clientId}/meal-photos` and
 * is served by the existing audited photo route. Only the client sends them.
 */
export const mealPhotoMessageType = "meal_photo";

/** The stored photo message. Every field is set by the server. */
export interface SupportChatPhotoMessageRecord {
  kind: typeof supportChatMessageKind;
  client_id: string;
  sequence: number;
  type: typeof mealPhotoMessageType;
  sender_id: string;
  sender_role: "client";
  sender_name: string;
  /** The meal-photo record ID in `client_records/{clientId}/meal-photos`. */
  photo_record_id: string;
  content_type: string;
  /** The scheduled meal, or null for a photo saved without one. */
  meal: ScheduledMealIdentity | null;
  /** When the photo record was recorded. */
  photo_recorded_at: Timestamp;
  /** When the message was committed. */
  created_at: Timestamp | FieldValue;
}

export interface SupportChatPhotoDetails {
  record_id: string;
  content_type: string;
  meal: ScheduledMealIdentity | null;
  recorded_at: string;
}

/** A photo message as the API returns it. */
export interface SupportChatPhotoMessage {
  id: string;
  type: typeof mealPhotoMessageType;
  sequence: number;
  sender_id: string;
  sender_role: "client";
  sender_name: string;
  photo: SupportChatPhotoDetails;
  created_at: string;
}

export const attachmentMessageType = "attachment";
export const supportChatAttachmentExtensions = {
  "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "application/pdf": "pdf",
  "text/plain": "txt", "audio/wav": "wav",
} as const;
type SupportChatAttachmentContentType = keyof typeof supportChatAttachmentExtensions;

export interface SupportChatAttachmentDetails {
  file_name: string;
  content_type: SupportChatAttachmentContentType;
  size_bytes: number;
}

export interface SupportChatAttachmentMessage {
  id: string;
  type: typeof attachmentMessageType;
  sequence: number;
  sender_id: string;
  sender_role: SupportChatSenderRole;
  sender_name: string;
  created_at: string;
  attachment: SupportChatAttachmentDetails;
}

export type SupportChatTimelineMessage = SupportChatMessage | SupportChatPhotoMessage | SupportChatAttachmentMessage;

/**
 * The photo message ID: one photo record always gives the same message, so a
 * retried upload or recovery can never add a second one. Text message IDs hash
 * a four-part array, these a three-part one, so the two can never collide.
 */
export function supportChatPhotoMessageId(clientId: string, photoRecordId: string): string {
  return createHash("sha256").update(JSON.stringify(["support_chat_meal_photo", clientId, photoRecordId]))
    .digest("hex");
}

const photoRecordIdPattern = /^[A-Za-z0-9_-]{1,128}$/;
const mealIdentityKeys = ["meal_key", "plan_id", "plan_version", "scheduled_date"];

/** The meal identity exactly as stored on a photo message, or undefined if it is not valid. */
function storedMeal(value: unknown): ScheduledMealIdentity | null | undefined {
  if (value === null) return null;
  if (typeof value !== "object" || Array.isArray(value) ||
      Object.keys(value as object).sort().join() !== mealIdentityKeys.join()) {
    return undefined;
  }
  try {
    return parseScheduledMealIdentity(value as Record<string, unknown>);
  } catch {
    return undefined;
  }
}

/** The stored record for a new photo message; the caller supplies the sequence and commit time. */
export function mealPhotoMessageRecord(input: {
  clientId: string; sequence: number; senderName: string; photoRecordId: string; contentType: string;
  meal: ScheduledMealIdentity | null; photoRecordedAt: Timestamp; createdAt: Timestamp | FieldValue;
}): SupportChatPhotoMessageRecord {
  const meal = input.meal === null ? null : storedMeal({ ...input.meal });
  if (!Number.isSafeInteger(input.sequence) || input.sequence < 1 || !input.clientId ||
      !photoRecordIdPattern.test(input.photoRecordId) || !photoContentTypes.includes(input.contentType) ||
      meal === undefined || !(input.photoRecordedAt instanceof Timestamp)) {
    throw new SupportChatUnavailableError();
  }
  return {
    kind: supportChatMessageKind, client_id: input.clientId, sequence: input.sequence, type: mealPhotoMessageType,
    sender_id: input.clientId, sender_role: "client",
    sender_name: input.senderName.trim() || fallbackSenderNames.client,
    photo_record_id: input.photoRecordId, content_type: input.contentType, meal,
    photo_recorded_at: input.photoRecordedAt, created_at: input.createdAt,
  };
}

const photoMessageKeys = ["client_id", "content_type", "created_at", "kind", "meal", "photo_record_id",
  "photo_recorded_at", "sender_id", "sender_name", "sender_role", "sequence", "type"];

/**
 * Fields the server adds to a photo message after it was sent: the read
 * receipt, and "Delete for me" as stored now (`hidden_for`) and by the first
 * version (`hidden_by_sender`). They never make the message itself invalid;
 * `visibleSupportChatMessage` decides who it is hidden from.
 */
const addedPhotoMessageFields: Record<string, (value: unknown) => boolean> = {
  read_by_recipient: value => typeof value === "boolean",
  hidden_by_sender: value => typeof value === "boolean",
  hidden_for: value => Array.isArray(value) && value.every(uid => typeof uid === "string" && uid !== ""),
};

/**
 * The API shape of a stored photo message, or null if the document is not a
 * valid one: exactly the photo fields, plus only valid `addedPhotoMessageFields`,
 * sent by this client, with a known image type.
 */
export function toSupportChatPhotoMessage(
  id: string, clientId: string, data: Record<string, unknown> | undefined,
): SupportChatPhotoMessage | null {
  if (!data ||
      Object.keys(data).filter(key => !Object.hasOwn(addedPhotoMessageFields, key)).sort().join() !== photoMessageKeys.join() ||
      Object.entries(addedPhotoMessageFields).some(([key, valid]) => data[key] !== undefined && !valid(data[key])) ||
      data.kind !== supportChatMessageKind || data.client_id !== clientId || data.type !== mealPhotoMessageType ||
      !Number.isSafeInteger(data.sequence) || (data.sequence as number) < 1 ||
      data.sender_id !== clientId || data.sender_role !== "client" || typeof data.sender_name !== "string" ||
      typeof data.photo_record_id !== "string" || !photoRecordIdPattern.test(data.photo_record_id) ||
      typeof data.content_type !== "string" || !photoContentTypes.includes(data.content_type) ||
      !(data.photo_recorded_at instanceof Timestamp) || !(data.created_at instanceof Timestamp)) {
    return null;
  }
  const meal = storedMeal(data.meal);
  if (meal === undefined) return null;
  return {
    id, type: mealPhotoMessageType, sequence: data.sequence as number, sender_id: clientId, sender_role: "client",
    sender_name: data.sender_name,
    photo: {
      record_id: data.photo_record_id, content_type: data.content_type, meal,
      recorded_at: data.photo_recorded_at.toDate().toISOString(),
    },
    created_at: data.created_at.toDate().toISOString(),
  };
}

/** What `prepare` read for a new photo message; null when the conversation is locked. */
export interface PreparedPhotoMessage {
  clientId: string;
  photoRecordId: string;
  conversation: DocumentData;
  createConversation: boolean;
  senderName: string;
}

/**
 * Writes a meal-photo message in the same transaction as its new photo record
 * (B5 step 2). `prepare` only reads and must run after the caller's other
 * reads; `write` only writes, next to the record's `transaction.create`, so the
 * record and its message commit together or not at all.
 *
 * - Unlocked: one message (`transaction.create`, ID from the record ID), the
 *   next sequence, `message_count`, `last_message_at` and
 *   `last_client_message_at`, and one `chat.message_sent` event.
 * - No conversation yet but a valid first publication: the B3 fallback creates
 *   it in the same commit (one `chat.conversation_created` event).
 * - Locked: nothing (the photo is still saved and never added later).
 * Support Chat consent is not needed, and the text rate log is never touched.
 */
export class SupportChatPhotoMessageWriter {
  private readonly chat: SupportChatService;

  constructor(private readonly db: Firestore, private readonly audit: Pick<AuditWriter, "appendInTransaction">) {
    this.chat = new SupportChatService(db, audit);
  }

  async prepare(transaction: Transaction, clientId: string, photoRecordId: string): Promise<PreparedPhotoMessage | null> {
    const prepared = await this.chat.prepareConversation(transaction, clientId);
    if (!prepared) return null;
    const message = await transaction.get(this.messages(clientId).doc(supportChatPhotoMessageId(clientId, photoRecordId)));
    // A new record never has a message yet; anything else is not consistent data.
    if (message.exists) throw new SupportChatUnavailableError();
    const account = await transaction.get(this.db.collection("users").doc(clientId));
    const name = account.get("full_name");
    return {
      clientId, photoRecordId, conversation: prepared.data, createConversation: prepared.create,
      senderName: typeof name === "string" ? name : "",
    };
  }

  write(transaction: Transaction, prepared: PreparedPhotoMessage, photo: {
    contentType: string; meal: ScheduledMealIdentity | null; recordedAt: Timestamp;
    actor?: AuthenticatedUser; correlationId?: string;
  }): void {
    const { clientId, photoRecordId } = prepared;
    const sequence = messageCount(prepared.conversation) + 1;
    const now = FieldValue.serverTimestamp();
    const record = mealPhotoMessageRecord({
      clientId, sequence, senderName: prepared.senderName, photoRecordId, contentType: photo.contentType,
      meal: photo.meal, photoRecordedAt: photo.recordedAt, createdAt: now,
    });
    // Recovery has no signed-in request: the client is the actor, named as on the message.
    const actor = photo.actor ?? { uid: clientId, role: "client" as const, displayName: record.sender_name };
    const correlationId = photo.correlationId ?? randomUUID();
    const messageId = supportChatPhotoMessageId(clientId, photoRecordId);
    transaction.create(this.messages(clientId).doc(messageId), record);
    const latest = { message_count: sequence, last_message_at: now, last_client_message_at: now };
    if (prepared.createConversation) {
      this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.conversation, latest);
    } else {
      transaction.update(this.db.collection(supportChatCollection).doc(clientId), latest);
    }
    this.audit.appendInTransaction(transaction, {
      actor, action: "chat.message_sent", outcome: "succeeded",
      targetType: "support_chat", targetId: clientId, clientId, recordIds: [messageId], correlationId,
    });
  }

  private messages(clientId: string) {
    return this.db.collection(supportChatCollection).doc(clientId).collection("messages");
  }
}

/** Projects attachment metadata only. The message ID identifies the file within the conversation. */
function toSupportChatAttachmentMessage(
  id: string, clientId: string, data: Record<string, unknown>,
): SupportChatAttachmentMessage | null {
  const { attachment, sender_id, sender_role, sender_name, created_at, sequence } = data;
  if (data.kind !== supportChatMessageKind || data.client_id !== clientId ||
      typeof sender_id !== "string" || !sender_id ||
      (sender_role !== "client" && sender_role !== "staff") ||
      (sender_role === "client" && sender_id !== clientId) ||
      typeof sender_name !== "string" || !(created_at instanceof Timestamp) ||
      typeof sequence !== "number" || !Number.isSafeInteger(sequence) || sequence < 1) {
    return null;
  }
  const details = readSupportChatAttachmentDetails(attachment);
  if (!details) return null;
  return {
    id, type: attachmentMessageType, sequence, sender_id, sender_role, sender_name,
    created_at: created_at.toDate().toISOString(),
    attachment: details,
  };
}

export function readSupportChatAttachmentDetails(value: unknown): SupportChatAttachmentDetails | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const { file_name, content_type, size_bytes } = value as Record<string, unknown>;
  if (typeof file_name !== "string" || !file_name || file_name !== file_name.trim() ||
      file_name.length > 255 || file_name === "." || file_name === ".." ||
      !isWellFormedUtf16(file_name) || hasUnsupportedCharacter(file_name) || /[\\/\t\n]/.test(file_name) ||
      typeof content_type !== "string" || !Object.hasOwn(supportChatAttachmentExtensions, content_type) ||
      typeof size_bytes !== "number" || !Number.isSafeInteger(size_bytes) || size_bytes < 1) {
    return null;
  }
  return { file_name, content_type: content_type as SupportChatAttachmentContentType, size_bytes };
}

/** Converts a stored message to its public history fields, or null for an invalid record. */
export function toSupportChatTimelineMessage(
  id: string, clientId: string, data: Record<string, unknown> | undefined,
): SupportChatTimelineMessage | null {
  switch (data?.type) {
    case mealPhotoMessageType:
      return toSupportChatPhotoMessage(id, clientId, data);
    case attachmentMessageType:
      return toSupportChatAttachmentMessage(id, clientId, data);
    default:
      return toSupportChatMessage(id, clientId, data);
  }
}

export function visibleSupportChatMessage(
  id: string, clientId: string, data: DocumentData | undefined, viewerId: string, clearedThrough = 0,
): SupportChatTimelineMessage | null {
  if (data?.deleted_for_everyone === true || data?.sequence <= clearedThrough ||
      (Array.isArray(data?.hidden_for) && data.hidden_for.includes(viewerId)) ||
      (data?.hidden_by_sender === true && data.sender_id === viewerId)) return null;
  return toSupportChatTimelineMessage(id, clientId, data);
}

// Messages can no longer be deleted for everyone. Those deleted earlier stay
// hidden and remain valid pagination anchors.
function isDeletedMessage(data: DocumentData | undefined, clientId: string): boolean {
  return data?.kind === supportChatMessageKind && data.client_id === clientId &&
    data.deleted_for_everyone === true && Number.isSafeInteger(data.sequence) && data.sequence > 0;
}

function removalRevision(data: DocumentData, viewerId: string): number {
  const own = data.sender_visibility_revisions;
  return (data.visibility_revision ?? 0) + (own && Object.hasOwn(own, viewerId) ? own[viewerId] : 0);
}

function visibilityRevision(data: DocumentData, viewerId: string): number {
  return removalRevision(data, viewerId) + (data.edit_revision ?? 0);
}

/**
 * Rate limit: at most 30 new messages per sender in any rolling window. Each
 * accepted message is counted for 61 seconds (the 60-second limit plus one
 * second of margin). The log is `support_chat_rate_limits/{senderUid}` with
 * `sent_at`: the Firestore read times of the sender's recent accepted messages,
 * at most 30. "Now" is always the server read time of that log inside the send
 * transaction, never this server's clock.
 */
export const supportChatRateLimit = { maxMessages: 30, windowMillis: 61_000 } as const;
export const supportChatRateLimitCollection = "support_chat_rate_limits";

/**
 * The next rate log for a sender at `now`, or the seconds to wait. Entries
 * older than the window are dropped. Malformed logs fail closed.
 */
export function nextRateLog(
  stored: DocumentData | undefined, now: Timestamp,
): { sentAt: Timestamp[] } | { retryAfterSeconds: number } {
  const entries = stored?.sent_at === undefined ? [] : stored.sent_at;
  if (!Array.isArray(entries) || !entries.every(entry => entry instanceof Timestamp)) {
    throw new SupportChatUnavailableError();
  }
  const windowStart = now.toMillis() - supportChatRateLimit.windowMillis;
  const recent = (entries as Timestamp[]).filter(entry => entry.toMillis() > windowStart)
    .sort((a, b) => a.toMillis() - b.toMillis());
  if (recent.length >= supportChatRateLimit.maxMessages) {
    // The slot frees when the oldest counted entry leaves the window.
    const oldest = recent[recent.length - supportChatRateLimit.maxMessages]!;
    return { retryAfterSeconds: (oldest.toMillis() - windowStart) / 1000 };
  }
  return { sentAt: [...recent, now] };
}

/**
 * Message history paging. A page holds at most 50 messages, oldest first. The
 * first page (no `before`) is the newest messages; `next_before` is an opaque
 * cursor for the page before it, or null when nothing older is visible.
 *
 * The cursor is the ID of the oldest message on the page: a SHA-256 hex digest
 * the page already shows, which reveals no sequence number or message count.
 * The server looks it up in this client's conversation and pages below that
 * message's stored sequence, so a changed cursor or one from another
 * conversation is not found and refused (400). Sequences are assigned once and
 * never change, so pages neither repeat nor skip messages while new ones
 * arrive. Public messages carry no `sequence` (B5 privacy fix): its gaps would
 * reveal how many messages a reader cannot see.
 */
export const maxHistoryPageSize = 50;
export const historyQueryKeys = ["before", "limit", "include_attachments"] as const;

export const historyQueryErrors = {
  keys: "Use only the before, limit and include_attachments parameters.",
  before: "Supply a valid before value.",
  limit: `Supply a page size from 1 to ${maxHistoryPageSize}.`,
  attachments: "Use true to include attachments.",
} as const;

export interface HistoryQuery {
  /** The opaque cursor: a message ID in this conversation. */
  before?: string;
  limit: number;
  includeAttachments?: true;
}

export function parseHistoryQuery(query: unknown): HistoryQuery {
  const values = (query ?? {}) as Record<string, unknown>;
  if (typeof values !== "object" || Array.isArray(values) ||
      Object.keys(values).some(key => !(historyQueryKeys as readonly string[]).includes(key))) {
    throw new AccountInputError(historyQueryErrors.keys);
  }
  const integer = (value: unknown) => typeof value === "string" && /^[1-9][0-9]{0,15}$/.test(value) &&
    Number.isSafeInteger(Number(value)) ? Number(value) : undefined;
  const parsed: HistoryQuery = { limit: maxHistoryPageSize };
  if (values.before !== undefined) {
    if (typeof values.before !== "string" || !messageIdPattern.test(values.before)) {
      throw new AccountInputError(historyQueryErrors.before);
    }
    parsed.before = values.before;
  }
  if (values.limit !== undefined) {
    const limit = integer(values.limit);
    if (limit === undefined || limit > maxHistoryPageSize) throw new AccountInputError(historyQueryErrors.limit);
    parsed.limit = limit;
  }
  if (values.include_attachments !== undefined) {
    if (values.include_attachments !== "true") throw new AccountInputError(historyQueryErrors.attachments);
    parsed.includeAttachments = true;
  }
  return parsed;
}

/** The chat state route: the B3 state, with the message count once unlocked. */
export type SupportChatStateResponse =
  | { status: "locked" }
  | {
    status: "unlocked"; can_send: boolean; conversation: SupportChatConversation & { message_count: number };
    consent_update_required?: true;
  };

/** A message as the public API returns it: no `sequence`. */
export interface SupportChatReplyQuote {
  message_id: string;
  sender_id: string;
  sender_name: string;
  excerpt: string;
}

function replyQuote(
  message: SupportChatTimelineMessage | null, showPhotos: boolean, showAttachments: boolean,
): SupportChatReplyQuote | undefined {
  if (!message || (message.type === mealPhotoMessageType && !showPhotos) ||
      (message.type === attachmentMessageType && !showAttachments)) return undefined;
  const content = message.type === "text" ? message.text
    : message.type === attachmentMessageType
      ? (message.attachment.content_type === "audio/wav" ? "Voice message" : message.attachment.file_name)
      : "Meal photo";
  return {
    message_id: message.id, sender_id: message.sender_id, sender_name: message.sender_name,
    excerpt: chatExcerpt(content),
  };
}

function chatExcerpt(content: string): string {
  const characters = Array.from(content.replace(/\s+/gu, " ").trim());
  return characters.length > 140 ? characters.slice(0, 139).join("") + "…" : characters.join("");
}

interface StaffChatSummary {
  client_id: string;
  unread_count: number;
  preferences?: { archived: boolean; muted: boolean };
  latest: { preview: string; sender_role: SupportChatSenderRole; created_at: string } | null;
}

function inboxPreview(message: SupportChatTimelineMessage): string {
  if (message.type === "text") return chatExcerpt(message.text);
  if (message.type === mealPhotoMessageType) return "Meal photo";
  const contentType = message.attachment.content_type;
  if (contentType === "audio/wav") return "Voice message";
  if (photoContentTypes.includes(contentType)) return "Photo";
  return contentType === "application/pdf" ? "PDF document" : "Text file";
}

export type PublicSupportChatMessage =
  | Omit<SupportChatMessage, "sequence" | "reply_to_message_id">
  | Omit<SupportChatPhotoMessage, "sequence">
  | Omit<SupportChatAttachmentMessage, "sequence">;

export function publicSupportChatMessage(message: SupportChatTimelineMessage): PublicSupportChatMessage {
  if (message.type === "text") {
    const { sequence: _sequence, reply_to_message_id: _target, ...rest } = message;
    return rest;
  }
  const { sequence: _sequence, ...rest } = message;
  return rest;
}

export interface SupportChatHistoryPage {
  messages: (PublicSupportChatMessage & { seen_by_recipient?: true })[];
  next_before: string | null;
  visibility_revision?: number;
}

/** Messages read per query while filling a history page. */
export const historyScanBatchSize = 50;

/** When the account has no stored name, the message shows the role instead (never an e-mail address). */
export const fallbackSenderNames: Record<SupportChatSenderRole, string> = {
  client: "Client", staff: "FitNep staff", dietitian: "FitNep dietitian",
};

/**
 * What a dietitian may see of an open escalation: messages tagged with it that
 * they sent, or client texts staff selected or the client sent as a direct
 * reply to them. Never staff messages, photos or attachments.
 */
function messageIsInScope(actor: AuthenticatedUser, conversation: DocumentData, message?: DocumentData): boolean {
  if (actor.role !== "dietitian") return true;
  return message?.escalation_id === dietitianEscalationId(conversation) &&
    (message?.deleted_for_everyone === true || (message?.type === "text" &&
      (message.sender_id === actor.uid || message.sender_role === "client")));
}

function scopeQuery(messages: Query, actor: AuthenticatedUser, conversation: DocumentData): Query {
  return actor.role === "dietitian" ? messages.where("escalation_id", "==", dietitianEscalationId(conversation))
    : messages;
}

export class SupportChatMessageService {
  private readonly chat: SupportChatService;

  constructor(private readonly db: Firestore, private readonly audit: Pick<AuditWriter, "appendInTransaction">) {
    this.chat = new SupportChatService(db, audit);
  }

  async changeMessage(
    actor: AuthenticatedUser, clientId: string, messageId: string, input: unknown, correlationId: string,
  ): Promise<void> {
    if (actor.role !== "client" && actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    if (!messageIdPattern.test(messageId)) throw new AccountInputError("Supply a valid message ID.");
    if (!input || typeof input !== "object" || Array.isArray(input)) {
      throw new AccountInputError("Supply a message action.");
    }
    const body = input as Record<string, unknown>;
    const action = body.action;
    // There is deliberately no action that deletes a message for everyone.
    if ((action !== "edit" && action !== "hide") ||
        Object.keys(body).some(key => key !== "action" && !(action === "edit" && key === "text"))) {
      throw new AccountInputError("Supply a valid message action.");
    }
    const text = action === "edit" ? parseMessageText(body.text) : undefined;
    const ref = this.db.collection(supportChatCollection).doc(clientId);
    await runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();
      const snapshot = await transaction.get(ref.collection("messages").doc(messageId));
      const stored = snapshot.data();
      const prefs = chatPreferences(prepared.data, actor.uid);
      const message = visibleSupportChatMessage(messageId, clientId, stored, actor.uid, prefs.cleared_through);
      if (!stored || !message || !messageIsInScope(actor, prepared.data, stored) ||
          (message.type === mealPhotoMessageType && !await this.showsPhotos(transaction, actor, clientId))) {
        throw new SupportChatError(404, "message-not-found", "This message is no longer available.");
      }
      if (action === "edit" && message.sender_id !== actor.uid) throw new PrivateRecordAuthorizationError();
      if (action === "edit") {
        const age = snapshot.readTime.toMillis() - (stored.created_at as Timestamp).toMillis();
        if (message.type !== "text" || age < 0 || age >= messageEditWindowMillis) {
          throw new SupportChatError(409, "edit-window-closed", "Messages can only be edited within five minutes.");
        }
        if (text === message.text) return;
        transaction.update(snapshot.ref, { edited_text: text, edited_at: snapshot.readTime });
        transaction.update(ref, { edit_revision: FieldValue.increment(1) });
      } else {
        transaction.update(snapshot.ref, { hidden_for: FieldValue.arrayUnion(actor.uid) });
        transaction.update(ref, new FieldPath("sender_visibility_revisions", actor.uid), FieldValue.increment(1));
      }
      this.audit.appendInTransaction(transaction, {
        actor, action: action === "edit" ? "chat.message_edited" : "chat.message_hidden",
        outcome: "succeeded", targetType: "support_chat", targetId: clientId, clientId, recordIds: [messageId],
        correlationId,
      });
    });
  }

  changePreferences(actor: AuthenticatedUser, clientId: string, input: unknown, correlationId: string) {
    if (actor.role !== "client" && actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    if (!input || typeof input !== "object" || Array.isArray(input)) {
      throw new AccountInputError("Supply a conversation action.");
    }
    const entries = Object.entries(input);
    const [key, value] = entries[0] ?? [];
    if (entries.length !== 1 || typeof value !== "boolean" ||
        (key !== "archived" && key !== "muted" && (key !== "clear" || !value))) {
      throw new AccountInputError("Supply a valid conversation action.");
    }
    const ref = this.db.collection(supportChatCollection).doc(clientId);
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();
      const current = chatPreferences(prepared.data, actor.uid);
      const next = key === "clear" ? { ...current, cleared_through: messageCount(prepared.data) }
        : { ...current, [key]: value };
      if (prepared.create) {
        this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.data,
          { viewer_preferences: { [actor.uid]: next } });
      } else {
        transaction.update(ref, new FieldPath("viewer_preferences", actor.uid), next);
        if (key === "clear") {
          transaction.update(ref, new FieldPath("sender_visibility_revisions", actor.uid), FieldValue.increment(1));
        }
      }
      this.audit.appendInTransaction(transaction, {
        actor, action: "chat.preferences_updated", outcome: "succeeded",
        targetType: "support_chat", targetId: clientId, clientId, correlationId,
      });
      return next;
    });
  }

  /**
   * The chat state (`GET /support-chat/:clientId`). The B3 rules: `authorize(read)`,
   * then the stored conversation, or the unlock from the first valid publication
   * for plans published before publication recorded it. Locked writes nothing.
   * An unlocked read writes one `chat.read` event in the same transaction.
   */
  state(actor: AuthenticatedUser, clientId: string, correlationId: string): Promise<SupportChatStateResponse> {
    return runSupportChatTransaction(this.db, async transaction => {
      const { canSend, dietitianSharing } = await this.chat.authorize(transaction, actor, clientId, "read");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) return { status: "locked" };
      let conversation = { ...toConversation(clientId, prepared.data), message_count: messageCount(prepared.data) };
      if (actor.role === "dietitian") {
        conversation = { ...conversation, message_count: 0, last_message_at: null,
          last_client_message_at: null, last_staff_message_at: null };
      } else if (!prepared.create) {
        const showPhotos = await this.showsPhotos(transaction, actor, clientId);
        const hasRemovals = removalRevision(prepared.data, actor.uid) > 0;
        if (!showPhotos || hasRemovals) {
          conversation = { ...conversation, ...(await this.visibleSummary(transaction, actor, clientId, showPhotos,
            conversation, hasRemovals, chatPreferences(prepared.data, actor.uid).cleared_through)) };
        }
      }
      if (prepared.create) this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.data);
      this.appendRead(transaction, actor, clientId, correlationId);
      return { status: "unlocked", can_send: canSend, conversation,
        // Sharing given under earlier wording: the client must agree again before a dietitian sees anything.
        ...(actor.role === "client" && canSend && !dietitianSharing ? { consent_update_required: true as const } : {}) };
    });
  }

  /**
   * One page of history (`GET /support-chat/:clientId/messages`), oldest first:
   * text, meal photos, and attachments when requested. Same authorization as the state; locked
   * is 409 `support-chat-locked`. Each read writes one `chat.read` event naming
   * the returned message IDs only.
   *
   * Clients that do not request attachments still receive text and meal photos.
   * Staff see meal-photo messages
   * only while the client's Share meal photos is on; otherwise those messages
   * are left out entirely. Stored documents that are not valid messages are
   * left out too, never returned raw; a sequence that is not a whole number
   * fails the read, as the cursor would be unsafe.
   *
   * Paging: older sequences are read in batches of 50 until the page has
   * `limit` visible messages plus one more (which proves older visible ones
   * exist) or no messages are left, so hidden or damaged messages never end a
   * page early. `next_before` is the opaque cursor (the ID of the oldest
   * message on the page), or null when no older visible message exists. A
   * cursor must be a valid message of this conversation (any type, so a
   * consent change between pages does not break paging); otherwise 400.
   */
  history(
    actor: AuthenticatedUser, clientId: string, query: unknown, correlationId: string,
  ): Promise<SupportChatHistoryPage> {
    const { before, limit, includeAttachments } = parseHistoryQuery(query);
    const messages = this.db.collection(supportChatCollection).doc(clientId).collection("messages");
    return runSupportChatTransaction(this.db, async transaction => {
      await this.chat.authorize(transaction, actor, clientId, "read");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();
      const showPhotos = await this.showsPhotos(transaction, actor, clientId);
      const clearedThrough = chatPreferences(prepared.data, actor.uid).cleared_through;
      let cursor = Number.MAX_SAFE_INTEGER;
      if (before !== undefined) {
        const anchor = await transaction.get(messages.doc(before));
        const message = toSupportChatTimelineMessage(anchor.id, clientId, anchor.data());
        if (!messageIsInScope(actor, prepared.data, anchor.data()) ||
            (!message && !isDeletedMessage(anchor.data(), clientId))) throw new AccountInputError(historyQueryErrors.before);
        cursor = message?.sequence ?? anchor.get("sequence");
      }
      const visible: SupportChatTimelineMessage[] = [];
      const seenOwn = new Set<string>();
      while (visible.length <= limit) {
        // The range filter keeps the query to numeric sequences.
        const batch = await transaction.get(scopeQuery(messages, actor, prepared.data).where("sequence", ">", clearedThrough).where("sequence", "<", cursor)
          .orderBy("sequence", "desc").limit(historyScanBatchSize));
        for (const document of batch.docs) {
          const sequence = document.get("sequence");
          if (!Number.isSafeInteger(sequence) || sequence < 1) throw new SupportChatUnavailableError();
          cursor = sequence;
          const message = visibleSupportChatMessage(document.id, clientId, document.data(), actor.uid);
          if (!messageIsInScope(actor, prepared.data, document.data()) || !message || (message.type === mealPhotoMessageType && !showPhotos) ||
              (message.type === attachmentMessageType && !includeAttachments)) continue;
          if (message.sender_id === actor.uid && document.get("read_by_recipient") === true) seenOwn.add(message.id);
          visible.push(message);
          if (visible.length > limit) break;
        }
        if (batch.size < historyScanBatchSize) break;
      }
      const page = visible.slice(0, limit).reverse();
      const replyIds = [...new Set(page.flatMap(message =>
        message.type === "text" && message.reply_to_message_id ? [message.reply_to_message_id] : []))];
      const quotes = new Map<string, SupportChatReplyQuote | undefined>();
      if (replyIds.length) {
        // Look up quotes against today's sharing settings instead of copying private content into replies.
        const originals = await transaction.getAll(...replyIds.map(id => messages.doc(id)));
        for (const original of originals) {
          if (!messageIsInScope(actor, prepared.data, original.data())) continue;
          quotes.set(original.id, replyQuote(visibleSupportChatMessage(original.id, clientId, original.data(), actor.uid, clearedThrough),
            showPhotos, includeAttachments === true));
        }
      }
      for (const message of page) {
        if (message.type === "text" && message.reply_to_message_id) {
          const quote = quotes.get(message.reply_to_message_id);
          if (quote) message.reply_to = quote;
        }
      }
      if (actor.role === "dietitian") await recordEscalationOpened(this.db, transaction, clientId, prepared.data);
      if (prepared.create) this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.data);
      this.appendRead(transaction, actor, clientId, correlationId, page.map(message => message.id));
      const revision = visibilityRevision(prepared.data, actor.uid);
      return {
        messages: page.map(message => ({
          ...publicSupportChatMessage(message), ...(seenOwn.has(message.id) ? { seen_by_recipient: true } : {}),
        })),
        next_before: visible.length > limit ? page[0]!.id : null,
        ...(revision > 0 ? { visibility_revision: revision } : {}),
      };
    });
  }

  /** Mark the messages visible in the reader's chat and return receipts for their own sends. */
  receipts(actor: AuthenticatedUser, clientId: string, input: unknown): Promise<{
    seen_ids: string[]; read_ids: string[]; has_new_messages?: boolean; history_changed?: boolean;
  }> {
    const idList = (value: unknown): string[] => {
      if (!Array.isArray(value) || value.length > 30 ||
          value.some(id => typeof id !== "string" || !messageIdPattern.test(id))) {
        throw new AccountInputError("Supply up to 30 valid message IDs per receipt list.");
      }
      return value;
    };
    if (!input || typeof input !== "object" || Array.isArray(input)) {
      throw new AccountInputError("Supply the read and outgoing message IDs.");
    }
    const data = input as Record<string, unknown>;
    const read = new Set(idList(data.read_ids));
    const outgoing = new Set(idList(data.outgoing_ids));
    const ids = [...new Set([...read, ...outgoing])];
    const after = data.after_message_id;
    if (after !== undefined && after !== null && (typeof after !== "string" || !messageIdPattern.test(after))) {
      throw new AccountInputError("Supply a valid latest message ID.");
    }
    const knownRevision = data.visibility_revision;
    if (knownRevision !== undefined &&
        (typeof knownRevision !== "number" || !Number.isSafeInteger(knownRevision) || knownRevision < 0)) {
      throw new AccountInputError("Supply a valid message history revision.");
    }
    const conversation = this.db.collection(supportChatCollection).doc(clientId);
    const messages = conversation.collection("messages");
    return runSupportChatTransaction(this.db, async transaction => {
      const { canSend } = await this.chat.authorize(transaction, actor, clientId, "read");
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();
      const clearedThrough = chatPreferences(prepared.data, actor.uid).cleared_through;
      const revisionStatus = knownRevision === undefined ? {}
        : { history_changed: knownRevision !== visibilityRevision(prepared.data, actor.uid) };
      if (!canSend && actor.role === "client") return { seen_ids: [], read_ids: [], ...revisionStatus };

      const documents = ids.length ? await transaction.getAll(...ids.map(id => messages.doc(id))) : [];
      const showPhotos = (read.size > 0 || after !== undefined) && await this.showsPhotos(transaction, actor, clientId);
      let hasNew: boolean | undefined;
      if (after !== undefined) {
        const anchor = typeof after === "string" ? await transaction.get(messages.doc(after)) : null;
        const sequence = anchor && messageIsInScope(actor, prepared.data, anchor.data()) ? anchor.get("sequence") ?? 0 : 0;
        if (!Number.isSafeInteger(sequence) || sequence < 0) throw new SupportChatUnavailableError();
        let upper = Number.MAX_SAFE_INTEGER;
        hasNew = false;
        while (!hasNew) {
          const batch = await transaction.get(scopeQuery(messages, actor, prepared.data).where("sequence", ">", Math.max(sequence, clearedThrough))
            .where("sequence", "<", upper).orderBy("sequence", "desc").limit(historyScanBatchSize));
          hasNew = batch.docs.some(doc => {
            const message = visibleSupportChatMessage(doc.id, clientId, doc.data(), actor.uid);
            return messageIsInScope(actor, prepared.data, doc.data()) && message && (showPhotos || message.type !== mealPhotoMessageType);
          });
          if (batch.size < historyScanBatchSize) break;
          upper = batch.docs.at(-1)!.get("sequence");
        }
      }
      const seenIds: string[] = [];
      const readIds: string[] = [];
      for (const document of documents) {
        const message = visibleSupportChatMessage(document.id, clientId, document.data(), actor.uid, clearedThrough);
        if (!messageIsInScope(actor, prepared.data, document.data()) || !message) continue;
        const seen = document.get("read_by_recipient") === true;
        if (outgoing.has(message.id) && message.sender_id === actor.uid && seen) seenIds.push(message.id);
        if (read.has(message.id) && message.sender_role !== actor.role &&
            (message.sender_role !== "dietitian" || actor.role === "client") &&
            (message.type !== mealPhotoMessageType || showPhotos)) {
          readIds.push(message.id);
          if (!seen) transaction.update(document.ref, { read_by_recipient: true });
          if (actor.role === "staff" && prepared.data.staff_unread_message_id === message.id) {
            transaction.update(conversation, { staff_unread_message_id: FieldValue.delete() });
          }
          if (actor.role === "dietitian" && prepared.data.dietitian_unread_reply?.message_id === message.id) {
            transaction.update(conversation, { dietitian_unread_reply: FieldValue.delete() });
          }
        }
      }
      return { seen_ids: seenIds, read_ids: readIds, ...revisionStatus,
        ...(hasNew === undefined ? {} : { has_new_messages: hasNew }) };
    });
  }

  /** The staff inbox uses the same care team and consent checks as chat history. */
  async inboxForStaff(actor: AuthenticatedUser, input: unknown, correlationId: string): Promise<{
    unread_client_ids: string[]; summaries?: StaffChatSummary[];
  }> {
    if (actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    const body = input && typeof input === "object" ? input as Record<string, unknown> : {};
    const ids = body.client_ids;
    if (!Array.isArray(ids) || ids.length > 25 ||
        ids.some(id => typeof id !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(id))) {
      throw new AccountInputError("Supply up to 25 client IDs.");
    }
    if (body.include_summaries !== undefined && typeof body.include_summaries !== "boolean") {
      throw new AccountInputError("Supply include_summaries as a boolean.");
    }

    const includeSummaries = body.include_summaries === true;
    const entries = await Promise.all([...new Set<string>(ids)].map(async clientId => {
      try {
        return await runSupportChatTransaction(this.db, async transaction => {
          await this.chat.authorize(transaction, actor, clientId, "read");
          const ref = this.db.collection(supportChatCollection).doc(clientId);
          const data = (await transaction.get(ref)).data();
          if (!isSupportChatRecord(data) || data?.client_id !== clientId) return null;
          const { archived, muted, cleared_through: cleared } = chatPreferences(data, actor.uid);
          if (!includeSummaries && (archived || muted)) return { clientId, unread: false };
          const hasChanges = removalRevision(data, actor.uid) > 0;
          if (!includeSummaries && !hasChanges) {
            return { clientId, unread: typeof data.staff_unread_message_id === "string" };
          }

          const showPhotos = await this.showsPhotos(transaction, actor, clientId);
          const messages = ref.collection("messages");
          const incoming = messages.where("sender_role", "==", "client");
          const [latest, unreadCount] = await Promise.all([
            includeSummaries ? this.latestInboxMessage(transaction, clientId, messages, showPhotos, actor.uid, cleared) : null,
            muted ? 0 : hasChanges
              ? this.visibleUnreadCount(transaction, messages, clientId, actor.uid, cleared, showPhotos)
              : this.unreadCount(transaction, incoming).then(async total =>
                total - (showPhotos ? 0 : await this.unreadCount(transaction, incoming.where("type", "==", mealPhotoMessageType)))),
          ]);
          const summary: StaffChatSummary = {
            client_id: clientId,
            unread_count: unreadCount,
            ...(archived || muted ? { preferences: { archived, muted } } : {}),
            latest: latest && { preview: inboxPreview(latest), sender_role: latest.sender_role, created_at: latest.created_at },
          };
          if (latest || summary.unread_count > 0) {
            this.audit.appendInTransaction(transaction, {
              actor, action: "chat.inbox_viewed", outcome: "succeeded", targetType: "support_chat_inbox",
              targetId: actor.uid, clientId, correlationId, ...(latest ? { recordIds: [latest.id] } : {}),
            });
          }
          return { clientId, unread: !archived && summary.unread_count > 0, summary };
        });
      } catch (error) {
        if (error instanceof PrivateRecordAuthorizationError) return null;
        throw error;
      }
    }));
    return {
      unread_client_ids: entries.flatMap(entry => entry?.unread ? [entry.clientId] : []),
      ...(includeSummaries ? { summaries: entries.flatMap(entry => entry?.summary ? [entry.summary] : []) } : {}),
    };
  }

  private async unreadCount(transaction: Transaction, incoming: Query): Promise<number> {
    // Older messages omit the receipt field, so subtract the known reads.
    const [total, read] = await Promise.all([
      transaction.get(incoming.count()),
      transaction.get(incoming.where("read_by_recipient", "==", true).count()),
    ]);
    return total.data().count - read.data().count;
  }

  private async visibleUnreadCount(
    transaction: Transaction, messages: Query, clientId: string, uid: string, clearedThrough: number, showPhotos: boolean,
  ): Promise<number> {
    // Missing receipt fields on older rows also mean unread.
    const query = messages.where("sequence", ">", clearedThrough).orderBy("sequence", "desc");
    let batch = await transaction.get(query.limit(historyScanBatchSize));
    let unread = 0;
    while (!batch.empty) {
      for (const doc of batch.docs) {
        if (doc.get("sender_role") !== "client" || doc.get("read_by_recipient") === true) continue;
        const message = visibleSupportChatMessage(doc.id, clientId, doc.data(), uid);
        if (message && (showPhotos || message.type !== mealPhotoMessageType)) unread++;
      }
      if (batch.size < historyScanBatchSize) break;
      batch = await transaction.get(query.startAfter(batch.docs.at(-1)!).limit(historyScanBatchSize));
    }
    return unread;
  }

  private async latestInboxMessage(
    transaction: Transaction, clientId: string, messages: Query, showPhotos: boolean, viewerId: string, clearedThrough: number,
  ): Promise<SupportChatTimelineMessage | null> {
    const newest = messages.orderBy("sequence", "desc");
    let batch = await transaction.get(newest.limit(1));
    while (!batch.empty) {
      for (const doc of batch.docs) {
        if (doc.get("sequence") <= clearedThrough) return null;
        const message = visibleSupportChatMessage(doc.id, clientId, doc.data(), viewerId);
        if (message && (showPhotos || message.type !== mealPhotoMessageType)) return message;
      }
      batch = await transaction.get(newest.startAfter(batch.docs.at(-1)!).limit(historyScanBatchSize));
    }
    return null;
  }

  /**
   * Whether this reader sees meal-photo messages: the client always; staff only
   * while the client's Share meal photos is on (read in the caller's
   * transaction, so the answer matches the consent at read time).
   */
  private async showsPhotos(transaction: Transaction, actor: AuthenticatedUser, clientId: string): Promise<boolean> {
    return actor.role === "client" || (actor.role === "staff" &&
      (await new FirestorePrivacyPreferencesRepository(this.db).getForClient(clientId, transaction)).shareMealPhotos);
  }

  /** The sequence counter never moves backwards, even when messages leave someone's history. */
  private async visibleSummary(
    transaction: Transaction, actor: AuthenticatedUser, clientId: string, showPhotos: boolean,
    conversation: SupportChatConversation & { message_count: number }, hasRemovals: boolean, clearedThrough: number,
  ) {
    const messages = this.db.collection(supportChatCollection).doc(clientId).collection("messages");
    const photos = showPhotos || hasRemovals ? 0
      : (await transaction.get(messages.where("type", "==", mealPhotoMessageType).count())).data().count;
    let visibleCount = 0;
    let lastMessage: string | null = null;
    let lastClientMessage: string | null = null;
    let lastStaffMessage = hasRemovals ? null : conversation.last_staff_message_at;
    const waitingForStaff = () => hasRemovals && conversation.last_staff_message_at != null && !lastStaffMessage;
    let cursor = Number.MAX_SAFE_INTEGER;
    while (hasRemovals || !lastMessage || !lastClientMessage || waitingForStaff()) {
      const batch = await transaction.get(messages.where("sequence", ">", clearedThrough).where("sequence", "<", cursor)
        .orderBy("sequence", "desc").limit(historyScanBatchSize));
      for (const document of batch.docs) {
        const sequence = document.get("sequence");
        // As in history: a fractional or out-of-range sequence fails the read.
        if (!Number.isSafeInteger(sequence) || sequence < 1) throw new SupportChatUnavailableError();
        cursor = sequence;
        const message = visibleSupportChatMessage(document.id, clientId, document.data(), actor.uid);
        if (!message || (!showPhotos && message.type === mealPhotoMessageType)) continue;
        visibleCount++;
        lastMessage ??= message.created_at;
        if (message.sender_role === "client") lastClientMessage ??= message.created_at;
        if (message.sender_role !== "client") lastStaffMessage ??= message.created_at;
        if (!hasRemovals && lastMessage && lastClientMessage && !waitingForStaff()) break;
      }
      if (batch.size < historyScanBatchSize) break;
    }
    return {
      message_count: hasRemovals ? visibleCount : Math.max(0, conversation.message_count - photos),
      last_message_at: lastMessage, last_client_message_at: lastClientMessage,
      last_staff_message_at: hasRemovals ? lastStaffMessage : conversation.last_staff_message_at,
    };
  }

  private appendRead(
    transaction: Transaction, actor: AuthenticatedUser,
    clientId: string, correlationId: string, recordIds?: string[],
  ): void {
    this.audit.appendInTransaction(transaction, {
      actor, action: "chat.read", outcome: "succeeded", targetType: "support_chat", targetId: clientId, clientId,
      ...(recordIds ? { recordIds } : {}), correlationId,
    });
  }

  /**
   * Sends one text message. The body is validated before anything is read.
   * One transaction, all reads before any write:
   * 1. `authorize(send)`: account, role revision, own conversation or current
   *    care team, privacy acceptance and Support Chat consent;
   * 2. the message document (ID from sender, client and request ID);
   * 3. the conversation, which must be unlocked (the first valid publication
   *    unlocks one that does not exist yet, as for the chat state);
   * 4. for a new message only, the sender's rate log, read last so its read
   *    time is the latest server time in the transaction.
   * An identical retry returns the stored message (`created: false`), writes
   * nothing and uses no rate-limit slot; the same request ID with different
   * text is a conflict. A sender with 30 messages in the window gets 429.
   * Otherwise the message is created (never overwritten), the conversation's
   * count and last-message times are updated, the rate log gains the read time,
   * and `chat.message_sent` is written, all in one commit. Contention that
   * outlasts the bounded attempts is 503 `support-chat-busy`, never 429.
   * Sender details come only from the authenticated account.
   */
  async send(
    actor: AuthenticatedUser, clientId: string, input: unknown, correlationId: string,
  ): Promise<{ message: SupportChatMessage; created: boolean }> {
    const { text, requestId, replyToMessageId } = parseSendMessageInput(input);
    const messageId = supportChatMessageId(actor.uid, clientId, requestId);
    const fingerprint = messageFingerprint(text, replyToMessageId);
    const conversationRef = this.db.collection(supportChatCollection).doc(clientId);
    const messages = conversationRef.collection("messages");
    const messageRef = messages.doc(messageId);
    const rateLogRef = this.db.collection(supportChatRateLimitCollection).doc(actor.uid);

    const result = await runSupportChatTransaction(this.db, async transaction => {
      const { fullName, dietitianSharing } = await this.chat.authorize(transaction, actor, clientId, "send");
      const role = actor.role;
      if (role !== "client" && role !== "staff" && role !== "dietitian") throw new SupportChatUnavailableError();
      const existing = await transaction.get(messageRef);
      const prepared = await this.chat.prepareConversation(transaction, clientId);
      if (!prepared) throw supportChatErrors.locked();

      let replay: SupportChatMessage | null = null;
      if (existing.exists) {
        const stored = existing.data()!;
        const message = visibleSupportChatMessage(messageId, clientId, stored, actor.uid,
          chatPreferences(prepared.data, actor.uid).cleared_through);
        if (!message && toSupportChatMessage(messageId, clientId, stored)) throw supportChatErrors.messageRemoved();
        if (stored.deleted_for_everyone === true) throw supportChatErrors.messageRemoved();
        if (message?.type !== "text" || stored.sender_id !== actor.uid) throw new SupportChatUnavailableError();
        if (!messageIsInScope(actor, prepared.data, stored)) throw supportChatErrors.requestConflict();
        if (stored.request_fingerprint !== fingerprint || stored.reply_to_message_id !== replyToMessageId) {
          throw supportChatErrors.requestConflict();
        }
        replay = message;
      }

      let escalationId = role === "dietitian" ? dietitianEscalationId(prepared.data) : undefined;
      let quote: SupportChatReplyQuote | undefined;
      if (replyToMessageId) {
        const original = await transaction.get(messages.doc(replyToMessageId));
        const target = messageIsInScope(actor, prepared.data, original.data())
          ? visibleSupportChatMessage(original.id, clientId, original.data(), actor.uid, chatPreferences(prepared.data, actor.uid).cleared_through) : null;
        // The client explicitly shares this reply by quoting a message from the current dietitian.
        if (role === "client" && dietitianSharing && isOpenEscalation(prepared.data) &&
            target?.sender_role === "dietitian" && target.sender_id === prepared.data.dietitian_id &&
            original.get("escalation_id") === dietitianEscalationId(prepared.data) &&
            (await getCurrentAssignment(this.db, clientId, transaction))?.team.dietitianId === target.sender_id) {
          escalationId = dietitianEscalationId(prepared.data);
        }
        const showPhotos = target?.type !== mealPhotoMessageType || await this.showsPhotos(transaction, actor, clientId);
        quote = replyQuote(target, showPhotos, true);
        if (!quote && !replay) throw new AccountInputError(messageTextErrors.reply);
      }
      if (replay) return { replay, quote };
      const sequence = messageCount(prepared.data) + 1;
      const rateLog = await transaction.get(rateLogRef);
      const next = nextRateLog(rateLog.data(), rateLog.readTime);
      if ("retryAfterSeconds" in next) throw supportChatErrors.rateLimited(next.retryAfterSeconds);

      const now = FieldValue.serverTimestamp();
      transaction.create(messageRef, {
        kind: supportChatMessageKind, client_id: clientId, sequence, type: "text",
        sender_id: actor.uid, sender_role: role, sender_name: fullName || fallbackSenderNames[role],
        text, request_fingerprint: fingerprint, created_at: now,
        ...(escalationId ? { escalation_id: escalationId } : {}),
        ...(replyToMessageId ? { reply_to_message_id: replyToMessageId } : {}),
      });
      const latest = {
        message_count: sequence, last_message_at: now,
        [role === "client" ? "last_client_message_at" : "last_staff_message_at"]: now,
        ...(role === "client" ? { staff_unread_message_id: messageId } : {}),
        // Only a direct reply shared with the dietitian: never any other client message.
        ...(role === "client" && escalationId
          ? { dietitian_unread_reply: { escalation_id: escalationId, message_id: messageId } } : {}),
      };
      if (prepared.create) this.chat.createConversation(transaction, actor, clientId, correlationId, prepared.data, latest);
      else transaction.update(conversationRef, latest);
      transaction.set(rateLogRef, { sent_at: next.sentAt });
      this.audit.appendInTransaction(transaction, {
        actor, action: "chat.message_sent", outcome: "succeeded",
        targetType: "support_chat", targetId: clientId, clientId, recordIds: [messageId], correlationId,
      });
      return { replay: null, quote };
    });
    const stored = result.replay ? null : (await messageRef.get()).data();
    if (stored?.deleted_for_everyone === true || stored?.hidden_by_sender === true) throw supportChatErrors.messageRemoved();
    const message = result.replay ?? toSupportChatMessage(messageId, clientId, stored ?? undefined);
    if (!message) throw new SupportChatUnavailableError();
    if (result.quote) message.reply_to = result.quote;
    return { message, created: result.replay === null };
  }
}

/** The stored message count; conversations created before messages existed have none. */
export function messageCount(conversation: DocumentData): number {
  const count = conversation.message_count;
  if (count === undefined) return 0;
  if (!Number.isSafeInteger(count) || count < 0) throw new SupportChatUnavailableError();
  return count;
}
