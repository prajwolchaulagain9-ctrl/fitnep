import { caloriesPerUnit, matchServing } from "./food_swap_serving";
import { createHash } from "node:crypto";
import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import { isCataloguePlanDays } from "./diet_plan_days";
import { alternativeScreeningMetadata, approvedAlternatives } from "./approved_alternatives";
import type { AlternativeRejection } from "./food_alternatives";
import type { PlanFoodItem } from "./food_catalogue";
import type { DatedPlan, ScheduledMealIdentity } from "./client_daily_meals";

type Day = Pick<DatedPlan, "plan"> & { day: number; scheduled_date: string };
const digest = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
const swaps = (db: Firestore, client: string, day: Day) =>
  db.collection(`users/${client}/food_swap_days`).doc(digest([day.plan.id, day.plan.version, day.scheduled_date]))
    .collection("items");

export async function dailyReplacements(db: Firestore, tx: Transaction, client: string, day: Day) {
  const rows = await tx.get(swaps(db, client, day));
  return rows.docs.map(row => ({
    meal_key: row.get("meal_key"), index: row.get("index"), replacement: row.get("replacement"),
  }));
}

export class FoodSwapError extends AccountInputError {
  constructor(readonly code: AlternativeRejection | "swap-unavailable") {
    super(code === "restrictions-conflict" ? "This alternative conflicts with your recorded food restrictions. Refresh your options."
      : code === "restriction-information-required" ? "There is insufficient information to check this alternative. Refresh your options."
      : "This swap is no longer available. Reload your meals.");
  }
}

export async function foodSwap(db: Firestore, tx: Transaction, client: string, day: Day,
  identity: ScheduledMealIdentity, input: Record<string, unknown>) {
  const index = input.index;
  const key = identity.meal_key;
  if (typeof index !== "number" || !Number.isSafeInteger(index) || index < 0 ||
      (input.action !== "preview" && input.action !== "confirm")) throw new AccountInputError("Choose a planned food.");
  const { days, food_items } = day.plan;
  const items = isCataloguePlanDays(days)
    ? days[day.day - 1]?.meals[Number(key.slice(5))]?.items
    : !days && Array.isArray(food_items) ? (food_items as PlanFoodItem[]).filter(food =>
      food.slot?.day === day.day && key === "slot-" + food.slot.meal) : undefined;
  const planned = items?.[index];
  const unavailable = () => new FoodSwapError("swap-unavailable");
  if (!planned || !("nutrition" in planned) || !planned.amount || !Number.isFinite(caloriesPerUnit(planned))) {
    if (input.action === "preview") return { options: [] };
    throw unavailable();
  }
  const ref = swaps(db, client, day).doc(key + "-" + index);
  const version = db.doc(`diet_plans/${identity.plan_id}/versions/${identity.plan_version}`);
  const [saved, current] = await Promise.all([tx.get(version), tx.get(ref)]);
  if (saved.get("client_id") !== client || saved.get("status") !== "published") {
    if (input.action === "preview") return { options: [] };
    throw unavailable();
  }
  const original: PlanFoodItem = current.get("replacement") ?? planned;
  const options = [];
  const rejections: AlternativeRejection[] = [];
  // Repeated swaps stay anchored to the published food and calorie target.
  const choices = await approvedAlternatives(db, tx, client, planned.food_id);
  for (const { assignment, approval, item, rejection } of choices) {
    if (item.food_id === original.food_id) continue;
    const candidate = matchServing(planned, item)?.replacement;
    if (!candidate) continue;
    const { team, data } = assignment;
    const token = digest([identity, index, current.get("event_id") ?? null, team.dietitianId,
      data.version ?? null, data.assigned_at ?? null, approval, candidate]);
    if (input.action === "confirm" && input.token === token) {
      if (rejection) throw new FoodSwapError(rejection);
      const event = ref.collection("history").doc();
      const record = { ...identity, client_id: client, day: day.day, index, original, replacement: candidate,
        dietitian_id: team.dietitianId, approval_id: approval.individualApprovalId, list_ids: approval.exchangeListIds,
        list_id: approval.exchangeListIds[0] ?? null, event_id: event.id, confirmed_at: FieldValue.serverTimestamp() };
      tx.create(event, record);
      tx.set(ref, record);
      return { confirmed: true };
    }
    if (rejection) rejections.push(rejection);
    else options.push({ token, replacement: candidate });
  }
  if (input.action !== "preview") throw unavailable();
  return { original: { ...original, kcal: caloriesPerUnit(original) * original.amount! }, options,
    ...alternativeScreeningMetadata(options.length, rejections) };
}
