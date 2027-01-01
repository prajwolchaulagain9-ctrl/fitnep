import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp } from "firebase-admin/firestore";

import {
  nextRateLog, mealPhotoMessageRecord, toSupportChatPhotoMessage, visibleSupportChatMessage,
} from "../src/support_chat_messages";

describe("Given a busy Support Chat, when senders reach the rate limit, then they must wait for a free slot", () => {
  const now = Timestamp.fromMillis(Date.parse("2026-12-12T10:00:00.000Z"));
  const ago = (millis: number) => Timestamp.fromMillis(now.toMillis() - millis);

  // Limits flooding to 30 messages in 61 seconds. The wait it reports has to be exact, or the app would try
  // again too early.
  it("Given 30 recent messages, when a 31st is sent, then the refusal includes the wait for a free slot", () => {
    const thirty = Array.from({ length: 30 }, (_, index) => ago(index * 1_000));   // now, 1 s … 29 s ago
    assert.deepEqual(nextRateLog({ sent_at: thirty }, now), { retryAfterSeconds: 32 });   // the 29 s one leaves at 61 s
    const atEdge = Array.from({ length: 30 }, () => ago(60_999));
    assert.deepEqual(nextRateLog({ sent_at: atEdge }, now), { retryAfterSeconds: 0.001 });
    // More than 30 stored entries (never written by the service) still count correctly.
    const forty = Array.from({ length: 40 }, (_, index) => ago(index * 1_000));
    assert.deepEqual(nextRateLog({ sent_at: forty }, now), { retryAfterSeconds: 32 });   // 11 must leave: the 29 s one is last
  });
});

describe("Given a meal photo in chat, when viewers read or hide it, then visibility remains viewer-specific", () => {
  const meal = { plan_id: "plan-1", plan_version: 2, scheduled_date: "2026-12-12", meal_key: "meal-0" };
  const recordId = "meal-" + "a".repeat(64);
  const recordedAt = Timestamp.fromMillis(Date.parse("2026-12-12T06:30:00.000Z"));
  const createdAt = Timestamp.fromMillis(Date.parse("2026-12-12T06:30:01.500Z"));
  const stored = () => mealPhotoMessageRecord({
    clientId: "client-1", sequence: 4, senderName: "  Asha Client ", photoRecordId: recordId,
    contentType: "image/jpeg", meal, photoRecordedAt: recordedAt, createdAt,
  }) as unknown as Record<string, unknown>;

  // Regression protection: reading or hiding a photo once made it look damaged, so it disappeared for
  // everybody.
  it("Given a photo message, when it is read or hidden, then it remains valid and only viewers who hid it lose visibility", () => {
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
});
