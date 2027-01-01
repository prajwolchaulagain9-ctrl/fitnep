import { DocumentData, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import {
  accountFrom, AccountInputError, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment,
} from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { onboardingSharingEnabled } from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";
import { nepalCalendarDate } from "./nepal_time";
import { WaterIntakeError } from "./water_intake_error";

/** Shown, clearly labelled, until the assigned dietitian sets a target. Never earns a badge. */
export const defaultDailyTargetMl = 2000;
export const waterTargetLimits = { minMl: 500, maxMl: 6000 } as const;

const dayMillis = 86_400_000;

export type WaterTarget = { target_ml: number; source: "dietitian" | "default" };
type StoredTarget = { target_ml: number; effective_from: string; set_by: string; set_at: Timestamp };

/** What the assigned dietitian sees. It never includes the client's water intake. */
export type WaterTargetSettings = {
  today: string;
  revision: number;
  current: { target_ml: number; source: "dietitian" | "default"; effective_from: string | null };
  next: { target_ml: number; effective_from: string } | null;
};

const headRef = (db: Firestore, clientId: string) => db.doc(`client_water_targets/${clientId}`);

function storedTargets(data: DocumentData | undefined): StoredTarget[] {
  const targets: unknown = data?.targets;
  if (!Array.isArray(targets)) return [];
  return targets.filter((target): target is StoredTarget =>
    Number.isSafeInteger(target?.target_ml) && target.target_ml > 0 &&
    typeof target.effective_from === "string" && typeof target.set_by === "string")
    .sort((left, right) => left.effective_from.localeCompare(right.effective_from));
}

const targetOn = (targets: readonly StoredTarget[], date: string) =>
  targets.filter(target => target.effective_from <= date).at(-1);

/** The target in force on a Nepal date, and the one that starts later, if any. */
export async function readWaterTarget(db: Firestore, transaction: Transaction, clientId: string, date: string):
Promise<WaterTarget & { next: { target_ml: number; effective_from: string } | null }> {
  const settings = waterTargetSettings((await transaction.get(headRef(db, clientId))).data(), date);
  return { target_ml: settings.current.target_ml, source: settings.current.source, next: settings.next };
}

export async function readHistoricalWaterTarget(db: Firestore, transaction: Transaction, clientId: string,
  date: string): Promise<WaterTarget> {
  const current = await readWaterTarget(db, transaction, clientId, date);
  if (current.source === "dietitian") return current;
  const history = await transaction.get(headRef(db, clientId).collection("history")
    .where("effective_from", "<=", date).select("revision", "target_ml"));
  const latest = history.docs.reduce<(typeof history.docs)[number] | undefined>((previous, change) =>
    !previous || change.get("revision") > previous.get("revision") ? change : previous, undefined);
  return latest ? { target_ml: latest.get("target_ml") as number, source: "dietitian" } : current;
}

export function waterTargetSettings(data: DocumentData | undefined, today: string): WaterTargetSettings {
  const targets = storedTargets(data);
  const current = targetOn(targets, today);
  const next = targets.find(target => target.effective_from > today);
  return {
    today,
    revision: Number.isSafeInteger(data?.revision) ? data!.revision as number : 0,
    current: current
      ? { target_ml: current.target_ml, source: "dietitian", effective_from: current.effective_from }
      : { target_ml: defaultDailyTargetMl, source: "default", effective_from: null },
    next: next ? { target_ml: next.target_ml, effective_from: next.effective_from } : null,
  };
}

export async function readWaterTargetSettings(db: Firestore, transaction: Transaction, clientId: string,
  now = Date.now()): Promise<WaterTargetSettings> {
  return waterTargetSettings((await transaction.get(headRef(db, clientId))).data(), nepalCalendarDate(now));
}

export function parseWaterTargetInput(input: Record<string, unknown>): { target_ml: number; revision: number } {
  if (Object.keys(input).some(key => !["target_ml", "revision"].includes(key))) {
    throw new AccountInputError("Only target_ml and revision may be supplied.");
  }
  const { target_ml, revision } = input;
  if (typeof target_ml !== "number" || !Number.isSafeInteger(target_ml) ||
      target_ml < waterTargetLimits.minMl || target_ml > waterTargetLimits.maxMl) {
    throw new AccountInputError("Enter a daily water target between 500 and 6,000 ml.");
  }
  if (typeof revision !== "number" || !Number.isSafeInteger(revision) || revision < 0) {
    throw new AccountInputError("Reload the water target before changing it.");
  }
  return { target_ml, revision };
}

/**
 * Sets the client's target from the next Nepal day, so a day never changes its
 * goal once it has started. Needs the same assignment, privacy acceptance and
 * nutrition sharing as writing a diet plan. Every change is kept in `history`.
 */
export async function setWaterTarget(db: Firestore, actor: AuthenticatedUser, clientId: string,
  input: Record<string, unknown>, correlationId: string): Promise<WaterTargetSettings> {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const { target_ml, revision } = parseWaterTargetInput(input);
  return db.runTransaction(async transaction => {
    const now = Date.now();
    const today = nepalCalendarDate(now);
    const [actorDoc, clientDoc, assignment, shared, head] = await Promise.all([
      transaction.get(db.doc(`users/${actor.uid}`)),
      transaction.get(db.doc(`users/${clientId}`)),
      getCurrentAssignment(db, clientId, transaction),
      onboardingSharingEnabled(db, clientId, transaction),
      transaction.get(headRef(db, clientId)),
    ]);
    if (!accountMatchesActor(accountFrom(actor.uid, actorDoc.data()), actor) || !assignment ||
        !assignmentIncludesActor(actor, assignment) || !shared) {
      throw new PermissionDeniedError();
    }
    const client = accountFrom(clientId, clientDoc.data());
    if (client.role !== "client" || client.account_status !== "active") throw new PermissionDeniedError();
    const settings = waterTargetSettings(head.data(), today);
    if (settings.revision !== revision) {
      throw new WaterIntakeError(409, "target-changed", "This water target changed. Reload it before continuing.");
    }
    // Nothing changes: the wanted target already applies or is already coming.
    const planned = settings.next?.target_ml ??
      (settings.current.source === "dietitian" ? settings.current.target_ml : null);
    if (planned === target_ml) return settings;

    const effective_from = new Date(Date.parse(today) + dayMillis).toISOString().slice(0, 10);
    const active = targetOn(storedTargets(head.data()), today);
    const added: StoredTarget = { target_ml, effective_from, set_by: actor.uid, set_at: Timestamp.fromMillis(now) };
    const saved = { client_id: clientId, revision: revision + 1, targets: [...(active ? [active] : []), added],
      updated_at: added.set_at };
    transaction.set(head.ref, saved);
    transaction.create(head.ref.collection("history").doc(String(saved.revision)),
      { client_id: clientId, revision: saved.revision, ...added });
    new FirestoreAuditWriter(db).appendInTransaction(transaction, {
      actor, action: "water_target.updated", outcome: "succeeded", correlationId,
      targetType: "health_record", targetId: `${clientId}/water-target`, clientId,
      dietitianId: actor.uid, revision: saved.revision,
    });
    return waterTargetSettings(saved, today);
  });
}
