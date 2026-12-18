import { Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AuditWriter } from "./audit";
import {
  PrivacyPreferences,
  PrivacyPreferencesRepository,
  PrivacyPreferencesUpdate,
  SharingChangeContext,
  SharingChoices,
  defaultSharingChoices,
  sharingChoices,
  sharingFields,
} from "./privacy_preferences_repository";

const excludedMemberField = "meal_adherence_excluded_member_ids";
const memberIdPattern = /^[A-Za-z0-9_-]{1,128}$/;

export class FirestorePrivacyPreferencesRepository
  implements PrivacyPreferencesRepository
{
  constructor(
    private readonly firestore: Firestore,
    private readonly audit?: Pick<AuditWriter, "appendInTransaction">,
  ) {}

  async getForClient(clientId: string, transaction?: Transaction): Promise<PrivacyPreferences> {
    const reference = this.firestore.collection("privacy_preferences").doc(clientId);
    const snapshot = transaction ? await transaction.get(reference) : await reference.get();
    return fromData(snapshot.data());
  }

  /**
   * Saves only choices whose value changes. With a context, each changed
   * choice gets one `privacy.updated` audit event in the same transaction, so
   * the change and its audit entry are stored together or not at all.
   */
  async updateSharing(
    clientId: string,
    changes: Partial<SharingChoices>,
    context?: SharingChangeContext,
  ): Promise<PrivacyPreferences> {
    return this.updatePreferences(clientId, { choices: changes }, context);
  }

  async updatePreferences(
    clientId: string,
    update: PrivacyPreferencesUpdate,
    context?: SharingChangeContext,
  ): Promise<PrivacyPreferences> {
    const reference = this.firestore.collection("privacy_preferences").doc(clientId);
    return this.firestore.runTransaction(async (transaction) => {
      const current = fromData((await transaction.get(reference)).data());
      const choices = update.choices ?? {};
      const changed = sharingChoices.filter(choice =>
        choices[choice] !== undefined && choices[choice] !== current[choice]);
      const nextExcluded = update.mealAdherenceExcludedMemberIds === undefined
        ? current.mealAdherenceExcludedMemberIds
        : normalizeExcludedMemberIds(update.mealAdherenceExcludedMemberIds);
      const exclusionsChanged = !sameMemberIds(current.mealAdherenceExcludedMemberIds, nextExcluded);
      if (changed.length === 0 && !exclusionsChanged) return current;
      // With an audit writer, every change must say who made it; refuse before writing.
      if (this.audit && (!context?.actor?.uid || !context.correlationId)) {
        throw new Error("A privacy preference change requires its audit context.");
      }
      const updatedAt = Timestamp.now();
      const fields: Record<string, boolean | string[] | Timestamp> = { updated_at: updatedAt };
      for (const choice of changed) fields[sharingFields[choice]] = choices[choice]!;
      if (exclusionsChanged) fields[excludedMemberField] = [...nextExcluded];
      transaction.set(reference, fields, { merge: true });
      if (context && this.audit) {
        for (const choice of changed) {
          // The target names the choice; the status is its new value. No other data.
          this.audit.appendInTransaction(transaction, {
            actor: context.actor, action: "privacy.updated", outcome: "succeeded",
            targetType: "account", targetId: `${clientId}/privacy/${sharingFields[choice]}`,
            clientId, status: choices[choice] ? "enabled" : "disabled",
            correlationId: context.correlationId,
          });
        }
        if (exclusionsChanged) {
          this.audit.appendInTransaction(transaction, {
            actor: context.actor, action: "privacy.updated", outcome: "succeeded",
            targetType: "account", targetId: `${clientId}/privacy/${excludedMemberField}`,
            clientId, status: nextExcluded.length ? "restricted" : "unrestricted",
            correlationId: context.correlationId,
          });
        }
      }
      const saved = { ...current };
      for (const choice of changed) saved[choice] = choices[choice]!;
      return { ...saved, mealAdherenceExcludedMemberIds: nextExcluded,
        updatedAt: updatedAt.toDate().toISOString() };
    });
  }
}

function normalizeExcludedMemberIds(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return [...new Set(value.filter((id): id is string =>
    typeof id === "string" && memberIdPattern.test(id)))];
}

function sameMemberIds(left: readonly string[], right: readonly string[]): boolean {
  if (left.length !== right.length) return false;
  const rightSet = new Set(right);
  return left.every(id => rightSet.has(id));
}

function fromData(data: Record<string, unknown> | undefined): PrivacyPreferences {
  const choices = { ...defaultSharingChoices };
  for (const choice of sharingChoices) {
    choices[choice] = data?.[sharingFields[choice]] === true;
  }
  const updatedAt = data?.updated_at;
  return {
    ...choices,
    mealAdherenceExcludedMemberIds: normalizeExcludedMemberIds(data?.[excludedMemberField]),
    updatedAt: updatedAt instanceof Timestamp
      ? updatedAt.toDate().toISOString()
      : null,
  };
}
