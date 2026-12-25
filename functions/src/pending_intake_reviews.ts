import { Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { healthAuditTarget } from "./audited_health_reads";
import { PermissionDeniedError } from "./authorization_policy";
import { recordedIntakeStatus } from "./client_intake_service";
import { onboardingSharingEnabled } from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";
import { storedTimeMillis } from "./nepal_time";

/** An intake waiting for the dietitian's review. Never intake answers or health details. */
export interface PendingIntakeReview {
  client_id: string;
  client_name: string;
  submitted_at: string;
  /** 1 for the first submission; higher when the client sent changes. */
  version: number;
}

const pageSize = 25;
/** Clients checked at the same time, so a large caseload does not open hundreds of reads at once. */
const concurrency = 20;

/**
 * The client's current intake if it waits for review: submitted, and not yet
 * reviewed or sent back for information. A client's changes put it back here.
 * Call only for a currently assigned client who shares nutrition records.
 */
export async function readPendingIntake(
  db: Firestore, clientId: string, transaction: Transaction,
): Promise<{ submittedAt: number; version: number } | null> {
  const [intake] = await transaction.getAll(db.collection("client_intakes").doc(clientId), {
    fieldMask: ["client_id", "status", "version", "submitted_at", "review_action"],
  });
  if (recordedIntakeStatus(clientId, intake?.data()) !== "submitted") return null;
  return { submittedAt: storedTimeMillis(intake!.get("submitted_at")), version: intake!.get("version") ?? 1 };
}

type Position = { submittedAt: number; clientId: string };

function comparePositions(left: Position, right: Position): number {
  return left.submittedAt - right.submittedAt ||
    (left.clientId === right.clientId ? 0 : left.clientId < right.clientId ? -1 : 1);
}

function parseCursor(query: Record<string, unknown>): Position | undefined {
  const { after, ...extra } = query;
  if (Object.keys(extra).length > 0) throw new AccountInputError("Unsupported pending review filter.");
  if (after === undefined) return undefined;
  try {
    if (typeof after !== "string" || !/^[A-Za-z0-9_-]{1,440}$/.test(after)) throw new Error();
    const value: unknown = JSON.parse(Buffer.from(after, "base64url").toString());
    if (!Array.isArray(value) || value.length !== 2 || !Number.isSafeInteger(value[0]) ||
        typeof value[1] !== "string") throw new Error();
    return { submittedAt: value[0], clientId: value[1] };
  } catch {
    throw new AccountInputError("Invalid pending review cursor.");
  }
}

/**
 * The dietitian's assigned clients whose intake waits for review, longest
 * waiting first. Assignment, both accounts, privacy acceptance and nutrition
 * sharing are checked for every client on every request, by the rules the Home
 * count uses. Each client on the page gets one `health.read` event, saved in
 * the same transaction.
 */
export async function listPendingIntakeReviews(
  db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>, correlationId: string,
  audit: Pick<AuditWriter, "appendInTransaction"> = new FirestoreAuditWriter(db),
): Promise<{ reviews: PendingIntakeReview[]; next_cursor: string | null }> {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const after = parseCursor(query);
  return db.runTransaction(async transaction => {
    const account = await transaction.get(db.collection("users").doc(actor.uid));
    if (!accountMatchesActor(accountFrom(actor.uid, account.data()), actor)) throw new PermissionDeniedError();
    const assignments = await transaction.get(
      db.collection("client_assignments").where("dietitian_id", "==", actor.uid).select(),
    );
    const load = async (clientId: string) => {
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid ||
          !await onboardingSharingEnabled(db, clientId, transaction)) return [];
      const intake = await readPendingIntake(db, clientId, transaction);
      return intake ? [{ ...intake, clientId, name: assignment.client.full_name.trim() || "Client" }] : [];
    };
    const ids = assignments.docs.map(doc => doc.id);
    const pending: Awaited<ReturnType<typeof load>> = [];
    for (let start = 0; start < ids.length; start += concurrency) {
      pending.push(...(await Promise.all(ids.slice(start, start + concurrency).map(load))).flat());
    }
    const waiting = pending.filter(row => !after || comparePositions(row, after) > 0).sort(comparePositions);
    const page = waiting.slice(0, pageSize);
    for (const { clientId, version } of page) {
      audit.appendInTransaction(transaction, {
        actor, action: "health.read", outcome: "succeeded", correlationId, dietitianId: actor.uid,
        ...healthAuditTarget({ clientId, category: "intakes", recordId: clientId, version }),
      });
    }
    const last = page.at(-1);
    return {
      reviews: page.map(({ clientId, name, submittedAt, version }) => ({
        client_id: clientId, client_name: name, submitted_at: new Date(submittedAt).toISOString(), version,
      })),
      next_cursor: last && waiting.length > pageSize
        ? Buffer.from(JSON.stringify([last.submittedAt, last.clientId])).toString("base64url") : null,
    };
  });
}
