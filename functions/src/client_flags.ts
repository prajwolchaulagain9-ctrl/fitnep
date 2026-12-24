import { Firestore, Timestamp } from "firebase-admin/firestore";
import { accountFrom, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { nepalCalendarDate, storedTimeMillis } from "./nepal_time";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { completedWeightPeriod, weightReminderPreferences } from "./weight_reminders";

const day = 86400000;
export function flagIntervals(settings: Record<string, unknown> = {}) {
  const days = (value: unknown, fallback: number) =>
    typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= 365 ? value : fallback;
  return {
    meal_days: days(settings.meal_days, 3),
    weight_days: days(settings.weight_days, 7),
    inactive_days: days(settings.inactive_days, 7),
  };
}

export function daysSince(now: number, then: number) {
  return (Date.parse(nepalCalendarDate(now)) - Date.parse(nepalCalendarDate(then))) / day;
}

export function weightOverdue(now: number, registered: number, latest: string | undefined,
  schedule: unknown, interval: number) {
  const first = (schedule as { first_due_at?: unknown } | undefined)?.first_due_at;
  if (first instanceof Timestamp) {
    const start = completedWeightPeriod(schedule, first);
    if (start) {
      // Shift the calendar boundary to the scheduled time. A weight earlier
      // on the due date still completes that period.
      const timeOfDay = first.toMillis() - start.toMillis();
      const due = completedWeightPeriod(schedule, Timestamp.fromMillis(now - timeOfDay - 1));
      return !!due && (!latest || latest < nepalCalendarDate(due.toMillis()));
    }
  }
  return latest ? Date.parse(nepalCalendarDate(now)) - Date.parse(latest) >= interval * day
    : daysSince(now, registered) >= interval;
}

// Project one row per current assignment. Re-reading cannot duplicate a flag,
// and resolving one condition leaves the other conditions intact.
export async function listClientFlags(db: Firestore, actor: AuthenticatedUser, correlationId: string) {
  if (actor.role !== "staff") throw new PermissionDeniedError();
  const now = Date.now();
  const today = nepalCalendarDate(now);
  const intervals = flagIntervals((await db.doc("settings/client_flags").get()).data());
  const assignments = await db.collection("client_assignments").where("staff_ids", "array-contains", actor.uid).get();
  const consent = new FirestorePrivacyAcceptanceStore(db);
  const preferences = new FirestorePrivacyPreferencesRepository(db);
  const audit = new FirestoreAuditWriter(db);
  const load = (id: string) => db.runTransaction(async tx => {
    const staff = await tx.get(db.collection("users").doc(actor.uid));
    if (!accountMatchesActor(accountFrom(actor.uid, staff.data()), actor)) throw new PermissionDeniedError();
    const assignment = await getCurrentAssignment(db, id, tx);
    if (!assignment || !assignmentIncludesActor(actor, assignment) ||
        !await consent.hasCurrentAcceptance(id, tx)) return null;
    const sharing = await preferences.getForClient(id, tx);
    const registered = Date.parse(assignment.client.created_at);
    const last = storedTimeMillis(assignment.lastActivityAt);
    const idle = daysSince(now, Number.isFinite(last) ? last : registered);
    const inactive = sharing.shareActivityData && idle >= intervals.inactive_days;
    const checkMeals = sharing.shareMealAdherence && !sharing.mealAdherenceExcludedMemberIds.includes(actor.uid)
      && daysSince(now, registered) >= intervals.meal_days;
    let missing = false;
    if (checkMeals) {
      const start = nepalCalendarDate(now - (intervals.meal_days - 1) * day);
      const meals = await tx.get(db.collectionGroup("plans").where("client_id", "==", id)
        .where("scheduled_date", ">=", start).where("scheduled_date", "<=", today).select("statuses"));
      missing = !meals.docs.some(doc => doc.ref.path.startsWith(`client_meal_logs/${id}/days/`) &&
        Object.values(doc.get("statuses") ?? {}).includes("logged"));
    }
    let overdue = false;
    if (sharing.shareNutritionRecords) {
      const [weights, intake, reminders] = await Promise.all([
        tx.get(db.collection(`clients/${id}/weight_records`).where("measurement_date", "<=", today)
          .orderBy("measurement_date", "desc").limit(1)),
        tx.get(db.doc(`client_intakes/${id}`)),
        tx.get(weightReminderPreferences(db, id)),
      ]);
      let latest = weights.docs[0]?.id;
      const submitted = storedTimeMillis(intake.get("submitted_at"));
      const kg = intake.get("health_information.weight_kg");
      if (intake.get("client_id") === id && Number.isFinite(kg) && kg >= 1 && kg <= 500 &&
          Number.isFinite(submitted) && submitted <= now) {
        const date = nepalCalendarDate(submitted);
        if (!latest || date > latest) latest = date;
      }
      overdue = weightOverdue(now, registered, latest, reminders.get("weight_reminder_schedule"), intervals.weight_days);
    }
    if (checkMeals || sharing.shareNutritionRecords || sharing.shareActivityData) {
      audit.appendInTransaction(tx, { actor, action: "health.read", correlationId, clientId: id,
        targetType: "record_collection", targetId: "client_flags", outcome: "succeeded" });
    }
    if (!missing && !overdue && !inactive) return null;
    return { id, name: assignment.client.full_name || id, missing_meals: missing, overdue_weight: overdue,
      days_inactive: inactive ? idle : null, can_chat: sharing.shareSupportChat };
  });
  const clients = [];
  for (let i = 0; i < assignments.size; i += 12) {
    const rows = await Promise.all(assignments.docs.slice(i, i + 12).map(doc => load(doc.id)));
    for (const row of rows) if (row) clients.push(row);
  }
  clients.sort((a, b) => (b.days_inactive ?? 0) - (a.days_inactive ?? 0) || a.name.localeCompare(b.name));
  return { clients, ...intervals };
}
