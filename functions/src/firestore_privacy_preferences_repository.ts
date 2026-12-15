import { Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AuditWriter } from "./audit";
import {
  PrivacyPreferences,
  PrivacyPreferencesRepository,
  SharingChangeContext,
  SharingChoices,
  defaultSharingChoices,
  sharingChoices,
  sharingFields,
} from "./privacy_preferences_repository";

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
    const reference = this.firestore.collection("privacy_preferences").doc(clientId);
    return this.firestore.runTransaction(async (transaction) => {
      const current = fromData((await transaction.get(reference)).data());
      const changed = sharingChoices.filter(choice =>
        changes[choice] !== undefined && changes[choice] !== current[choice]);
      if (changed.length === 0) return current;
      // With an audit writer, every change must say who made it; refuse before writing.
      if (this.audit && (!context?.actor?.uid || !context.correlationId)) {
        throw new Error("A privacy preference change requires its audit context.");
      }
      const updatedAt = Timestamp.now();
      const update: Record<string, boolean | Timestamp> = { updated_at: updatedAt };
      for (const choice of changed) update[sharingFields[choice]] = changes[choice]!;
      transaction.set(reference, update, { merge: true });
      if (context && this.audit) {
        for (const choice of changed) {
          // The target names the choice; the status is its new value. No other data.
          this.audit.appendInTransaction(transaction, {
            actor: context.actor, action: "privacy.updated", outcome: "succeeded",
            targetType: "account", targetId: `${clientId}/privacy/${sharingFields[choice]}`,
            clientId, status: changes[choice] ? "enabled" : "disabled",
            correlationId: context.correlationId,
          });
        }
      }
      const saved = { ...current };
      for (const choice of changed) saved[choice] = changes[choice]!;
      return { ...saved, updatedAt: updatedAt.toDate().toISOString() };
    });
  }
}

function fromData(data: Record<string, unknown> | undefined): PrivacyPreferences {
  const choices = { ...defaultSharingChoices };
  for (const choice of sharingChoices) {
    choices[choice] = data?.[sharingFields[choice]] === true;
  }
  const updatedAt = data?.updated_at;
  return {
    ...choices,
    updatedAt: updatedAt instanceof Timestamp
      ? updatedAt.toDate().toISOString()
      : null,
  };
}
