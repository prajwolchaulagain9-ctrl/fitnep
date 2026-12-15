import type { Firestore, Transaction } from "firebase-admin/firestore";
import { nepalOffsetMinutes } from "./nepal_time";
import { firstValidPublication } from "./support_chat_unlock";

const checkInIntervalDays = 15;

/** The client's first verified publication anchors every 15-day BMI cycle. */
export async function readBmiCheckInSchedule(db: Firestore, clientId: string, transaction: Transaction) {
  const publication = await firstValidPublication(db, clientId, transaction, { requireRecordedTime: true });
  if (!publication) return null;

  // Shift into Nepal calendar time before counting days. The time of day of
  // the publication does not affect when the follow-up date begins.
  const planStart = new Date(publication.publishedAt.toMillis() + nepalOffsetMinutes * 60_000);
  const firstDue = new Date(planStart);
  firstDue.setUTCDate(firstDue.getUTCDate() + checkInIntervalDays);
  return {
    plan_id: publication.planId,
    plan_start_date: planStart.toISOString().slice(0, 10),
    first_due_date: firstDue.toISOString().slice(0, 10),
    every_days: checkInIntervalDays,
  };
}
