import { Firestore } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { latestOnboardingPlan } from "./assigned_clients";
import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import {
  latestPlanStatus, onboardingSharingEnabled, readOnboardingPlans, readOnboardingRecords,
} from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";
import { readPendingIntake } from "./pending_intake_reviews";

/** The only fields the dietitian Home summary ever returns: five counts. */
export interface DietitianDashboardSummary {
  assigned_clients: number;
  intakes_to_review: number;
  plans_awaiting_review: number;
  plans_to_prepare: number;
  plans_returned: number;
}

/** Which count, if any, a currently assigned client adds to besides `assigned_clients`. */
type PlanTask = "awaiting_review" | "to_prepare" | "returned" | null;

/** Clients checked at the same time, so a large caseload does not open hundreds of reads at once. */
const concurrency = 20;

/**
 * Counts for the dietitian Home (D2b), computed on request with no stored
 * counters and no change to any write path.
 *
 * - `assigned_clients`: clients whose current assignment names this dietitian,
 *   using `getCurrentAssignment` (active assignment, active client and
 *   dietitian accounts, current role revisions), exactly as the Clients list.
 * - `intakes_to_review`: of those, clients who share nutrition records and whose
 *   current intake waits for review (`readPendingIntake`, the rule of the
 *   pending review list). It is separate from the plan counts below.
 * - `plans_awaiting_review`: of those, clients who share nutrition records and
 *   whose latest plan (`latestOnboardingPlan`, the Clients list's rule) is
 *   `submitted`. Draft, returned, approved, published and locked plans, and
 *   clients who do not share nutrition records, are not counted.
 * - `plans_to_prepare` (Your tasks, D2b): of those sharing clients, the ones
 *   whose latest plan is missing or `draft` and who are ready for a plan by
 *   the publishing gate (verified package, complete intake and a completed
 *   consultation: `readOnboardingRecords(...).publicationAfter`).
 * - `plans_returned`: of those sharing clients, the ones whose latest plan is
 *   `returned` (staff asked for changes). There is no time-based rule.
 *
 * A client adds to at most one of the three plan counts (submitted, to
 * prepare, returned); approved, published and locked plans add to none.
 *
 * Only counts leave this function: no client IDs, names or plan details. It
 * reads status fields only (plan status; intake status, version and dates; for
 * the readiness check, package status and completed-consultation times), never
 * intake answers or other health content, so it writes no per-client
 * `health.read` events; one aggregate `dashboard.summary_viewed` event is
 * recorded per request instead.
 *
 * Reads (one read-only transaction, no locks): 1 per assignment returned by
 * the query, then for each assignment about 3 (assignment, client account,
 * dietitian account), plus 2 for sharing, 1 for the intake and 1 per plan
 * (at least 1) for clients who are currently assigned. Roughly 8–9 reads per client, plus
 * about 4–6 (intake, package, consultations) for clients with no plan or a
 * draft.
 */
export async function dietitianDashboardSummary(
  db: Firestore, actor: AuthenticatedUser, correlationId: string,
  audit: Pick<AuditWriter, "append"> = new FirestoreAuditWriter(db),
): Promise<DietitianDashboardSummary> {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const summary = await db.runTransaction(async transaction => {
    const actorSnapshot = await transaction.get(db.collection("users").doc(actor.uid));
    if (!accountMatchesActor(accountFrom(actor.uid, actorSnapshot.data()), actor)) {
      throw new PermissionDeniedError();
    }
    // Document names only; each assignment is re-read and checked below.
    const assignments = await transaction.get(
      db.collection("client_assignments").where("dietitian_id", "==", actor.uid).select(),
    );
    const check = async (clientId: string): Promise<{ assigned: boolean; intake: boolean; task: PlanTask }> => {
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid) return { assigned: false, intake: false, task: null };
      if (!await onboardingSharingEnabled(db, clientId, transaction)) return { assigned: true, intake: false, task: null };
      const intake = await readPendingIntake(db, clientId, transaction) !== null;
      const latest = latestOnboardingPlan(await readOnboardingPlans(db, clientId, transaction));
      const status = latest === undefined ? "no_plan" : latestPlanStatus(latest.doc.data());
      if (status === "submitted") return { assigned: true, intake, task: "awaiting_review" };
      if (status === "returned") return { assigned: true, intake, task: "returned" };
      if (status !== "no_plan" && status !== "draft") return { assigned: true, intake, task: null };
      // Status fields only; the intake draft document is not read.
      const records = await readOnboardingRecords(db, clientId, transaction, true, false);
      return { assigned: true, intake, task: records.publicationAfter === null ? null : "to_prepare" };
    };
    const summary: DietitianDashboardSummary = {
      assigned_clients: 0, intakes_to_review: 0, plans_awaiting_review: 0, plans_to_prepare: 0, plans_returned: 0,
    };
    const ids = assignments.docs.map(doc => doc.id);
    for (let start = 0; start < ids.length; start += concurrency) {
      for (const { assigned, intake, task } of await Promise.all(ids.slice(start, start + concurrency).map(check))) {
        if (assigned) summary.assigned_clients++;
        if (intake) summary.intakes_to_review++;
        if (task === "awaiting_review") summary.plans_awaiting_review++;
        if (task === "to_prepare") summary.plans_to_prepare++;
        if (task === "returned") summary.plans_returned++;
      }
    }
    return summary;
  }, { readOnly: true });
  await audit.append({
    actor, action: "dashboard.summary_viewed", targetType: "dietitian_dashboard", targetId: actor.uid,
    dietitianId: actor.uid, outcome: "succeeded", correlationId,
  });
  return summary;
}
