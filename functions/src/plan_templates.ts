import { createHash } from "node:crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { isManualPlanFood, parsePlanDays, PlanDay, planDayFoodItems, resolvePlanDays } from "./diet_plan_days";
import { isCustomFoodId } from "./food_catalogue";
import { containsContactDetails, isRecord, parseRequestId, parseRevision, requireDietitian } from "./meal_library";

// Shared diet plan templates. Every dietitian can read, use and duplicate any
// template; only its creator (owner_id) may edit or delete it. Templates hold
// meal content only (no client, plan or health information), and client plans
// receive copies, never references, so editing or deleting a template never
// changes a client plan. No route changes owner_id.

export const planTemplateLimits = {
  maxPerOwner: 100,
  titleMaxLength: 120,
  descriptionMaxLength: 2000,
} as const;

export class PlanTemplateError extends Error {
  constructor(readonly statusCode: 403 | 404, message: string) {
    super(message);
    this.name = "PlanTemplateError";
  }
}

const notFound = () => new PlanTemplateError(404, "Template not found.");
const notOwner = (action: "edit" | "delete") => new PlanTemplateError(403,
  `Only the dietitian who created this template can ${action} it. Duplicate it to make your own copy.`);
const templates = (db: Firestore) => db.collection("plan_templates");
const summaryRef = (db: Firestore, uid: string) => db.doc(`users/${uid}/plan_template_state/summary`);
const summaryFields = ["owner_id", "owner_name", "title", "description", "day_count", "meal_count", "revision",
  "source_template_id", "created_at", "updated_at"] as const;

type TemplateContent = { title: string; description: string; days: ReturnType<typeof parsePlanDays> };

export function parseTemplateId(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new AccountInputError("Choose a template.");
  }
  return value;
}

function rejectContactDetails(value: string, field: string): void {
  if (containsContactDetails(value)) {
    // Templates are shared with every dietitian; never echo the detected value.
    throw new AccountInputError(`Remove e-mail addresses and phone numbers from the ${field}.`);
  }
}

export function parseTemplateContent(input: Record<string, unknown>): TemplateContent {
  const rawTitle = input.title;
  const title = typeof rawTitle === "string" ? rawTitle.trim() : "";
  if (!title || title.length > planTemplateLimits.titleMaxLength || /[\u0000-\u001f\u007f]/.test(title)) {
    throw new AccountInputError(`Enter a template name of up to ${planTemplateLimits.titleMaxLength} characters.`);
  }
  rejectContactDetails(title, "template name");
  const rawDescription = input.description;
  if (rawDescription !== undefined && rawDescription !== null && typeof rawDescription !== "string") {
    throw new AccountInputError("Enter valid template notes.");
  }
  const description = typeof rawDescription === "string" ? rawDescription.trim() : "";
  if (description.length > planTemplateLimits.descriptionMaxLength ||
      /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(description)) {
    throw new AccountInputError(`Enter template notes of up to ${planTemplateLimits.descriptionMaxLength} characters.`);
  }
  if (description) rejectContactDetails(description, "template notes");
  const days = parsePlanDays(input.days);
  for (const [dayIndex, day] of days.entries()) {
    for (const [mealIndex, meal] of day.meals.entries()) {
      const label = `day ${dayIndex + 1}, meal ${mealIndex + 1}`;
      rejectContactDetails(meal.title, `meal name (${label})`);
      if (meal.note) rejectContactDetails(meal.note, `meal note (${label})`);
      for (const item of meal.items) {
        // Templates stay catalogue-only (owner decision 2026-12-18): manually
        // typed foods are kept to client plans.
        if (isManualPlanFood(item)) {
          throw new AccountInputError(
            "Shared templates can use FitNep catalogue foods only. Remove manually added foods before saving.");
        }
        // Custom foods belong to one dietitian's catalogue, so other
        // dietitians could not use them in a client plan.
        if (isCustomFoodId(item.food_id)) {
          throw new AccountInputError(
            "Shared templates can use FitNep catalogue foods only. Replace custom foods before saving.");
        }
        if (item.amount_text !== undefined) rejectContactDetails(item.amount_text, `food quantity (${label})`);
        if (item.preparation !== undefined) rejectContactDetails(item.preparation, `preparation (${label})`);
      }
    }
  }
  return { title, description, days };
}

function isoTime(value: unknown): string | null {
  return value instanceof Timestamp ? value.toDate().toISOString() : null;
}

function mealCount(days: readonly { meals: readonly unknown[] }[]): number {
  return days.reduce((total, day) => total + day.meals.length, 0);
}

export function publicTemplateSummary(id: string, data: DocumentData, viewerId: string) {
  return {
    id, title: data.title as string, description: (data.description ?? "") as string,
    owner_name: (data.owner_name ?? "") as string, is_owner: data.owner_id === viewerId,
    day_count: data.day_count as number, meal_count: data.meal_count as number,
    revision: data.revision as number, source_template_id: (data.source_template_id ?? null) as string | null,
    created_at: isoTime(data.created_at), updated_at: isoTime(data.updated_at),
  };
}

export function publicTemplate(id: string, data: DocumentData, viewerId: string) {
  return { ...publicTemplateSummary(id, data, viewerId), days: (data.days ?? []) as PlanDay[] };
}

function readCount(data: DocumentData | undefined): number {
  const value = data?.template_count;
  return Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

function auditTemplate(
  audit: FirestoreAuditWriter, transaction: Transaction, actor: AuthenticatedUser, correlationId: string,
  action: "plan_template.created" | "plan_template.updated" | "plan_template.duplicated" | "plan_template.deleted",
  templateId: string, revision: number,
) {
  audit.appendInTransaction(transaction, {
    actor, action, targetType: "plan_template", targetId: templateId, revision, outcome: "succeeded", correlationId,
  });
}

function requireOwner(data: DocumentData, uid: string, action: "edit" | "delete"): void {
  if (data.owner_id !== uid) throw notOwner(action);
}

export async function listPlanTemplates(db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>) {
  if (Object.keys(query).some(key => key !== "owner")) {
    throw new AccountInputError("Filter templates by owner only.");
  }
  const { owner = "all" } = query;
  if (owner !== "all" && owner !== "me") throw new AccountInputError("Choose all templates or your own.");
  await requireDietitian(db, actor);
  // Summaries only: day content is read when a template is opened.
  const base = templates(db).select(...summaryFields);
  const snapshot = await (owner === "me" ? base.where("owner_id", "==", actor.uid) : base).get();
  const summary = await summaryRef(db, actor.uid).get();
  const list = snapshot.docs
    .map(doc => publicTemplateSummary(doc.id, doc.data(), actor.uid))
    .sort((a, b) => a.title.localeCompare(b.title, "en", { sensitivity: "base" }) || a.id.localeCompare(b.id));
  return {
    templates: list,
    counts: { own: readCount(summary.data()) },
    limits: { own_max: planTemplateLimits.maxPerOwner },
  };
}

export async function getPlanTemplate(db: Firestore, actor: AuthenticatedUser, templateId: string) {
  await requireDietitian(db, actor);
  const snapshot = await templates(db).doc(templateId).get();
  if (!snapshot.exists) throw notFound();
  return publicTemplate(snapshot.id, snapshot.data()!, actor.uid);
}

async function createOwnedTemplate(
  db: Firestore, actor: AuthenticatedUser, requestId: string, correlationId: string,
  build: (transaction: Transaction) => Promise<{ content: { title: string; description: string; days: PlanDay[] };
    fingerprint: string; sourceTemplateId?: string }>,
  event: "plan_template.created" | "plan_template.duplicated",
) {
  const id = createHash("sha256").update(JSON.stringify([actor.uid, "plan_template", requestId])).digest("hex");
  const ref = templates(db).doc(id);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [existing, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    const { content, fingerprint, sourceTemplateId } = await build(transaction);
    if (existing.exists) {
      // A retried request returns the saved template; different content under
      // the same request ID is refused.
      if (existing.get("owner_id") !== actor.uid || existing.get("request_fingerprint") !== fingerprint) {
        throw new AccountInputError("This template was already saved. Open it from the template library to make changes.");
      }
      return;
    }
    const count = readCount(summary.data());
    if (count >= planTemplateLimits.maxPerOwner) {
      throw new AccountInputError(
        `You have ${planTemplateLimits.maxPerOwner} templates, the most allowed. Delete one before adding another.`);
    }
    const now = FieldValue.serverTimestamp();
    transaction.create(ref, {
      owner_id: actor.uid, owner_name: scopedActor.displayName, title: content.title, description: content.description,
      days: content.days, day_count: content.days.length, meal_count: mealCount(content.days), revision: 1,
      request_fingerprint: fingerprint, source_template_id: sourceTemplateId ?? null, created_at: now, updated_at: now,
    });
    transaction.set(summaryRef(db, actor.uid), { template_count: count + 1, updated_at: now });
    auditTemplate(audit, transaction, scopedActor, correlationId, event, id, 1);
  });
  return publicTemplate(id, (await ref.get()).data()!, actor.uid);
}

export async function createPlanTemplate(
  db: Firestore, actor: AuthenticatedUser, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  if (Object.keys(input).some(key => !["title", "description", "days", "request_id"].includes(key))) {
    throw new AccountInputError("The template includes an unsupported field.");
  }
  const content = parseTemplateContent(input);
  const requestId = parseRequestId(input.request_id);
  const fingerprint = createHash("sha256").update(JSON.stringify(content)).digest("hex");
  return createOwnedTemplate(db, actor, requestId, correlationId, async () => ({
    content: { ...content, days: resolvePlanDays(content.days) }, fingerprint,
  }), "plan_template.created");
}

export async function duplicatePlanTemplate(
  db: Firestore, actor: AuthenticatedUser, templateId: string, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  if (Object.keys(input).some(key => key !== "request_id")) {
    throw new AccountInputError("The request includes an unsupported field.");
  }
  const requestId = parseRequestId(input.request_id);
  const fingerprint = createHash("sha256").update(JSON.stringify(["duplicate", templateId])).digest("hex");
  return createOwnedTemplate(db, actor, requestId, correlationId, async transaction => {
    const source = await transaction.get(templates(db).doc(templateId));
    if (!source.exists) throw notFound();
    const data = source.data()!;
    const title = `Copy of ${data.title as string}`.slice(0, planTemplateLimits.titleMaxLength).trim();
    // The copy keeps the stored food details exactly; it never re-resolves them.
    return {
      content: { title, description: (data.description ?? "") as string, days: (data.days ?? []) as PlanDay[] },
      fingerprint, sourceTemplateId: templateId,
    };
  }, "plan_template.duplicated");
}

export async function updatePlanTemplate(
  db: Firestore, actor: AuthenticatedUser, templateId: string, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  if (Object.keys(input).some(key => !["title", "description", "days", "revision"].includes(key))) {
    throw new AccountInputError("The template includes an unsupported field.");
  }
  const content = parseTemplateContent(input);
  const revision = parseRevision(input.revision);
  const ref = templates(db).doc(templateId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw notFound();
    const current = snapshot.data()!;
    requireOwner(current, actor.uid, "edit");
    if (current.revision !== revision) throw new AccountInputError("This template changed. Refresh before continuing.");
    const previous = planDayFoodItems((current.days ?? []) as PlanDay[]);
    const days = resolvePlanDays(content.days, new Map(), previous);
    const next = revision + 1;
    transaction.update(ref, {
      title: content.title, description: content.description, days, day_count: days.length,
      meal_count: mealCount(days), revision: next, updated_at: FieldValue.serverTimestamp(),
    });
    auditTemplate(audit, transaction, scopedActor, correlationId, "plan_template.updated", templateId, next);
  });
  return publicTemplate(templateId, (await ref.get()).data()!, actor.uid);
}

export async function deletePlanTemplate(
  db: Firestore, actor: AuthenticatedUser, templateId: string, input: Record<string, unknown>, correlationId: string,
) {
  if (!isRecord(input)) throw new AccountInputError("Invalid request.");
  if (Object.keys(input).some(key => key !== "revision")) {
    throw new AccountInputError("The request includes an unsupported field.");
  }
  const revision = parseRevision(input.revision);
  const ref = templates(db).doc(templateId);
  const audit = new FirestoreAuditWriter(db);
  await db.runTransaction(async transaction => {
    const scopedActor = await requireDietitian(db, actor, transaction);
    const [snapshot, summary] = await Promise.all([transaction.get(ref), transaction.get(summaryRef(db, actor.uid))]);
    if (!snapshot.exists) throw notFound();
    const current = snapshot.data()!;
    requireOwner(current, actor.uid, "delete");
    if (current.revision !== revision) throw new AccountInputError("This template changed. Refresh before continuing.");
    // Client plans hold their own copies, so they are not touched.
    transaction.delete(ref);
    transaction.set(summaryRef(db, actor.uid), {
      template_count: Math.max(0, readCount(summary.data()) - 1), updated_at: FieldValue.serverTimestamp(),
    });
    auditTemplate(audit, transaction, scopedActor, correlationId, "plan_template.deleted", templateId, revision);
  });
  return { id: templateId, deleted: true };
}
