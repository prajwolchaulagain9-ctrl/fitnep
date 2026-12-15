import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AuditWriter } from "./audit";
import { recordedIntakeStatus } from "./client_intake_service";
import { publishedDietPlanFields, readOnboardingRecords } from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";
import { storedTimeMillis } from "./nepal_time";

/**
 * Support Chat unlock (Phase B3): a client is permanently eligible from their
 * first genuinely valid published diet plan. One resolver serves both the
 * plan publication transaction and the request-time fallback, so both record
 * the same plan and the same stored publication Timestamp.
 */

/**
 * Intake review history (`intake_review_history`) exists from 2026-11-25
 * (Nepal time); before that an intake re-request cannot be seen, so earlier
 * publications are never reconstructed as historically valid (owner rule).
 */
export const historicalEvidenceFrom = Date.parse("2026-11-25T00:00:00+05:45");

export interface FirstPublication {
  planId: string;
  /** The stored Firestore Timestamp of that publication, unchanged. */
  publishedAt: Timestamp;
}

/**
 * The client's earliest valid publication, or null. A publication counts when
 * either:
 * - history proves that at its time T (T from an immutable publication record,
 *   on or after `historicalEvidenceFrom`): a consultation had been completed,
 *   the intake was submitted or reviewed (not awaiting information), and a
 *   verified package existed; or
 * - the current authoritative rules (`readOnboardingRecords`,
 *   `publishedDietPlanFields`) accept the plan now, as for plan access.
 * Ties on time are broken by plan ID. History evidence is compared with
 * `provablyAtOrBefore`, never rounded to milliseconds.
 * Schedules can require a recorded publication time because the legacy
 * document dates can change when a plan is revised.
 */
export async function firstValidPublication(
  db: Firestore, clientId: string, transaction: Transaction,
  { requireRecordedTime = false }: { requireRecordedTime?: boolean } = {},
): Promise<FirstPublication | null> {
  const [records, plans] = await Promise.all([
    readOnboardingRecords(db, clientId, transaction, true, false),
    transaction.get(db.collection("diet_plans").where("client_id", "==", clientId).select(...planHistoryFields)),
  ]);
  const now = Date.now();
  let first: FirstPublication | null = null;
  const beats = (planId: string, publishedAt: Timestamp) =>
    !first || isEarlier(publishedAt, planId, first.publishedAt, first.planId);
  const consider = (planId: string, publishedAt: Timestamp) => {
    if (beats(planId, publishedAt)) first = { planId, publishedAt };
  };

  // Each plan's publication records are independent reads: run them together.
  const history = await Promise.all(plans.docs.map(async plan => ({
    plan, times: await publicationRecords(transaction, plan.ref, plan.id, clientId, plan.data()),
  })));
  for (const { plan, times } of history) {
    const data = plan.data();
    // Current rules: valid now for plan access (the same millisecond rule as the gate),
    // counted from its earliest qualifying publication.
    if (records.publicationAfter !== null) {
      const fields = publishedDietPlanFields(data, records.publicationAfter);
      if (fields) {
        const qualifying = times.filter(at => at.toMillis() >= records.publicationAfter! && at.toMillis() <= now);
        const legacy = requireRecordedTime
          ? null : storedPublication(data.published_at ?? fields.created_at ?? data.created_at);
        for (const at of qualifying.length ? qualifying : legacy ? [legacy] : []) consider(plan.id, at);
      }
    }
  }

  // History: immutable publication records on or after the evidence start, after a completed consultation.
  const consultation = storedTime(records.consultationCompleted);
  if (consultation === null) return first;
  const candidates = history.flatMap(({ plan, times }) => times
    .filter(at => at.toMillis() >= historicalEvidenceFrom && at.toMillis() <= now && provablyAtOrBefore(consultation, at))
    .map(at => ({ planId: plan.id, at })))
    // Only a candidate earlier than the current-rules result can change the answer, so the
    // intake and package history is read only when one exists.
    .filter(({ planId, at }) => beats(planId, at));
  if (!candidates.length) return first;
  const [intakeComplete, packageProven] = await Promise.all([
    intakeHistory(db, clientId, transaction), verifiedPackageHistory(db, clientId, transaction),
  ]);
  for (const { planId, at } of candidates) {
    if (packageProven(at) && intakeComplete(at)) consider(planId, at);
  }
  return first;
}

/**
 * Called by plan publication inside its transaction, after the publication
 * gate (`planPublishBlocker`) and before any write. Returns the step to run
 * with the publication writes: if the client has no conversation yet, it
 * creates it with the earliest valid publication (an earlier plan's stored
 * Timestamp when history or current rules show one; otherwise the plan being
 * published, at its `published_at` server timestamp in the same commit), plus
 * one `chat.conversation_created` event. An existing conversation is never
 * changed; concurrent publications both read it, so Firestore retries one.
 */
export async function prepareSupportChatUnlock(
  db: Firestore, transaction: Transaction, clientId: string,
): Promise<(publication: {
  planId: string; publishedAt: FieldValue; actor: AuthenticatedUser; correlationId: string;
  audit: Pick<AuditWriter, "appendInTransaction">;
}) => void> {
  const reference = db.collection("conversations").doc(clientId);
  const existing = await transaction.get(reference);
  const earlier = existing.exists ? null : await firstValidPublication(db, clientId, transaction);
  return ({ planId, publishedAt, actor, correlationId, audit }) => {
    if (existing.exists) return;
    transaction.create(reference, supportChatRecord(clientId, publishedAt,
      earlier ? earlier.planId : planId, earlier ? earlier.publishedAt : publishedAt));
    audit.appendInTransaction(transaction, {
      actor, action: "chat.conversation_created", outcome: "succeeded",
      targetType: "support_chat", targetId: clientId, clientId, correlationId,
    });
  };
}

export function supportChatRecord(
  clientId: string, createdAt: Timestamp | FieldValue, planId: string, unlockedAt: Timestamp | FieldValue,
) {
  return {
    kind: "support_chat", client_id: clientId, created_at: createdAt,
    unlocked_at: unlockedAt, unlocked_plan_id: planId,
    last_message_at: null, last_client_message_at: null, last_staff_message_at: null,
  };
}

/**
 * Projections: only the fields the resolver reads, never plan content or intake
 * answers. Plans: `publishedDietPlanFields` (status, revision, published.status,
 * published.created_at, published_at, created_at) and `first_published_at`.
 * Versions: scope, status and publication times. Intake: `recordedIntakeStatus`
 * (client_id, status, version, submitted_at, review_action).
 */
export const planHistoryFields = ["status", "revision", "published.status", "published.created_at",
  "published_at", "created_at", "first_published_at"] as const;
export const planVersionHistoryFields = ["client_id", "plan_id", "status", "created_at", "updated_at"] as const;
export const intakeHistoryFields = ["client_id", "status", "version", "submitted_at", "review_action"] as const;

/**
 * When a plan was published, from records that are never rewritten: published
 * versions (catalogue versions are created at publication with `created_at`;
 * day-wise versions get `status: "published"` and `updated_at` at publication
 * and are not changed afterwards) and the plan's `first_published_at`.
 */
async function publicationRecords(
  transaction: Transaction, plan: FirebaseFirestore.DocumentReference, planId: string, clientId: string,
  data: DocumentData,
): Promise<Timestamp[]> {
  const versions = await transaction.get(plan.collection("versions").where("status", "==", "published")
    .select(...planVersionHistoryFields));
  const times: Timestamp[] = [];
  for (const version of versions.docs) {
    const scope = version.data();
    if ((scope.client_id !== undefined && scope.client_id !== clientId) ||
        (scope.plan_id !== undefined && scope.plan_id !== planId)) continue;
    const at = scope.updated_at ?? scope.created_at;
    if (at instanceof Timestamp) times.push(at);
  }
  if (data.first_published_at instanceof Timestamp) times.push(data.first_published_at);
  return times;
}

/** Whether the intake was submitted or reviewed (not awaiting information) at a time, compared exactly. */
async function intakeHistory(
  db: Firestore, clientId: string, transaction: Transaction,
): Promise<(time: Timestamp) => boolean> {
  const intake = db.doc(`client_intakes/${clientId}`);
  const [[head], versions, reviews] = await Promise.all([
    transaction.getAll(intake, { fieldMask: [...intakeHistoryFields] }),
    transaction.get(intake.collection("versions").select(...intakeHistoryFields)),
    transaction.get(db.collection("intake_review_history").where("client_id", "==", clientId)),
  ]);
  const events: { at: Timestamp; complete: boolean; order: number }[] = [];
  for (const submission of [head, ...versions.docs]) {
    const data = submission?.data();
    if (!data || recordedIntakeStatus(clientId, data) === null) continue;
    const at = data.submitted_at;
    if (at instanceof Timestamp) events.push({ at, complete: true, order: 0 });
  }
  for (const review of reviews.docs) {
    const at = review.get("reviewed_at");
    const status = review.get("status");
    if (!(at instanceof Timestamp) || (status !== "reviewed" && status !== "information_requested")) continue;
    events.push({ at, complete: status === "reviewed", order: 1 });
  }
  events.sort((a, b) => compareTimestamps(a.at, b.at) || a.order - b.order);
  return time => {
    let complete = false;
    for (const event of events) {
      if (compareTimestamps(event.at, time) > 0) break;
      complete = event.complete;
    }
    return complete;
  };
}

/**
 * Whether a verified package is proven at or before a time. Evidence:
 * - for each activated membership (stored `status: "active"`, which never
 *   changes back; expiry is derived from its dates): its `start_at`
 *   (activation requires a start at or after the verification), the matching
 *   payment's own verification time (manual `verified_at`, checkout
 *   `reviewed_at`), and the `payment.verified` audit event for that payment
 *   and client;
 * - retained legacy `customer_purchases` under the client, on the same terms as
 *   `assignmentStatus`: `is_active` not false, `purchased_at` and `expires_at`
 *   Timestamps with `expires_at` later, at `purchased_at`. Expiry since then
 *   does not matter.
 */
async function verifiedPackageHistory(
  db: Firestore, clientId: string, transaction: Transaction,
): Promise<(time: Timestamp) => boolean> {
  const [memberships, purchases] = await Promise.all([
    transaction.get(db.collection("package_memberships")
      .where("client_id", "==", clientId).where("status", "==", "active")),
    transaction.get(db.collection("customer_purchases").doc(clientId).collection("purchases")),
  ]);
  const evidence: StoredTime[] = [];
  for (const purchase of purchases.docs) {
    const data = purchase.data();
    const purchasedAt = data.purchased_at;
    const expiresAt = data.expires_at;
    if (data.is_active === false || (data.customer_id !== undefined && data.customer_id !== clientId) ||
        !(purchasedAt instanceof Timestamp) || !(expiresAt instanceof Timestamp) ||
        compareTimestamps(expiresAt, purchasedAt) <= 0) continue;
    evidence.push(purchasedAt);
  }
  await Promise.all(memberships.docs.map(async membership => {
    const data = membership.data();
    const paymentId = data.payment_id;
    if (data.client_id !== clientId || typeof paymentId !== "string" || !paymentId) return;
    const start = storedTime(data.start_at);
    if (start !== null) evidence.push(start);
    const [payment, events] = await Promise.all([
      transaction.get(db.collection("payments").doc(paymentId)),
      transaction.get(db.collection("audit_events").where("target_id", "==", paymentId)),
    ]);
    const paid = payment.data();
    if (paid && paid.recipient_id === clientId && paid.membership_id === membership.id && paid.verified === true) {
      const verifiedAt = paid.method === "manual" && paid.status === "confirmed" ? storedTime(paid.verified_at)
        : paid.status === "verified" ? storedTime(paid.reviewed_at) : null;
      if (verifiedAt !== null) evidence.push(verifiedAt);
    }
    for (const event of events.docs) {
      const audit = event.data();
      const at = audit.occurred_at;
      if (audit.action === "payment.verified" && audit.outcome === "succeeded" && audit.status === "verified" &&
          audit.target_type === "payment" && audit.target_id === paymentId && audit.client_id === clientId &&
          at instanceof Timestamp) {
        evidence.push(at);
      }
    }
  }));
  return time => evidence.some(at => provablyAtOrBefore(at, time));
}

/** A stored time: an exact Firestore Timestamp, or epoch milliseconds from an ISO string or Date. */
type StoredTime = Timestamp | number;

function storedTime(value: unknown): StoredTime | null {
  if (value instanceof Timestamp) return value;
  const millis = storedTimeMillis(value);
  return Number.isFinite(millis) ? millis : null;
}

/**
 * Whether a stored time is certainly at or before `time`. Timestamps compare
 * exactly (seconds, then nanoseconds). A millisecond value (ISO strings and
 * Dates keep no finer precision, and are truncated) stands for its whole
 * millisecond, so it counts only before `time`'s own millisecond.
 */
export function provablyAtOrBefore(at: StoredTime, time: Timestamp): boolean {
  if (at instanceof Timestamp) return compareTimestamps(at, time) <= 0;
  return at < time.seconds * 1000 + Math.floor(time.nanoseconds / 1_000_000);
}

function compareTimestamps(a: Timestamp, b: Timestamp): number {
  return a.seconds !== b.seconds ? a.seconds - b.seconds : a.nanoseconds - b.nanoseconds;
}

function storedPublication(value: unknown): Timestamp | null {
  if (value instanceof Timestamp) return value;
  const millis = storedTimeMillis(value);
  return Number.isFinite(millis) ? Timestamp.fromMillis(millis) : null;
}

function isEarlier(at: Timestamp, planId: string, than: Timestamp, thanPlanId: string): boolean {
  const order = compareTimestamps(at, than);
  return order !== 0 ? order < 0 : planId < thanPlanId;
}
