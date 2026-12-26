import { Firestore, Transaction } from "firebase-admin/firestore";

import { engagementView, readEngagement, saveEngagement } from "./client_engagement";
import { readMealTracking } from "./client_daily_meals";
import { AuthenticatedUser } from "./domain";
import { readWaterDay } from "./water_day";
import { readWaterTarget } from "./water_targets";

/**
 * Today's goals, the streak and the badges for the client's Home, in one
 * audited read. It also saves today's outcome when that changed without the
 * client recording anything, for example after the plan was revised.
 */
export async function readClientEngagement(db: Firestore, transaction: Transaction, actor: AuthenticatedUser,
  clientId: string, correlationId: string) {
  const now = Date.now();
  const { state, days } = await readEngagement(db, transaction, clientId, now);
  const [meals, water, target] = await Promise.all([
    readMealTracking(db, transaction, clientId, state.today),
    readWaterDay(db, transaction, clientId, state.today),
    readWaterTarget(db, transaction, clientId, state.today),
  ]);
  const facts = { meals, water_ml: water.total_ml, target };
  const outcome = saveEngagement(db, transaction, clientId, state, facts, { now, actor, correlationId });
  return engagementView(state, days, facts, outcome);
}
