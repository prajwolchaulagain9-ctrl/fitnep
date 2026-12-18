import { Firestore } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { latestOnboardingPlan } from "./assigned_clients";
import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import {
  latestPlanStatus, onboardingSharingEnabled, readOnboardingPlans, readOnboardingRecords,
} from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";

/** The only fields the dietitian Home summary ever returns: four counts. */
export interface DietitianDashboardSummary {
  assigned_clients: number;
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
 * A client adds to at most one of the last three counts (submitted, to
 * prepare, returned); approved, published and locked plans add to none.
 *
 * Only counts leave this function: no client IDs, names or plan details. It
 * reads status fields only (plan status; for the readiness check, the intake
 * status and dates, package status and completed-consultation times), never
 * intake answers or other health content, so it writes no per-client
 * `health.read` events; one aggregate `dashboard.summary_viewed` event is
 * recorded per request instead.
 *
 * Reads (one read-only transaction, no locks): 1 per assignment returned by
 * the query, then for each assignment about 3 (assignment, client account,
 * dietitian account), plus 2 for sharing and 1 per plan (at least 1) for
 * clients who are currently assigned. Roughly 7–8 reads per client, plus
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
    const check = async (clientId: string): Promise<{ assigned: boolean; task: PlanTask }> => {
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid) return { assigned: false, task: null };
      if (!await onboardingSharingEnabled(db, clientId, transaction)) return { assigned: true, task: null };
      const latest = latestOnboardingPlan(await readOnboardingPlans(db, clientId, transaction));
      const status = latest === undefined ? "no_plan" : latestPlanStatus(latest.doc.data());
      if (status === "submitted") return { assigned: true, task: "awaiting_review" };
      if (status === "returned") return { assigned: true, task: "returned" };
      if (status !== "no_plan" && status !== "draft") return { assigned: true, task: null };
      // Status fields only; the intake draft document is not read.
      const records = await readOnboardingRecords(db, clientId, transaction, true, false);
      return { assigned: true, task: records.publicationAfter === null ? null : "to_prepare" };
    };
    const summary: DietitianDashboardSummary = {
      assigned_clients: 0, plans_awaiting_review: 0, plans_to_prepare: 0, plans_returned: 0,
    };
    const ids = assignments.docs.map(doc => doc.id);
    for (let start = 0; start < ids.length; start += concurrency) {
      for (const { assigned, task } of await Promise.all(ids.slice(start, start + concurrency).map(check))) {
        if (assigned) summary.assigned_clients++;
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
