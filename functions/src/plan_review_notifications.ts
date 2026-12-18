import { Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, assignmentIncludesActor, getCurrentAssignment, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { NewNotification, NotificationRecord } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

const eventKeyPrefix = "plan-review:";
const returnedEventKey = /^(?:plan-return:|plan:[^:]+:returned:v)(\d+):/;
const approvedEventKey = /^plan:[^:]+:approved:v(\d+):/;
type Assignment = NonNullable<Awaited<ReturnType<typeof getCurrentAssignment>>>;

export async function buildPlanReviewNotifications(db: Firestore, tx: Transaction, event: {
  id: string; planId: string; clientId: string; version: number; dietitianName: string; createdAt: string;
}): Promise<NewNotification[]> {
  const context = await planAssignment(db, tx, event.planId, event.version, "submitted");
  if (!context || context.assignment.client.id !== event.clientId) return [];
  const { assignment, clientName } = context;
  const team = assignment.team.teamMemberIds;
  const eligible = await Promise.all(team.map(uid => canReview(db, tx, assignment, uid)));
  return team.filter((_, index) => eligible[index]).map(recipientId => ({
    id: event.id,
    recipientId,
    type: "diet_plan",
    referenceId: event.planId,
    eventKey: `${eventKeyPrefix}${event.version}:${event.planId}:${recipientId}`,
    title: "New Diet Plan Submitted",
    message: `Client: ${clientName}\nDietitian: ${event.dietitianName}\nPlan ID: ${event.planId}`,
    createdAt: event.createdAt,
  }));
}

/** Tells the assigned dietitian when a plan is returned, including the reviewer's comments. */
export async function buildPlanReturnedNotification(db: Firestore, tx: Transaction, event: {
  id: string; planId: string; clientId: string; version: number; dietitianId: string; createdAt: string;
}): Promise<NewNotification[]> {
  const context = await planAssignment(db, tx, event.planId, event.version, "returned");
  // A former dietitian is never notified, even when delivery is delayed.
  if (!context || context.assignment.client.id !== event.clientId ||
      context.assignment.team.dietitianId !== event.dietitianId) return [];
  const rawComment = context.plan.get("return_reason");
  const comment = typeof rawComment === "string" ? rawComment.trim() : "";
  return [{
    id: event.id,
    recipientId: event.dietitianId,
    type: "diet_plan",
    referenceId: event.planId,
    eventKey: `plan:${event.planId}:returned:v${event.version}:${event.dietitianId}`,
    title: "Diet plan returned for changes",
    message: [
      `Client: ${context.clientName}`,
      `Plan version: ${event.version}`,
      "Review status: Returned",
      ...(comment ? [`Reviewer comments: ${comment}`] : []),
    ].join("\n"),
    createdAt: event.createdAt,
  }];
}

/** Confirms a revised plan was approved and published to its responsible dietitian. */
export async function buildPlanApprovedNotification(db: Firestore, tx: Transaction, event: {
  id: string; planId: string; clientId: string; version: number; dietitianId: string; createdAt: string;
}): Promise<NewNotification[]> {
  const context = await planAssignment(db, tx, event.planId, event.version, "published");
  if (!context || context.assignment.client.id !== event.clientId ||
      context.assignment.team.dietitianId !== event.dietitianId) return [];
  return [{
    id: event.id,
    recipientId: event.dietitianId,
    type: "diet_plan",
    referenceId: event.planId,
    eventKey: `plan:${event.planId}:approved:v${event.version}:${event.dietitianId}`,
    title: "Diet plan approved and published",
    message: `Client: ${context.clientName}\nPlan version: ${event.version}\nReview status: Approved and published`,
    createdAt: event.createdAt,
  }];
}

export function isPlanReviewNotification(notification: NotificationRecord): boolean {
  return notification.type === "diet_plan" &&
    (notification.eventKey.startsWith(eventKeyPrefix) || returnedEventKey.test(notification.eventKey) ||
      approvedEventKey.test(notification.eventKey));
}

export async function canReadPlanReviewNotification(db: Firestore, tx: Transaction, notification: NotificationRecord) {
  const returned = returnedEventKey.exec(notification.eventKey);
  if (returned) {
    const context = await planAssignment(db, tx, notification.referenceId, Number(returned[1]), "returned");
    return context?.assignment.team.dietitianId === notification.recipientId;
  }
  const approved = approvedEventKey.exec(notification.eventKey);
  if (approved) {
    const context = await planAssignment(db, tx, notification.referenceId, Number(approved[1]), "published");
    return context?.assignment.team.dietitianId === notification.recipientId;
  }
  const version = Number(notification.eventKey.split(":")[1]);
  const context = await planAssignment(db, tx, notification.referenceId, version, "submitted");
  return context !== null && await canReview(db, tx, context.assignment, notification.recipientId);
}

async function planAssignment(
  db: Firestore, tx: Transaction, planId: string, version: number,
  status: "submitted" | "returned" | "published",
) {
  if (!Number.isSafeInteger(version) || version < 1) return null;
  const plan = await tx.get(db.collection("diet_plans").doc(identifier(planId)));
  const clientId = plan.get("client_id");
  if (plan.get("status") !== status || plan.get("version") !== version || typeof clientId !== "string") return null;
  const assignment = await getCurrentAssignment(db, clientId, tx);
  if (!assignment) return null;
  const [accepted, sharing] = await Promise.all([
    new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, tx),
    new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, tx),
  ]);
  return accepted && sharing.shareNutritionRecords
    ? { assignment, plan, clientName: assignment.client.full_name || `Client ${clientId}` }
    : null;
}

export async function hasStaffReviewer(db: Firestore, tx: Transaction, assignment: Assignment) {
  const eligible = await Promise.all(assignment.team.teamMemberIds.map(uid => canReview(db, tx, assignment, uid)));
  return eligible.includes(true);
}

/** Only staff on the current care team can decide on a submitted plan. */
async function canReview(db: Firestore, tx: Transaction, assignment: Assignment, uid: string) {
  if (!assignment.team.teamMemberIds.includes(uid)) return false;
  try {
    const account = accountFrom(uid, (await tx.get(db.collection("users").doc(identifier(uid)))).data());
    return account.account_status === "active" && account.role === "staff" &&
      assignmentIncludesActor({ uid, role: account.role, roleRevision: account.role_revision }, assignment);
  } catch (error) {
    if (error instanceof AccountInputError || error instanceof PermissionDeniedError) return false;
    throw error;
  }
}
