import { Firestore } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { latestOnboardingPlan } from "./assigned_clients";
import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { latestPlanStatus, onboardingSharingEnabled, readOnboardingPlans } from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";

/** The only fields the dietitian Home summary ever returns: two counts. */
export interface DietitianDashboardSummary {
  assigned_clients: number;
  plans_awaiting_review: number;
}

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
 *
 * Only counts leave this function: no client IDs, names or plan details. It
 * reads no intake or other health records beyond plan status fields, so it
 * writes no per-client `health.read` events; one aggregate
 * `dashboard.summary_viewed` event is recorded per request instead.
 *
 * Reads (one read-only transaction, no locks): 1 per assignment returned by
 * the query, then for each assignment about 3 (assignment, client account,
 * dietitian account), plus 2 for sharing and 1 per plan (at least 1) for
 * clients who are currently assigned. Roughly 7–8 reads per client.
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
    const check = async (clientId: string) => {
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid) return { assigned: false, submitted: false };
      if (!await onboardingSharingEnabled(db, clientId, transaction)) return { assigned: true, submitted: false };
      const latest = latestOnboardingPlan(await readOnboardingPlans(db, clientId, transaction));
      return { assigned: true, submitted: latest !== undefined && latestPlanStatus(latest.doc.data()) === "submitted" };
    };
    let assignedClients = 0;
    let plansAwaitingReview = 0;
    const ids = assignments.docs.map(doc => doc.id);
    for (let start = 0; start < ids.length; start += concurrency) {
      for (const result of await Promise.all(ids.slice(start, start + concurrency).map(check))) {
        if (result.assigned) assignedClients++;
        if (result.submitted) plansAwaitingReview++;
      }
    }
    return { assigned_clients: assignedClients, plans_awaiting_review: plansAwaitingReview };
  }, { readOnly: true });
  await audit.append({
    actor, action: "dashboard.summary_viewed", targetType: "dietitian_dashboard", targetId: actor.uid,
    dietitianId: actor.uid, outcome: "succeeded", correlationId,
  });
  return summary;
}
