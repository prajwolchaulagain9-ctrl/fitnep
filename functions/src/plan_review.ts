import { Firestore, Transaction } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { hasPermission, PermissionDeniedError } from "./authorization_policy";
import { planSubmissionTime } from "./diet_plan_workflow";
import { AuthenticatedUser } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

export interface PlanReviewSummary {
  plan_id: string;
  title: string;
  client_id: string;
  client_name: string;
  dietitian_name: string;
  submitted_at: string | null;
  waiting_seconds: number;
  version: number;
}

export async function listPlanReviews(db: Firestore, actor: AuthenticatedUser,
  now = Date.now()): Promise<{ reviews: PlanReviewSummary[] }> {
  return db.runTransaction(async transaction => {
    await assertCurrentReviewer(db, transaction, actor);
    const team = db.collection("client_assignments");
    const memberships = await Promise.all(["team_member_ids", "staff_ids"].map(field =>
      transaction.get(team.where(field, "array-contains", actor.uid).select())));
    const clientIds = [...new Set(memberships.flatMap(rows => rows.docs.map(doc => doc.id)))];
    const assignmentResults = await Promise.all(clientIds.map(async clientId => {
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      return assignment && assignmentIncludesActor(actor, assignment) &&
        await sharesDietPlans(db, clientId, transaction) ? assignment : null;
    }));
    const assignments = new Map(assignmentResults.flatMap(assignment =>
      assignment ? [[assignment.client.id, assignment] as const] : []));
    const plans = db.collection("diet_plans").where("status", "==", "submitted");
    const assignedIds = [...assignments.keys()];
    const reviews: PlanReviewSummary[] = [];
    for (let offset = 0; offset < assignedIds.length; offset += 30) {
      const rows = await transaction.get(plans.where("client_id", "in", assignedIds.slice(offset, offset + 30))
        .select("title", "client_id", "dietitian_name", "status", "submitted_at", "updated_at", "created_at", "version"));
      for (const doc of rows.docs) {
        const data = doc.data();
        const assignment = assignments.get(data.client_id)!;
        const submittedAt = planSubmissionTime(data);
        reviews.push({
          plan_id: doc.id,
          title: typeof data.title === "string" ? data.title : "Diet plan",
          client_id: assignment.client.id,
          client_name: assignment.client.full_name || assignment.client.email || "Client",
          dietitian_name: typeof data.dietitian_name === "string" && data.dietitian_name.trim()
            ? data.dietitian_name : assignment.dietitian.full_name || assignment.dietitian.email || "Dietitian",
          submitted_at: submittedAt?.toDate().toISOString() ?? null,
          waiting_seconds: submittedAt ? Math.max(0, Math.floor((now - submittedAt.toMillis()) / 1000)) : 0,
          version: Number.isSafeInteger(data.version) ? data.version as number : 1,
        });
      }
    }
    // Undated legacy submissions follow dated ones. IDs break ties consistently.
    reviews.sort((first, second) =>
      Number(first.submitted_at === null) - Number(second.submitted_at === null) ||
      (first.submitted_at ?? "").localeCompare(second.submitted_at ?? "") ||
      first.plan_id.localeCompare(second.plan_id));
    return { reviews };
  }, { readOnly: true });
}

export async function assertCurrentReviewer(db: Firestore, transaction: Transaction, actor: AuthenticatedUser) {
  const account = accountFrom(actor.uid, (await transaction.get(db.doc(`users/${actor.uid}`))).data());
  if (!accountMatchesActor(account, actor) || !hasPermission(account.role, "review_plans", false, false,
    account.plans_review)) {
    throw new PermissionDeniedError();
  }
}

export async function sharesDietPlans(db: Firestore, clientId: string, transaction: Transaction) {
  const [accepted, sharing] = await Promise.all([
    new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
    new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, transaction),
  ]);
  return accepted && sharing.shareNutritionRecords;
}
