import { caloriesPerUnit, matchServing } from "./food_swap_serving";
import { createHash } from "node:crypto";
import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";
import { AccountInputError } from "./account_service";
import { isCataloguePlanDays } from "./diet_plan_days";
import { dietPlanChecks } from "./diet_plan_conflicts";
import { catalogueFoodConflicts } from "./diet_plan_workflow";
import { parseIntake } from "./firestore_client_intake_repository";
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
  const unavailable = () => new AccountInputError("This swap is no longer available. Reload your meals.");
  if (!planned || !("nutrition" in planned) || !planned.amount || !Number.isFinite(caloriesPerUnit(planned))) {
    if (input.action === "preview") return { options: [] };
    throw unavailable();
  }
  const ref = swaps(db, client, day).doc(key + "-" + index);
  const version = db.doc(`diet_plans/${identity.plan_id}/versions/${identity.plan_version}`);
  const [saved, current, intake] = await Promise.all([
    tx.get(version), tx.get(ref), tx.get(db.doc("client_intakes/" + client)),
  ]);
  const owner = saved.get("dietitian_id");
  if (saved.get("client_id") !== client || saved.get("status") !== "published" ||
      typeof owner !== "string" || !owner || !intake.exists || intake.get("status") === "draft") {
    if (input.action === "preview") return { options: [] };
    throw unavailable();
  }
  const checks = dietPlanChecks(parseIntake(client, intake.data()!));
  const lists = await tx.get(db.collection(`users/${owner}/exchange_lists`).where("status", "==", "active"));
  const original: PlanFoodItem = current.get("replacement") ?? planned;
  const options = [];
  const seen = new Set<string>();
  for (const list of lists.docs) {
    const foods = list.get("items") as PlanFoodItem[];
    // Approval stays anchored to the published food even after another swap.
    if (list.get("owner_id") !== owner || !Array.isArray(foods) ||
        !foods.some(food => food.food_id === planned.food_id)) continue;
    for (const food of foods) {
      if (seen.has(food.food_id) || food.food_id === original.food_id) continue;
      const match = matchServing(planned, food);
      const candidate = food.food_id === planned.food_id
        ? { ...planned, kcal: caloriesPerUnit(planned) * planned.amount } : match?.replacement;
      if (!candidate || catalogueFoodConflicts(candidate, checks, intake.get("allergies") ?? intake.get("food_allergies")).size) continue;
      seen.add(food.food_id);
      const token = digest([identity, index, current.get("event_id") ?? null, list.id, list.get("revision"), candidate]);
      if (input.action === "confirm" && input.token === token) {
        const event = ref.collection("history").doc();
        const record = { ...identity, client_id: client, day: day.day, index, original, replacement: candidate,
          list_id: list.id, event_id: event.id, confirmed_at: FieldValue.serverTimestamp() };
        tx.create(event, record);
        tx.set(ref, record);
        return { confirmed: true };
      }
      options.push({ token, replacement: candidate });
    }
  }
  if (input.action !== "preview") throw unavailable();
  return { original: { ...original, kcal: caloriesPerUnit(original) * original.amount! }, options };
}
