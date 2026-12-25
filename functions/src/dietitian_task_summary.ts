import { Firestore, Timestamp } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor } from "./account_service";
import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate, storedTimeMillis } from "./nepal_time";

/** Finished work in one period. Counts only. */
export interface CompletedTasks {
  intake_reviews: number;
  consultations: number;
  follow_ups: number;
  plans_submitted: number;
}
export interface DietitianTaskSummary {
  /** The Nepal calendar day the counts are for (YYYY-MM-DD); the month is its month so far. */
  date: string;
  today: CompletedTasks;
  this_month: CompletedTasks;
}

/** The start of the Nepal day and month that hold `now`. */
export function nepalPeriodStarts(now: number): { date: string; day: number; month: number } {
  const date = nepalCalendarDate(now);
  return {
    date, day: Date.parse(date + "T00:00:00+05:45"), month: Date.parse(date.slice(0, 7) + "-01T00:00:00+05:45"),
  };
}

/** One finished task: `key` keeps repeated work on the same thing at one per period. */
type Finished = { key: string; at: number };

export function countFinished(finished: readonly Finished[], from: number, now: number): number {
  return new Set(finished.filter(({ at }) => at >= from && at <= now).map(({ key }) => key)).size;
}

/**
 * What this dietitian finished today and this month, in Nepal time, counted on
 * request from the records written when the work was done:
 *
 * - `intake_reviews`: submitted intakes they reviewed or sent back for
 *   information, once per intake version;
 * - `plans_submitted`: diet plans they sent for staff review, once per plan;
 * - `consultations`: consultations they completed;
 * - `follow_ups`: client follow-ups they completed.
 *
 * It is the person's own work, so it still counts when a client has since moved
 * to another dietitian; only counts leave, never a client, plan or time. Support
 * concerns are not counted: ended escalations must not be shown in any form.
 * There is no percentage, because open work is not a share of finished work.
 *
 * Each query reads only the current month and needs its composite index
 * (`firestore.indexes.json`). One aggregate audit event is recorded.
 */
export async function dietitianTaskSummary(
  db: Firestore, actor: AuthenticatedUser, correlationId: string, now = Date.now(),
  audit: Pick<AuditWriter, "append"> = new FirestoreAuditWriter(db),
): Promise<DietitianTaskSummary> {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const { date, day, month } = nepalPeriodStarts(now);
  const since = Timestamp.fromMillis(month);
  const [reviews, plans, consultations, followUps] = await db.runTransaction(async transaction => {
    const account = await transaction.get(db.collection("users").doc(actor.uid));
    if (!accountMatchesActor(accountFrom(actor.uid, account.data()), actor)) throw new PermissionDeniedError();
    const [audited, visits, tasks] = await Promise.all([
      transaction.get(db.collection("audit_events").where("actor_id", "==", actor.uid)
        .where("action", "in", ["intake.reviewed", "intake.information_requested", "plan.submitted"])
        .where("occurred_at", ">=", since).select("action", "target_id", "version", "occurred_at")),
      transaction.get(db.collection("consultations").where("completed_by", "==", actor.uid)
        .where("completed_at", ">=", since).select("status", "completed_at")),
      // Follow-ups store ISO times, which sort in time order.
      transaction.get(db.collection("tasks").where("completed_by", "==", actor.uid)
        .where("completed_at", ">=", since.toDate().toISOString()).select("kind", "status", "completed_at")),
    ]);
    const events = audited.docs.map(doc => ({ plan: doc.get("action") === "plan.submitted",
      target: String(doc.get("target_id")), version: doc.get("version"), at: storedTimeMillis(doc.get("occurred_at")) }));
    return [
      events.filter(event => !event.plan).map(({ target, version, at }) => ({ key: `${target}/${version}`, at })),
      events.filter(event => event.plan).map(({ target, at }) => ({ key: target, at })),
      visits.docs.filter(doc => doc.get("status") === "completed")
        .map(doc => ({ key: doc.id, at: storedTimeMillis(doc.get("completed_at")) })),
      tasks.docs.filter(doc => doc.get("kind") === "follow_up" && doc.get("status") === "completed")
        .map(doc => ({ key: doc.id, at: storedTimeMillis(doc.get("completed_at")) })),
    ];
  }, { readOnly: true });
  const count = (from: number): CompletedTasks => ({
    intake_reviews: countFinished(reviews!, from, now), consultations: countFinished(consultations!, from, now),
    follow_ups: countFinished(followUps!, from, now), plans_submitted: countFinished(plans!, from, now),
  });
  await audit.append({
    actor, action: "dashboard.summary_viewed", targetType: "dietitian_dashboard", targetId: actor.uid,
    dietitianId: actor.uid, outcome: "succeeded", correlationId,
  });
  return { date, today: count(day), this_month: count(month) };
}
