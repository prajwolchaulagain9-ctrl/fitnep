import { DocumentData, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { accountFrom, AccountInputError, accountMatchesActor } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";

/**
 * The daily step goal a client sets for themselves.
 *
 * `client_step_goals/{clientId}` holds the current goal and
 * `history/{date}` the last goal set on each Nepal day it changed. The goal of
 * any day is the newest history entry whose `effective_from` is on or before
 * it, so changing the goal never rewrites an earlier day.
 */
export const stepGoalLimits = { min: 500, max: 50_000 } as const;

/** `goal_steps` is null until the client sets one: there is no default goal. */
export type StepGoal = {
  today: string;
  goal_steps: number | null;
  effective_from: string | null;
  revision: number;
};

export class StepGoalConflictError extends Error {
  readonly code = "goal-changed";
  constructor() {
    super("Your step goal was changed on another device. Reload it before continuing.");
    this.name = "StepGoalConflictError";
  }
}

const goalRef = (db: Firestore, clientId: string) => db.doc(`client_step_goals/${clientId}`);

const validGoal = (value: unknown): value is number => typeof value === "number" &&
  Number.isSafeInteger(value) && value >= stepGoalLimits.min && value <= stepGoalLimits.max;

export function stepGoalView(data: DocumentData | undefined, today: string): StepGoal {
  const revision = Number.isSafeInteger(data?.revision) ? data!.revision as number : 0;
  if (!validGoal(data?.goal_steps) || typeof data.effective_from !== "string") {
    return { today, goal_steps: null, effective_from: null, revision };
  }
  return { today, goal_steps: data.goal_steps, effective_from: data.effective_from, revision };
}

export function parseStepGoalInput(input: Record<string, unknown>): { goal_steps: number; revision: number } {
  if (Object.keys(input).some(key => !["goal_steps", "revision"].includes(key))) {
    throw new AccountInputError("Only goal_steps and revision may be supplied.");
  }
  const { goal_steps, revision } = input;
  if (!validGoal(goal_steps)) {
    throw new AccountInputError("Enter a daily goal between 500 and 50,000 steps.");
  }
  if (typeof revision !== "number" || !Number.isSafeInteger(revision) || revision < 0) {
    throw new AccountInputError("Reload your step goal before changing it.");
  }
  return { goal_steps, revision };
}

/** Read only through an owner-only health read, which checks the account and writes the audit entry. */
export async function readStepGoal(db: Firestore, transaction: Transaction, clientId: string,
  now = Date.now()): Promise<StepGoal> {
  return stepGoalView((await transaction.get(goalRef(db, clientId))).data(), nepalCalendarDate(now));
}

/**
 * Sets the signed-in client's own goal from today, by the server's Nepal date.
 * It needs an active account and the current privacy acceptance, but no
 * sharing choice: the goal is private to the client.
 */
export async function setStepGoal(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string): Promise<StepGoal> {
  if (actor.role !== "client" || actor.uid !== clientId) throw new PermissionDeniedError();
  const { goal_steps, revision } = parseStepGoalInput(input);
  return db.runTransaction(async transaction => {
    const [account, accepted, saved] = await Promise.all([
      transaction.get(db.doc(`users/${clientId}`)),
      new FirestorePrivacyAcceptanceStore(db).hasCurrentAcceptance(clientId, transaction),
      transaction.get(goalRef(db, clientId)),
    ]);
    if (!accountMatchesActor(accountFrom(clientId, account.data()), actor) || !accepted) {
      throw new PermissionDeniedError();
    }
    const now = Date.now();
    const today = nepalCalendarDate(now);
    const current = stepGoalView(saved.data(), today);
    // Already the goal, for example when a save is sent again after a lost answer.
    if (current.goal_steps === goal_steps) return current;
    if (current.revision !== revision) throw new StepGoalConflictError();

    const goal = { client_id: clientId, goal_steps, effective_from: today, revision: revision + 1,
      updated_at: Timestamp.fromMillis(now) };
    transaction.set(saved.ref, goal);
    // A second change on the same day replaces that day's entry; earlier days stay as they were.
    transaction.set(saved.ref.collection("history").doc(today), goal);
    new FirestoreAuditWriter(db).appendInTransaction(transaction, {
      actor, action: "step_goal.updated", outcome: "succeeded", correlationId,
      targetType: "health_record", targetId: `${clientId}/step-goal`, clientId, revision: goal.revision,
    });
    return stepGoalView(goal, today);
  });
}
