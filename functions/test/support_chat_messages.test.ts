import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";

import { AccountInputError } from "../src/account_service";
import { SupportChatUnavailableError } from "../src/support_chat";
import {
  codePointLength, historyQueryErrors, isWellFormedUtf16, maxHistoryPageSize, parseHistoryQuery, maxMessageCodePoints, messageFingerprint, messageTextErrors, nextRateLog,
  supportChatRateLimit,
  parseMessageRequestId, parseMessageText, parseSendMessageInput, supportChatMessageId, supportChatMessageKind,
  toSupportChatMessage, mealPhotoMessageRecord, mealPhotoMessageType, supportChatPhotoMessageId,
  toSupportChatPhotoMessage, toSupportChatTimelineMessage, publicSupportChatMessage, visibleSupportChatMessage,
} from "../src/support_chat_messages";

const refused = (value: unknown, message: string) =>
  assert.throws(() => parseMessageText(value), (error: unknown) =>
    error instanceof AccountInputError && error.message === message, JSON.stringify(value));

describe("Support Chat message text (B4 step 2)", () => {
  it("trims surrounding whitespace and turns CRLF into LF", () => {
    assert.equal(parseMessageText("  Hello  "), "Hello");
    assert.equal(parseMessageText("\n\t Hello \t\n"), "Hello");
    assert.equal(parseMessageText("Line one\r\nLine two\r\n"), "Line one\nLine two");
    assert.equal(parseMessageText("\r\n\r\nHi\r\n\r\n"), "Hi");
    assert.equal(parseMessageText(" 　Hi﻿"), "Hi");   // Unicode spaces are trimmed as well
  });

  it("keeps newlines and tabs inside the message", () => {
    assert.equal(parseMessageText("Breakfast:\n\t- oats\n\t- tea"), "Breakfast:\n\t- oats\n\t- tea");
  });

  it("refuses non-text, empty and whitespace-only messages", () => {
    for (const value of [undefined, null, 42, true, ["Hi"], { text: "Hi" }]) refused(value, messageTextErrors.notText);
    for (const value of ["", " ", "\n\t \r\n", " 　"]) refused(value, messageTextErrors.empty);
  });

  it("counts Unicode code points: 1, 2,000 and 2,001, with emoji counted correctly", () => {
    assert.equal(maxMessageCodePoints, 2000);
    assert.equal(parseMessageText("a"), "a");
    assert.equal(parseMessageText("😀"), "😀");   // one code point, two UTF-16 units
    assert.equal(codePointLength("😀"), 1);
    const ascii = "a".repeat(2000);
    assert.equal(parseMessageText(ascii), ascii);
    refused("a".repeat(2001), messageTextErrors.tooLong);
    // 2,000 emoji are 4,000 UTF-16 units but 2,000 code points: allowed. One more is refused.
    const emoji = "😀".repeat(2000);
    assert.equal(emoji.length, 4000);
    assert.equal(parseMessageText(emoji), emoji);
    refused("😀".repeat(2001), messageTextErrors.tooLong);
    // The limit applies after trimming.
    assert.equal(parseMessageText(`   ${ascii}   `), ascii);
    // A combined emoji is several code points and counts as such.
    assert.equal(codePointLength("👍🏽"), 2);
    assert.equal(codePointLength("👩‍👩‍👧"), 5);
    refused("👍🏽".repeat(1001), messageTextErrors.tooLong);
    assert.equal(parseMessageText("👍🏽".repeat(1000)).length, 4000);
    assert.equal(messageTextErrors.tooLong, "Messages can be at most 2,000 characters.");
  });

  it("refuses C0 and C1 control characters other than newline and tab", () => {
    const controls = [
      ...Array.from({ length: 0x20 }, (_, code) => code).filter(code => code !== 0x09 && code !== 0x0a),
      0x7f, ...Array.from({ length: 0x20 }, (_, index) => 0x80 + index),
    ];
    assert.equal(controls.length, 30 + 1 + 32);
    for (const code of controls) {
      const character = String.fromCharCode(code);
      for (const text of [`Hi${character}there`, `${character}Hi`, `Hi${character}`]) {
        refused(text, messageTextErrors.unsupportedCharacters);
      }
    }
    // A CR is accepted only as part of CRLF.
    refused("Hi\rthere", messageTextErrors.unsupportedCharacters);
    refused("Hi\n\r", messageTextErrors.unsupportedCharacters);
  });

  it("refuses text-direction overrides and isolates", () => {
    for (let code = 0x202a; code <= 0x202e; code++) {
      refused(`Pay ${String.fromCharCode(code)}abc`, messageTextErrors.unsupportedCharacters);
    }
    for (let code = 0x2066; code <= 0x2069; code++) {
      refused(`Pay ${String.fromCharCode(code)}abc`, messageTextErrors.unsupportedCharacters);
    }
    // Neighbouring characters are ordinary text.
    for (const text of ["a b", "a b", "a⁥b", "a⁪b", "a‎b"]) {
      assert.equal(parseMessageText(text), text);
    }
  });

  it("refuses invalid UTF-16 (lone surrogates)", () => {
    for (const text of ["Hi \ud83d", "Hi \ude00 there", "\ud83d\ud83d", "\ude00\ud83d", "😀\ud83d"]) {
      assert.equal(isWellFormedUtf16(text), false, JSON.stringify(text));
      refused(text, messageTextErrors.invalidText);
    }
    assert.equal(isWellFormedUtf16("Hi 😀 there"), true);
    assert.equal(isWellFormedUtf16(""), true);
  });

  it("allows phone numbers, e-mail addresses, emoji and other Unicode text", () => {
    for (const text of [
      "Call me on +977 980-1234567 or 01-4412345.",
      "My e-mail is client.name+fitnep@example.com",
      "Thank you 🙏 see you tomorrow 😀",
      "मलाई आज धेरै भोक लाग्यो।",
      "Café, naïve, 你好, مرحبا, Привет",
      "<b>not html</b> & \"quotes\" 'single' `code`",
      "https://example.com/meal?x=1&y=2",
    ]) {
      assert.equal(parseMessageText(text), text);
    }
  });
});

describe("Support Chat send request body (B4 step 2)", () => {
  const requestId = "request-0123456789";

  it("accepts exactly text and request_id", () => {
    assert.deepEqual(parseSendMessageInput({ text: "  Hello\r\nthere ", request_id: requestId }),
      { text: "Hello\nthere", requestId });
  });

  it("validates request_id against [A-Za-z0-9_-]{16,128}", () => {
    for (const value of ["a".repeat(16), "A_b-9".repeat(4), "x".repeat(128)]) {
      assert.equal(parseMessageRequestId(value), value);
    }
    for (const value of [undefined, null, 1234567890123456, "a".repeat(15), "a".repeat(129), "request id with spaces",
      "request.0123456789", "request/0123456789", "ré-quest-0123456789", "request-0123456789\n", ""]) {
      assert.throws(() => parseMessageRequestId(value), (error: unknown) =>
        error instanceof AccountInputError && error.message === messageTextErrors.requestId, String(value));
    }
  });

  it("refuses unexpected keys and bodies that are not objects", () => {
    for (const body of [
      { text: "Hi", request_id: requestId, sender_id: "staff" },
      { text: "Hi", request_id: requestId, sender_role: "staff" },
      { text: "Hi", request_id: requestId, created_at: "2026-12-12T00:00:00Z" },
      { text: "Hi", request_id: requestId, type: "photo" },
      { message: "Hi", request_id: requestId },
      null, undefined, "Hi", 42, [], ["Hi", requestId],
    ]) {
      assert.throws(() => parseSendMessageInput(body), (error: unknown) =>
        error instanceof AccountInputError && error.message === messageTextErrors.body, JSON.stringify(body));
    }
    // Missing fields are refused by their own checks.
    assert.throws(() => parseSendMessageInput({ request_id: requestId }), /Send the message as text\./);
    assert.throws(() => parseSendMessageInput({ text: "Hi" }), /Supply a valid request ID\./);
    assert.throws(() => parseSendMessageInput({}), /Send the message as text\./);
  });
});

describe("Support Chat message model (B4 step 2)", () => {
  it("derives the same message ID for the same sender, conversation and request only", () => {
    const id = supportChatMessageId("staff-1", "client-1", "request-0123456789");
    assert.match(id, /^[a-f0-9]{64}$/);
    assert.equal(supportChatMessageId("staff-1", "client-1", "request-0123456789"), id);
    for (const other of [supportChatMessageId("staff-2", "client-1", "request-0123456789"),
      supportChatMessageId("staff-1", "client-2", "request-0123456789"),
      supportChatMessageId("staff-1", "client-1", "request-9876543210")]) {
      assert.notEqual(other, id);
    }
    // Field boundaries cannot be shifted to collide.
    assert.notEqual(supportChatMessageId("ab", "c", "request-0123456789"),
      supportChatMessageId("a", "bc", "request-0123456789"));
  });

  it("fingerprints the stored text so a retry with different text can be told apart", () => {
    assert.equal(messageFingerprint("Hello"), messageFingerprint("Hello"));
    assert.notEqual(messageFingerprint("Hello"), messageFingerprint("Hello!"));
    assert.match(messageFingerprint("😀"), /^[a-f0-9]{64}$/);
  });

  it("returns the API shape of a valid stored message and refuses anything else", () => {
    const createdAt = Timestamp.fromMillis(Date.parse("2026-12-12T10:00:00.000Z"));
    const stored = {
      kind: supportChatMessageKind, client_id: "client-1", sequence: 3, type: "text", sender_id: "staff-1",
      sender_role: "staff", sender_name: "Staff Member", text: "Hello", request_fingerprint: messageFingerprint("Hello"),
      created_at: createdAt,
    };
    assert.deepEqual(toSupportChatMessage("message-1", "client-1", stored), {
      id: "message-1", type: "text", sequence: 3, sender_id: "staff-1", sender_role: "staff", sender_name: "Staff Member",
      text: "Hello", created_at: "2026-12-12T10:00:00.000Z",
    });
    for (const change of [
      { kind: "support_chat" }, { client_id: "client-2" }, { type: "photo" }, { sequence: 0 }, { sequence: 1.5 },
      { sequence: "3" }, { sender_id: "" }, { sender_role: "dietitian" }, { sender_role: "admin" },
      { sender_name: null }, { text: 7 }, { created_at: "2026-12-12T10:00:00.000Z" },
    ]) {
      assert.equal(toSupportChatMessage("message-1", "client-1", { ...stored, ...change }), null, JSON.stringify(change));
    }
    assert.equal(toSupportChatMessage("message-1", "client-1", undefined), null);
  });

  it("reads a valid legacy text message without a type field as type text, and nothing malformed", () => {
    const createdAt = Timestamp.fromMillis(Date.parse("2026-12-12T10:00:00.000Z"));
    const legacy: Record<string, unknown> = {
      kind: supportChatMessageKind, client_id: "client-1", sequence: 2, sender_id: "client-1",
      sender_role: "client", sender_name: "Client", text: "Older hello", request_fingerprint: messageFingerprint("Older hello"),
      created_at: createdAt,
    };
    const expected = {
      id: "legacy-1", type: "text", sequence: 2, sender_id: "client-1", sender_role: "client", sender_name: "Client",
      text: "Older hello", created_at: "2026-12-12T10:00:00.000Z",
    };
    assert.deepEqual(toSupportChatMessage("legacy-1", "client-1", legacy), expected);
    // The timeline converter (history and state) reads it the same way.
    assert.deepEqual(toSupportChatTimelineMessage("legacy-1", "client-1", legacy), expected);
    // A present but wrong type is never treated as legacy: only a missing field is.
    for (const type of [null, undefined, "", "TEXT", "video", 1]) {
      assert.equal(toSupportChatTimelineMessage("legacy-1", "client-1", { ...legacy, type }), null, String(type));
    }
    // Malformed legacy documents: the same structure rules as typed text, plus a valid
    // fingerprint and no meal-photo fields.
    for (const change of [
      { kind: "support_chat" }, { client_id: "client-2" }, { sequence: 0 }, { sequence: 1.5 }, { sender_id: "" },
      { sender_role: "admin" }, { sender_name: null }, { text: 7 }, { created_at: "2026-12-12T10:00:00.000Z" },
      { request_fingerprint: "abc" }, { request_fingerprint: messageFingerprint("x").toUpperCase() },
      { photo_record_id: "photo-1" }, { content_type: "image/png" }, { meal: null }, { photo_recorded_at: createdAt },
      { photo: {} },
    ]) {
      assert.equal(toSupportChatTimelineMessage("legacy-1", "client-1", { ...legacy, ...change }), null,
        JSON.stringify(change));
    }
    for (const field of ["kind", "text", "request_fingerprint", "sender_id", "created_at", "sequence"]) {
      const missing = { ...legacy };
      delete missing[field];
      assert.equal(toSupportChatTimelineMessage("legacy-1", "client-1", missing), null, field);
    }
  });
});

describe("Support Chat rate limit (B4 step 4)", () => {
  const now = Timestamp.fromMillis(Date.parse("2026-12-12T10:00:00.000Z"));
  const ago = (millis: number) => Timestamp.fromMillis(now.toMillis() - millis);

  it("allows 30 messages per sender in a rolling 61-second window", () => {
    assert.deepEqual(supportChatRateLimit, { maxMessages: 30, windowMillis: 61_000 });
    assert.deepEqual(nextRateLog(undefined, now), { sentAt: [now] });
    assert.deepEqual(nextRateLog({}, now), { sentAt: [now] });
    const twentyNine = Array.from({ length: 29 }, (_, index) => ago(1_000 + index * 100));
    const allowed = nextRateLog({ sent_at: twentyNine }, now);
    assert(!("retryAfterSeconds" in allowed));
    assert.equal(allowed.sentAt.length, 30);
    assert.equal(allowed.sentAt.at(-1), now);
    // Kept in time order, oldest first.
    assert.deepEqual(allowed.sentAt.map(entry => entry.toMillis()),
      [...allowed.sentAt].map(entry => entry.toMillis()).sort((a, b) => a - b));
  });

  it("refuses the 31st message with the wait until a slot frees", () => {
    const thirty = Array.from({ length: 30 }, (_, index) => ago(index * 1_000));   // now, 1 s … 29 s ago
    assert.deepEqual(nextRateLog({ sent_at: thirty }, now), { retryAfterSeconds: 32 });   // the 29 s one leaves at 61 s
    const atEdge = Array.from({ length: 30 }, () => ago(60_999));
    assert.deepEqual(nextRateLog({ sent_at: atEdge }, now), { retryAfterSeconds: 0.001 });
    // More than 30 stored entries (never written by the service) still count correctly.
    const forty = Array.from({ length: 40 }, (_, index) => ago(index * 1_000));
    assert.deepEqual(nextRateLog({ sent_at: forty }, now), { retryAfterSeconds: 32 });   // 11 must leave: the 29 s one is last
  });

  it("drops entries 61 seconds old or older", () => {
    const expired = Array.from({ length: 30 }, (_, index) => ago(61_000 + index));
    assert.deepEqual(nextRateLog({ sent_at: expired }, now), { sentAt: [now] });
    const mixed = [...expired, ago(10_000), ago(60_000)];
    const next = nextRateLog({ sent_at: mixed }, now);
    assert(!("retryAfterSeconds" in next));
    assert.deepEqual(next.sentAt.map(entry => now.toMillis() - entry.toMillis()), [60_000, 10_000, 0]);
  });

  it("fails closed on a malformed rate log", () => {
    for (const stored of [{ sent_at: "x" }, { sent_at: [1] }, { sent_at: [now, "2026-12-12"] }, { sent_at: null }]) {
      assert.throws(() => nextRateLog(stored, now), SupportChatUnavailableError, JSON.stringify(stored));
    }
  });
});

describe("Support Chat history query (B4 step 5)", () => {
  const refused = (query: unknown, message: string) => assert.throws(() => parseHistoryQuery(query),
    (error: unknown) => error instanceof AccountInputError && error.message === message, JSON.stringify(query));

  it("defaults to the newest 50 and accepts before and limit as whole numbers", () => {
    assert.equal(maxHistoryPageSize, 50);
    assert.deepEqual(parseHistoryQuery({}), { limit: 50 });
    assert.deepEqual(parseHistoryQuery(undefined), { limit: 50 });
    const cursor = "a".repeat(64);
    assert.deepEqual(parseHistoryQuery({ before: cursor, limit: "10" }), { before: cursor, limit: 10 });
    assert.deepEqual(parseHistoryQuery({ limit: "1" }), { limit: 1 });
    assert.deepEqual(parseHistoryQuery({ limit: "50" }), { limit: 50 });
    assert.deepEqual(parseHistoryQuery({ before: "0123456789abcdef".repeat(4) }),
      { before: "0123456789abcdef".repeat(4), limit: 50 });
  });

  it("refuses invalid cursors, page sizes and other parameters", () => {
    // The cursor is a message ID (64 lowercase hex digits), never a sequence number.
    for (const before of ["0", "-1", "1", "31", "1.5", "abc", "", "a".repeat(63), "a".repeat(65), "A".repeat(64),
      "g".repeat(64), " " + "a".repeat(63), "MzE=", "{\"sequence\":31}", ["a".repeat(64), "b".repeat(64)], { gt: "1" }]) {
      refused({ before }, historyQueryErrors.before);
    }
    for (const limit of ["0", "51", "100", "-5", "2.5", "", "ten", ["10"]]) refused({ limit }, historyQueryErrors.limit);
    for (const query of [{ after: "3" }, { cursor: "3" }, { before: "3", order: "asc" }, ["before"]]) {
      refused(query, historyQueryErrors.keys);
    }
  });

  it("includes attachments only when explicitly requested", () => {
    assert.deepEqual(parseHistoryQuery({ include_attachments: "true" }), { limit: 50, includeAttachments: true });
    for (const value of ["false", "1", ["true"]]) {
      refused({ include_attachments: value }, historyQueryErrors.attachments);
    }
  });
});

describe("Support Chat attachment messages", () => {
  const attachment = { file_name: "Care notes.pdf", content_type: "application/pdf", size_bytes: 510 };
  const stored = {
    kind: supportChatMessageKind, client_id: "client-1", type: "attachment", sequence: 3,
    sender_id: "staff-1", sender_role: "staff", sender_name: "Hari",
    created_at: Timestamp.fromMillis(Date.parse("2026-12-15T06:00:00Z")),
    attachment: { ...attachment, storage_key: "internal-reference" },
  };

  it("projects only file metadata and the message envelope", () => {
    const message = toSupportChatTimelineMessage("message-3", "client-1", stored);
    assert(message);
    assert.deepEqual(publicSupportChatMessage(message), {
      id: "message-3", type: "attachment", sender_id: "staff-1", sender_role: "staff",
      sender_name: "Hari", created_at: "2026-12-15T06:00:00.000Z", attachment,
    });
    assert.equal(toSupportChatTimelineMessage("message-3", "client-1", {
      ...stored, sender_id: "client-1", sender_role: "client",
      attachment: { file_name: "Photo.png", content_type: "image/png", size_bytes: 45 },
    })?.type, "attachment");
  });

  it("rejects invalid metadata and mismatched clients or senders", () => {
    for (const change of [
      { file_name: "../notes.pdf" }, { file_name: "dir\\notes.pdf" }, { file_name: " " },
      { content_type: "text/html" }, { size_bytes: 0 }, { size_bytes: 1.5 },
    ]) {
      assert.equal(toSupportChatTimelineMessage("message-3", "client-1", {
        ...stored, attachment: { ...attachment, ...change },
      }), null, JSON.stringify(change));
    }
    assert.equal(toSupportChatTimelineMessage("message-3", "other", stored), null);
    assert.equal(toSupportChatTimelineMessage("message-3", "client-1", { ...stored, sender_role: "client" }), null);
    const { type: _type, ...untyped } = stored;
    assert.equal(toSupportChatTimelineMessage("message-3", "client-1", {
      ...untyped, text: "Looks like legacy text", request_fingerprint: messageFingerprint("Looks like legacy text"),
    }), null);
  });
});

describe("Support Chat meal-photo message model (B5 step 1)", () => {
  const meal = { plan_id: "plan-1", plan_version: 2, scheduled_date: "2026-12-12", meal_key: "meal-0" };
  const recordId = "meal-" + "a".repeat(64);
  const recordedAt = Timestamp.fromMillis(Date.parse("2026-12-12T06:30:00.000Z"));
  const createdAt = Timestamp.fromMillis(Date.parse("2026-12-12T06:30:01.500Z"));
  const stored = () => mealPhotoMessageRecord({
    clientId: "client-1", sequence: 4, senderName: "  Asha Client ", photoRecordId: recordId,
    contentType: "image/jpeg", meal, photoRecordedAt: recordedAt, createdAt,
  }) as unknown as Record<string, unknown>;

  it("derives one stable ID per photo record, never equal to a text message ID", () => {
    const id = supportChatPhotoMessageId("client-1", recordId);
    assert.match(id, /^[a-f0-9]{64}$/);
    assert.equal(supportChatPhotoMessageId("client-1", recordId), id);
    assert.notEqual(supportChatPhotoMessageId("client-2", recordId), id);
    assert.notEqual(supportChatPhotoMessageId("client-1", "meal-" + "b".repeat(64)), id);
    // Shifting characters between the parts cannot collide.
    assert.notEqual(supportChatPhotoMessageId("ab", "c"), supportChatPhotoMessageId("a", "bc"));
    // A text message whose request ID equals the record ID is a different message.
    assert.notEqual(supportChatMessageId("client-1", "client-1", recordId), id);
  });

  it("builds a stored record with no text and no fingerprint, sent by the client", () => {
    const record = stored();
    assert.deepEqual(record, {
      kind: supportChatMessageKind, client_id: "client-1", sequence: 4, type: "meal_photo",
      sender_id: "client-1", sender_role: "client", sender_name: "Asha Client", photo_record_id: recordId,
      content_type: "image/jpeg", meal, photo_recorded_at: recordedAt, created_at: createdAt,
    });
    assert.equal(mealPhotoMessageType, "meal_photo");
    assert(!("text" in record) && !("request_fingerprint" in record));
    // No stored name: the role, as for text messages.
    assert.equal(mealPhotoMessageRecord({ clientId: "client-1", sequence: 1, senderName: " ", photoRecordId: recordId,
      contentType: "image/png", meal: null, photoRecordedAt: recordedAt, createdAt }).sender_name, "Client");
    // The meal is copied, never shared with the caller's object.
    assert.notEqual(record.meal, meal);
  });

  it("refuses to build a record from invalid parts", () => {
    const base = { clientId: "client-1", sequence: 1, senderName: "Asha", photoRecordId: recordId,
      contentType: "image/webp", meal, photoRecordedAt: recordedAt, createdAt };
    for (const change of [{ sequence: 0 }, { sequence: 1.5 }, { clientId: "" }, { photoRecordId: "bad/id" },
      { photoRecordId: "" }, { contentType: "image/gif" }, { contentType: "text/plain" },
      { meal: { ...meal, plan_version: 0 } }, { meal: { ...meal, scheduled_date: "2026-02-30" } },
      { meal: { ...meal, extra: "x" } }, { photoRecordedAt: "2026-12-12" }]) {
      assert.throws(() => mealPhotoMessageRecord({ ...base, ...change } as Parameters<typeof mealPhotoMessageRecord>[0]),
        SupportChatUnavailableError, JSON.stringify(change));
    }
  });

  it("converts a stored photo message to the API shape with type, photo details and no text", () => {
    const message = toSupportChatPhotoMessage("photo-message-1", "client-1", stored());
    assert.deepEqual(message, {
      id: "photo-message-1", type: "meal_photo", sequence: 4, sender_id: "client-1", sender_role: "client",
      sender_name: "Asha Client", created_at: "2026-12-12T06:30:01.500Z",
      photo: { record_id: recordId, content_type: "image/jpeg", meal, recorded_at: "2026-12-12T06:30:00.000Z" },
    });
    assert(!("text" in message!) && !JSON.stringify(message).includes("fingerprint"));
    const unscheduled = toSupportChatPhotoMessage("photo-message-2", "client-1", { ...stored(), meal: null });
    assert.equal(unscheduled?.photo.meal, null);
    // The combined converter picks the right shape for each type.
    assert.deepEqual(toSupportChatTimelineMessage("photo-message-1", "client-1", stored()), message);
    const text = { kind: supportChatMessageKind, client_id: "client-1", sequence: 5, type: "text", sender_id: "staff-1",
      sender_role: "staff", sender_name: "Staff", text: "Looks good", request_fingerprint: messageFingerprint("Looks good"),
      created_at: createdAt };
    assert.deepEqual(toSupportChatTimelineMessage("text-1", "client-1", text), toSupportChatMessage("text-1", "client-1", text));
    assert.equal(toSupportChatTimelineMessage("text-1", "client-1", text)?.type, "text");
  });

  it("keeps a photo message valid once it was read or hidden, and hides it only from those who hid it", () => {
    const message = toSupportChatPhotoMessage("m", "client-1", stored());
    assert(message);
    const seenBy = (added: Record<string, unknown>) => ["client-1", "staff-1", "staff-2"].filter(viewer => {
      const seen = visibleSupportChatMessage("m", "client-1", { ...stored(), ...added }, viewer);
      // Whoever sees it gets the same message, without the added fields.
      if (seen) assert.deepEqual(seen, message);
      return seen !== null;
    });
    assert.deepEqual(seenBy({ read_by_recipient: true }), ["client-1", "staff-1", "staff-2"]);
    assert.deepEqual(seenBy({ hidden_for: [] }), ["client-1", "staff-1", "staff-2"]);
    assert.deepEqual(seenBy({ hidden_for: ["client-1"] }), ["staff-1", "staff-2"]);
    assert.deepEqual(seenBy({ hidden_for: ["staff-1"], read_by_recipient: true }), ["client-1", "staff-2"]);
    assert.deepEqual(seenBy({ hidden_for: ["client-1", "staff-1", "staff-2"] }), []);
    // As the first version stored it: hidden from the sender.
    assert.deepEqual(seenBy({ hidden_by_sender: true }), ["staff-1", "staff-2"]);
    assert.deepEqual(seenBy({ deleted_for_everyone: true, hidden_for: ["staff-1"] }), []);
  });

  it("treats damaged photo messages as invalid", () => {
    for (const change of [
      { text: "hidden" }, { request_fingerprint: "abc" }, { extra: 1 }, { kind: "other" }, { client_id: "client-2" },
      { type: "text" }, { sequence: 0 }, { sequence: 2.5 }, { sequence: "4" }, { sender_id: "staff-1" },
      { sender_role: "staff" }, { sender_name: null }, { photo_record_id: "bad/id" }, { photo_record_id: 7 },
      { content_type: "image/gif" }, { meal: { ...meal, meal_key: "" } }, { meal: { ...meal, extra: "x" } },
      { meal: "breakfast" }, { meal: [] }, { photo_recorded_at: "2026-12-12" }, { created_at: null },
      { hidden_for: "staff-1" }, { hidden_for: null }, { hidden_for: [7] }, { hidden_for: [""] },
      { hidden_for: { 0: "staff-1" } }, { hidden_by_sender: "yes" }, { read_by_recipient: 1 },
      { hidden_for: ["staff-1"], extra: 1 }, { edited_text: "Changed" }, { escalation_id: "e-1" },
    ]) {
      assert.equal(toSupportChatPhotoMessage("m", "client-1", { ...stored(), ...change }), null, JSON.stringify(change));
    }
    const missing = stored();
    delete missing.meal;
    assert.equal(toSupportChatPhotoMessage("m", "client-1", missing), null);
    assert.equal(toSupportChatPhotoMessage("m", "client-1", undefined), null);
    // The text converter never accepts a photo message, and the photo converter never a text one.
    assert.equal(toSupportChatMessage("m", "client-1", stored()), null);
    assert.equal(toSupportChatTimelineMessage("m", "client-1", { ...stored(), type: "video" }), null);
  });
});
