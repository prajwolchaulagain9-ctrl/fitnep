import { createHash } from "node:crypto";
import { Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor } from "./account_service";
import { PermissionDeniedError, requirePermission } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { containsContactDetails } from "./meal_library";
import { codePointLength, parseMessageRequestId, parseMessageText } from "./support_chat_messages";

const maxTitleLength = 80;
const maxReplies = 100;
const replies = (db: Firestore, uid: string) => db.collection(`users/${uid}/support_chat_quick_replies`);
const activeReplies = (library: FirebaseFirestore.CollectionReference) => library.where("deleted", "==", false);

export class QuickReplyError extends Error {
  constructor(readonly statusCode: 404 | 409, readonly code: string, message: string) {
    super(message);
  }
}

export function parseQuickReplyId(value: unknown): string {
  if (typeof value !== "string" || !/^[a-f0-9]{64}$/.test(value)) {
    throw new AccountInputError("Choose a saved quick reply.");
  }
  return value;
}

function validFields(input: Record<string, unknown>, allowed: readonly string[]): void {
  if (Object.keys(input).some(key => !allowed.includes(key))) {
    throw new AccountInputError("The quick reply includes an unsupported field.");
  }
}

function content(input: Record<string, unknown>) {
  const title = parseMessageText(input.title);
  if (codePointLength(title) > maxTitleLength || /[\n\t]/.test(title)) {
    throw new AccountInputError(`Enter a one-line title of up to ${maxTitleLength} characters.`);
  }
  const text = parseMessageText(input.text);
  if (containsContactDetails(title) || containsContactDetails(text)) {
    throw new AccountInputError("Remove email addresses and phone numbers before saving a quick reply.");
  }
  return { title, text };
}

async function authorize(db: Firestore, transaction: Transaction, actor: AuthenticatedUser): Promise<void> {
  requirePermission(actor.role, "manage_own_quick_replies");
  const account = await transaction.get(db.collection("users").doc(actor.uid));
  if (!accountMatchesActor(accountFrom(actor.uid, account.data()), actor)) throw new PermissionDeniedError();
}

function publicReply(id: string, data: FirebaseFirestore.DocumentData) {
  return {
    id, title: data.title as string, text: data.text as string, revision: data.revision as number,
    created_at: (data.created_at as Timestamp).toDate().toISOString(),
    updated_at: (data.updated_at as Timestamp).toDate().toISOString(),
  };
}

export async function listQuickReplies(db: Firestore, actor: AuthenticatedUser) {
  return db.runTransaction(async transaction => {
    await authorize(db, transaction, actor);
    const snapshot = await transaction.get(activeReplies(replies(db, actor.uid)));
    return snapshot.docs.map(doc => publicReply(doc.id, doc.data()))
      .sort((a, b) => a.title.localeCompare(b.title, "en", { sensitivity: "base" }) || a.id.localeCompare(b.id));
  }, { readOnly: true });
}

export async function createQuickReply(db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>) {
  validFields(input, ["title", "text", "request_id"]);
  const data = content(input);
  const requestId = parseMessageRequestId(input.request_id);
  const library = replies(db, actor.uid);
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "support_chat_quick_reply", requestId])).digest("hex");
  const ref = library.doc(id);
  return db.runTransaction(async transaction => {
    await authorize(db, transaction, actor);
    const existing = (await transaction.get(ref)).data();
    if (existing) {
      if (existing.deleted === true || existing.title !== data.title || existing.text !== data.text) {
        throw new QuickReplyError(409, "request-conflict", "This request ID has already been used. Refresh your quick replies.");
      }
      return { reply: publicReply(id, existing), created: false };
    }
    const saved = await transaction.get(activeReplies(library).select().limit(maxReplies));
    if (saved.size >= maxReplies) {
      throw new AccountInputError(`You can save up to ${maxReplies} quick replies. Delete one before adding another.`);
    }
    const now = Timestamp.now();
    const reply = { ...data, revision: 1, created_at: now, updated_at: now };
    transaction.create(ref, { ...reply, deleted: false });
    return { reply: publicReply(id, reply), created: true };
  });
}

async function readForChange(transaction: Transaction, ref: FirebaseFirestore.DocumentReference, revision: unknown) {
  if (typeof revision !== "number" || !Number.isSafeInteger(revision) || revision < 1) {
    throw new AccountInputError("Supply the saved quick reply revision.");
  }
  const data = (await transaction.get(ref)).data();
  if (!data || data.deleted === true) throw new QuickReplyError(404, "not-found", "Quick reply not found.");
  if (data.revision !== revision) {
    throw new QuickReplyError(409, "stale-revision", "This quick reply changed. Refresh and try again.");
  }
  return { data, revision };
}

export async function updateQuickReply(
  db: Firestore, actor: AuthenticatedUser, id: string, input: Record<string, unknown>,
) {
  validFields(input, ["title", "text", "revision"]);
  const changes = content(input);
  const ref = replies(db, actor.uid).doc(id);
  return db.runTransaction(async transaction => {
    await authorize(db, transaction, actor);
    const { data, revision } = await readForChange(transaction, ref, input.revision);
    const updated = { ...changes, revision: revision + 1, updated_at: Timestamp.now() };
    transaction.update(ref, updated);
    return publicReply(id, { ...data, ...updated });
  });
}

export async function deleteQuickReply(
  db: Firestore, actor: AuthenticatedUser, id: string, input: Record<string, unknown>,
): Promise<void> {
  validFields(input, ["revision"]);
  const ref = replies(db, actor.uid).doc(id);
  await db.runTransaction(async transaction => {
    await authorize(db, transaction, actor);
    await readForChange(transaction, ref, input.revision);
    // Remove the content and reserve the ID so a delayed create retry cannot restore it.
    transaction.set(ref, { deleted: true });
  });
}
