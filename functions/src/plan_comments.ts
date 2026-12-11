import { DocumentData, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment, identifier } from "./account_service";
import { hasPermission, PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { sharesDietPlans } from "./plan_review";

const comments = "diet_plan_comments";
const discussableStatuses = new Set(["draft", "submitted"]);

async function planContext(db: Firestore, transaction: Transaction, actor: AuthenticatedUser, planId: string) {
  const [accountDoc, snapshot] = await Promise.all([
    transaction.get(db.doc(`users/${actor.uid}`)), transaction.get(db.collection("diet_plans").doc(planId)),
  ]);
  const account = accountFrom(actor.uid, accountDoc.data());
  const plan = snapshot.data();
  if (!plan || !accountMatchesActor(account, actor) || !hasPermission(account.role, "discuss_diet_plans")) {
    throw new PermissionDeniedError();
  }
  const clientId = identifier(plan.client_id);
  const assignment = await getCurrentAssignment(db, clientId, transaction);
  if (!assignment || !assignmentIncludesActor(actor, assignment) || !await sharesDietPlans(db, clientId, transaction)) {
    throw new PermissionDeniedError("The client is outside the current assignment.");
  }
  return { plan, clientId, authorName: account.full_name || actor.displayName?.trim() || actor.uid };
}

function planMealsByDay(plan: DocumentData): Record<number, string[]> {
  const mealsByDay: Record<number, string[]> = {};
  const label = (type: string) => type.replaceAll("_", " ").replace(/\b[a-z]/g, char => char.toUpperCase());
  const schedule = plan.days ?? plan.meal_days;
  if (Array.isArray(schedule)) {
    for (const [index, day] of schedule.entries()) {
      if (!Array.isArray(day?.meals)) continue;
      const meals: string[] = day.meals.map((meal: DocumentData, mealIndex: number) =>
        typeof meal?.type === "string" ? label(meal.type) :
          `Meal ${mealIndex + 1}${typeof meal?.title === "string" ? ` · ${meal.title}` : ""}`);
      mealsByDay[day.day ?? index + 1] = meals.map((meal, mealIndex) =>
        meals.indexOf(meal) === meals.lastIndexOf(meal) ? meal : `Meal ${mealIndex + 1} · ${meal}`);
    }
  } else if (Array.isArray(plan.food_items)) {
    for (const food of plan.food_items) {
      const slot = food?.slot;
      if (typeof slot?.day !== "number" || typeof slot.meal !== "string") continue;
      const meals = mealsByDay[slot.day] ??= [];
      const name = label(slot.meal);
      if (!meals.includes(name)) meals.push(name);
    }
  }
  return mealsByDay;
}

export async function listPlanComments(db: Firestore, transaction: Transaction, planId: string, clientId: string) {
  const plan = (await transaction.get(db.collection("diet_plans").doc(planId))).data();
  if (!plan || plan.client_id !== clientId) throw new PermissionDeniedError();
  const rows = await transaction.get(db.collection(comments).where("plan_id", "==", planId));
  const items = rows.docs
    .map(doc => commentView(doc.id, doc.data()))
    .filter(item => item.client_id === clientId)
    .sort((first, second) => (first.created_at ?? "").localeCompare(second.created_at ?? ""));
  return { comments: items, can_add: discussableStatuses.has(plan.status), meals_by_day: planMealsByDay(plan) };
}

export async function addPlanComment(db: Firestore, actor: AuthenticatedUser, planId: string,
  body: Record<string, unknown>) {
  const day = body.day;
  if (typeof day !== "number" || !Number.isInteger(day) || day < 1 || day > 15) {
    throw new AccountInputError("Choose a plan day between 1 and 15.");
  }
  const meal = body.meal ?? null;
  const text = typeof body.body === "string" ? body.body.trim() : "";
  if (!text || text.length > 1000) {
    throw new AccountInputError("Enter a comment up to 1000 characters.");
  }
  if (Object.keys(body).some(key => !["day", "meal", "body"].includes(key))) {
    throw new AccountInputError("The comment includes an unsupported field.");
  }
  const reference = db.collection(comments).doc();
  return db.runTransaction(async transaction => {
    const { plan, clientId, authorName } = await planContext(db, transaction, actor, planId);
    if (!discussableStatuses.has(plan.status)) {
      throw new AccountInputError("Add comments while the plan is a draft or submitted for review.");
    }
    if (meal !== null && (typeof meal !== "string" || !planMealsByDay(plan)[day]?.includes(meal))) {
      throw new AccountInputError("Choose a meal on this day or comment on the whole day.");
    }
    const record = {
      plan_id: planId, client_id: clientId, plan_version: plan.version ?? 1, day, meal,
      body: text, author_id: actor.uid, author_name: authorName, author_role: actor.role,
      resolved: false, created_at: Timestamp.now(),
    };
    transaction.create(reference, record);
    return { comment: commentView(reference.id, record) };
  });
}

export async function resolvePlanComment(db: Firestore, actor: AuthenticatedUser, planId: string,
  commentId: string, body: Record<string, unknown>) {
  if (body.resolved !== true || Object.keys(body).length !== 1) {
    throw new AccountInputError("Mark this comment as resolved.");
  }
  const reference = db.collection(comments).doc(identifier(commentId));
  const resolved = await db.runTransaction(async transaction => {
    const { clientId, authorName } = await planContext(db, transaction, actor, planId);
    const snapshot = await transaction.get(reference);
    const data = snapshot.data();
    if (!data || data.plan_id !== planId || data.client_id !== clientId) {
      throw new PermissionDeniedError("The comment does not belong to this plan.");
    }
    if (data.resolved === true) return commentView(snapshot.id, data);
    const changed = {
      resolved: true,
      resolved_by_id: actor.uid,
      resolved_by_name: authorName,
      resolved_at: Timestamp.now(),
    };
    transaction.update(reference, changed);
    return commentView(snapshot.id, { ...data, ...changed });
  });
  return { comment: resolved };
}

function commentView(id: string, data: DocumentData) {
  const date = (value: unknown) => value instanceof Timestamp ? value.toDate().toISOString() : null;
  return {
    id,
    plan_id: data.plan_id,
    client_id: data.client_id,
    day: data.day,
    meal: data.meal ?? null,
    body: data.body,
    author_id: data.author_id,
    author_name: data.author_name,
    author_role: data.author_role,
    resolved: data.resolved === true,
    resolved_by_name: data.resolved_by_name ?? null,
    resolved_at: date(data.resolved_at),
    created_at: date(data.created_at),
  };
}
