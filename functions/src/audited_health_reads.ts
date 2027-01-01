import { Transaction } from "firebase-admin/firestore";

import { AuditEventInput, AuditWriter } from "./audit";
import { AuthenticatedUser } from "./domain";
import { PrivateRecordAccessService, PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { recordSharingChoices } from "./private_records";

/** Later producers use the same policy without exposing unfinished workflows. */
export const healthSharingChoices = {
  ...recordSharingChoices,
  "meal-photo-reviews": recordSharingChoices["meal-photos"],
  "meal-photo-feedback": recordSharingChoices["meal-photos"],
  "meal-adherence": "shareMealAdherence",
  "meal-adherence-summary": "shareMealAdherence",
  "diet-plans": "shareNutritionRecords",
  "weight-history": "shareNutritionRecords",
  "water-intake": "shareNutritionRecords",
  "water-target": "shareNutritionRecords",
  engagement: "shareNutritionRecords",
  // Always read with ownerOnly: activity sharing never opens it to the care team.
  "step-goal": "shareActivityData",
  "activity-days": "shareActivityData",
  "bmi-check-ins": "shareNutritionRecords",
  messages: "shareNutritionRecords",
  intakes: "shareNutritionRecords",
  // Support Chat has its own consent, independent of nutrition records.
  "support-chat": "shareSupportChat",
} as const;

/**
 * Categories restricted to currently assigned, active staff for care-team
 * reads. Owners can read their own photos and chats.
 */
export const staffOnlyHealthCategories: ReadonlySet<keyof typeof healthSharingChoices> =
  new Set(["meal-photos", "meal-photo-reviews", "support-chat"]);

/** These progress and activity categories are private even for admins assigned to the team. */
export const careTeamOnlyHealthCategories: ReadonlySet<keyof typeof healthSharingChoices> =
  new Set(["meal-adherence-summary", "weight-history", "activity-days", "activity-data"]);

export interface HealthReadTarget {
  clientId: string;
  category: keyof typeof healthSharingChoices;
  recordId?: string;
  ownerOnly?: boolean;
  version?: number;
}

export function healthAuditTarget(target: HealthReadTarget): Pick<AuditEventInput, "targetType" | "targetId" | "clientId" | "version"> {
  return {
    targetType: target.recordId === undefined ? "record_collection" : "health_record",
    targetId: [target.clientId, target.category, target.recordId].filter(value => value !== undefined).join("/"),
    clientId: target.clientId,
    ...(target.version === undefined ? {} : { version: target.version }),
  };
}

/** Assignment, consent, data and audit commit together before any response. */
export class AuditedHealthReadService {
  constructor(
    private readonly access: PrivateRecordAccessService,
    private readonly audit: Pick<AuditWriter, "appendInTransaction">,
  ) {}

  async read<T>(
    transaction: Transaction,
    actor: AuthenticatedUser,
    target: HealthReadTarget,
    correlationId: string,
    load: () => Promise<{ data: T; recordIds?: readonly string[] }>,
  ): Promise<T> {
    if (target.category === "meal-photo-reviews" && actor.role !== "staff") {
      throw new PrivateRecordAuthorizationError();
    }
    if (target.category === "weight-history" && actor.role !== "client" && actor.role !== "dietitian") {
      throw new PrivateRecordAuthorizationError();
    }
    if (actor.role === "admin" && careTeamOnlyHealthCategories.has(target.category)) {
      throw new PrivateRecordAuthorizationError();
    }
    const team = (target.category === "meal-adherence" ||
      (target.category === "meal-adherence-summary" && actor.role !== "client"))
      ? await this.access.assertCanReadMealAdherence(actor, target.clientId)
      : await this.access.assertCanRead(actor, target.clientId,
        healthSharingChoices[target.category], target.ownerOnly, staffOnlyHealthCategories.has(target.category));
    const { data, recordIds } = await load();
    this.audit.appendInTransaction(transaction, {
      actor, action: "health.read", outcome: "succeeded", correlationId,
      ...healthAuditTarget(target),
      ...(team ? { dietitianId: team.dietitianId } : {}),
      ...(recordIds === undefined ? {} : { recordIds }),
    });
    return data;
  }
}
