import { Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, assignmentIncludesActor, getCurrentAssignment, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { planReviewDecisionRef } from "./diet_plan_workflow";
import { NewNotification, NotificationRecord } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { sharesDietPlans } from "./plan_review";

const eventKeyPrefix = "plan-review:";
const returnEventKeyPrefix = "plan-return:";
type Assignment = NonNullable<Awaited<ReturnType<typeof getCurrentAssignment>>>;

export async function buildPlanReviewNotifications(db: Firestore, tx: Transaction, event: {
  id: string; planId: string; clientId: string; version: number; dietitianName: string; createdAt: string;
}): Promise<NewNotification[]> {
  const assignment = await reviewAssignment(db, tx, event.planId, event.version);
  if (!assignment || assignment.client.id !== event.clientId) return [];
  const team = assignment.team.teamMemberIds;
  const eligible = await Promise.all(team.map(uid => canReview(db, tx, assignment, uid)));
  const clientName = assignment.client.full_name || `Client ${event.clientId}`;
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

export function isPlanReviewNotification(notification: NotificationRecord): boolean {
  return notification.type === "diet_plan" &&
    (notification.eventKey.startsWith(eventKeyPrefix) || notification.eventKey.startsWith(returnEventKeyPrefix));
}

export async function canReadPlanReviewNotification(db: Firestore, tx: Transaction, notification: NotificationRecord) {
  const version = Number(notification.eventKey.split(":")[1]);
  if (notification.eventKey.startsWith(returnEventKeyPrefix)) {
    const returned = await readReturnedPlan(db, tx, notification.referenceId, version);
    return returned?.assignment.team.dietitianId === notification.recipientId;
  }
  const assignment = await reviewAssignment(db, tx, notification.referenceId, version);
  return assignment !== null && await canReview(db, tx, assignment, notification.recipientId);
}

export async function buildPlanReturnNotification(db: Firestore, tx: Transaction, event: {
  id: string; planId: string; clientId: string; dietitianId: string; version: number; createdAt: string;
}): Promise<NewNotification | null> {
  const returned = await readReturnedPlan(db, tx, event.planId, event.version);
  if (!returned || returned.assignment.client.id !== event.clientId ||
      returned.assignment.team.dietitianId !== event.dietitianId) return null;
  return {
    id: event.id,
    recipientId: event.dietitianId,
    type: "diet_plan",
    referenceId: event.planId,
    eventKey: `${returnEventKeyPrefix}${event.version}:${event.planId}:${event.dietitianId}`,
    title: "Diet plan returned",
    message: `Changes requested: ${returned.reason}`,
    createdAt: event.createdAt,
  };
}

async function readReturnedPlan(db: Firestore, tx: Transaction, planId: string, version: number) {
  if (!Number.isSafeInteger(version) || version < 1) return null;
  const plan = db.collection("diet_plans").doc(identifier(planId));
  const [current, snapshot] = await Promise.all([tx.get(plan), tx.get(planReviewDecisionRef(plan, version))]);
  const clientId = current.get("client_id");
  const reason = snapshot.get("return_reason");
  if (typeof clientId !== "string" || snapshot.get("client_id") !== clientId || snapshot.get("status") !== "returned" ||
      snapshot.get("plan_id") !== planId || typeof reason !== "string" || !reason.trim()) return null;
  const assignment = await getCurrentAssignment(db, clientId, tx);
  return assignment && await sharesDietPlans(db, clientId, tx) ? { assignment, reason } : null;
}

async function reviewAssignment(db: Firestore, tx: Transaction, planId: string, version: number) {
  if (!Number.isSafeInteger(version) || version < 1) return null;
  const plan = await tx.get(db.collection("diet_plans").doc(identifier(planId)));
  const clientId = plan.get("client_id");
  if (plan.get("status") !== "submitted" || plan.get("version") !== version || typeof clientId !== "string") return null;
  const assignment = await getCurrentAssignment(db, clientId, tx);
  if (!assignment) return null;
  const [accepted, sharing] = await Promise.all([
    new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, tx),
    new FirestorePrivacyPreferencesRepository(db).getForClient(clientId, tx),
  ]);
  return accepted && sharing.shareNutritionRecords ? assignment : null;
}

async function canReview(db: Firestore, tx: Transaction, assignment: Assignment, uid: string) {
  if (!assignment.team.teamMemberIds.includes(uid)) return false;
  try {
    const account = accountFrom(uid, (await tx.get(db.collection("users").doc(identifier(uid)))).data());
    return account.account_status === "active" && (account.role === "staff" || account.role === "admin") &&
      assignmentIncludesActor({ uid, role: account.role, roleRevision: account.role_revision }, assignment);
  } catch (error) {
    if (error instanceof AccountInputError || error instanceof PermissionDeniedError) return false;
    throw error;
  }
}
