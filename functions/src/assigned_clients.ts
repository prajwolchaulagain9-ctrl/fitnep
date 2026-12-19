import { FieldPath, Firestore } from "firebase-admin/firestore";
import { AccountInputError, accountFrom, accountMatchesActor, getCurrentAssignment } from "./account_service";
import { FirestoreAuditWriter } from "./audit";
import { healthAuditTarget } from "./audited_health_reads";
import { PermissionDeniedError } from "./authorization_policy";
import { deriveClientOnboardingProgress, latestPlanStatus, onboardingPlanStatus, onboardingProgressSummary,
  onboardingSharingEnabled, readOnboardingPlans, readOnboardingRecords } from "./client_onboarding_progress";
import { AuthenticatedUser } from "./domain";
import { storedTimeMillis } from "./nepal_time";
import { FirestorePackageService } from "./package_membership_service";

const planFilters = ["no_plan", "draft", "submitted", "returned", "approved", "published", "locked"] as const;
type PlanFilter = typeof planFilters[number];
type PlanStatus = PlanFilter | "unavailable";

export async function listAssignedDietitianClients(
  db: Firestore, actor: AuthenticatedUser, query: Record<string, unknown>,
  after: string | undefined, correlationId: string,
) {
  if (actor.role !== "dietitian") throw new PermissionDeniedError();
  const { search, planFilter, limit } = parseQuery(query);
  const assignments = db.collection("client_assignments").where("dietitian_id", "==", actor.uid)
    .orderBy(FieldPath.documentId());
  const packages = new FirestorePackageService(db);
  const audit = new FirestoreAuditWriter(db);

  return db.runTransaction(async transaction => {
    const actorSnapshot = await transaction.get(db.collection("users").doc(actor.uid));
    if (!accountMatchesActor(accountFrom(actor.uid, actorSnapshot.data()), actor)) {
      throw new PermissionDeniedError();
    }
    const load = async (id: string) => {
      const assignment = await getCurrentAssignment(db, id, transaction);
      if (!assignment || assignment.team.dietitianId !== actor.uid) return null;
      const { client, data, lastActivityAt } = assignment;
      if (search && !normalizedName(client.full_name).includes(search)) return null;
      const shared = await onboardingSharingEnabled(db, id, transaction);
      const plans = shared ? await readOnboardingPlans(db, id, transaction) : [];
      const plan = latestOnboardingPlan(plans);
      const rawStatus: PlanStatus = !shared ? "unavailable" : plan ? latestPlanStatus(plan.doc.data()) : "no_plan";
      if (planFilter && rawStatus !== planFilter && !(planFilter === "published" && rawStatus === "locked")) {
        return null;
      }
      const records = await readOnboardingRecords(db, id, transaction, shared);
      const planStatus = rawStatus === "locked" && plan
        ? onboardingPlanStatus(plan.doc, records.publicationAfter) : rawStatus;
      if (planFilter && planStatus !== planFilter) return null;
      return { client, data, lastActivityAt, plan, plans, planStatus, shared, records };
    };

    const scanSize = 25;
    let position = after;
    const matches: NonNullable<Awaited<ReturnType<typeof load>>>[] = [];
    // Cursors anchor the last returned client ID so sparse filters and
    // reassignment cannot skip still-visible matches on the following page.
    while (matches.length <= limit) {
      const page = await transaction.get((position ? assignments.startAfter(position) : assignments).limit(scanSize));
      const rows = await Promise.all(page.docs.map(doc => load(doc.id)));
      for (const row of rows) if (row) matches.push(row);
      if (page.size < scanSize) break;
      position = page.docs.at(-1)!.id;
    }
    const page = matches.slice(0, limit);
    const summaries = await Promise.all(page.map(async entry => {
      const id = entry.client.id;
      const packageStatus = await packages.membershipStatusForDisplay(id, transaction);
      const { facts, intakeUpdatedAt, publicationAfter } = entry.records;
      const onboarding = onboardingProgressSummary(deriveClientOnboardingProgress({
        ...facts,
        registered: true,
        planStatuses: entry.plans.map(plan => onboardingPlanStatus(plan, publicationAfter)),
        shared: entry.shared,
      }));
      return { entry, row: {
        id, full_name: entry.client.full_name, email: entry.client.email,
        package_status: packageStatus, plan_status: entry.planStatus,
        // A count only, from the plans already read for the status; no plan
        // content. Null when the client does not share nutrition records.
        plan_count: entry.shared ? entry.plans.length : null,
        intake_status: facts.intakeStatus, onboarding,
        last_activity_at: latestDate(
          entry.lastActivityAt, entry.data.assigned_at, entry.data.updated_at,
          entry.plan?.updatedAt, new Date(intakeUpdatedAt),
        ),
      } };
    }));

    for (const { entry, row } of summaries) {
      if (!entry.shared) continue;
      const clientId = entry.client.id;
      const details = { actor, action: "health.read", outcome: "succeeded", correlationId, dietitianId: actor.uid } as const;
      audit.appendInTransaction(transaction, {
        ...details, ...healthAuditTarget({ clientId, category: "diet-plans" }),
        recordIds: entry.plan ? [entry.plan.doc.id] : [],
      });
      if (row.intake_status !== null) {
        audit.appendInTransaction(transaction, {
          ...details, ...healthAuditTarget({ clientId, category: "intakes", recordId: clientId }),
        });
      }
    }

    const clients = summaries.map(({ row }) => row);
    return { clients, next_cursor: matches.length > limit ? clients.at(-1)!.id : null };
  });
}

/**
 * The plan whose status the Clients list shows: the most recently updated,
 * created or published one (ties keep the query's document-ID order).
 * Shared with the dietitian dashboard summary so both count the same plan.
 */
export function latestOnboardingPlan<T extends { get(field: string): unknown }>(plans: readonly T[]) {
  return plans.map(doc => ({
    doc,
    updatedAt: latestDate(doc.get("updated_at"), doc.get("created_at"), doc.get("published_at")),
  })).sort((left, right) => (right.updatedAt ?? "").localeCompare(left.updatedAt ?? ""))[0];
}

function parseQuery(query: Record<string, unknown>) {
  const { search, plan_status, limit } = query;
  if (Object.keys(query).some(key => !["search", "plan_status", "limit", "after"].includes(key)) ||
      (search !== undefined && (typeof search !== "string" || search.length > 120))) {
    throw new AccountInputError("Use a client name of up to 120 characters and supported list filters.");
  }
  if (plan_status !== undefined && !isPlanFilter(plan_status)) {
    throw new AccountInputError("Invalid plan status filter.");
  }
  if (limit !== undefined && (typeof limit !== "string" || !/^(?:[1-9]|[1-4][0-9]|50)$/.test(limit))) {
    throw new AccountInputError("Choose a page size between 1 and 50.");
  }
  return {
    search: typeof search === "string" ? normalizedName(search) : "",
    planFilter: plan_status,
    limit: limit === undefined ? 50 : Number(limit),
  };
}

function normalizedName(value: string) {
  return value.normalize("NFKC").toLowerCase().trim().replace(/\s+/g, " ");
}

function isPlanFilter(value: unknown): value is PlanFilter {
  return planFilters.some(status => status === value);
}

function latestDate(...values: unknown[]): string | null {
  const latest = Math.max(...values.map(storedTimeMillis).filter(Number.isFinite));
  return Number.isFinite(latest) ? new Date(latest).toISOString() : null;
}
