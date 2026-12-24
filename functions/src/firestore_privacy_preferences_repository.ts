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
  supportChatConsentField,
} from "./privacy_preferences_repository";
import { prepareEscalationClosure } from "./support_chat_escalation_state";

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
   *
   * Turning Support Chat sharing off also forgets the wording agreed to and
   * closes any open escalation in the same transaction. Turning it on closes
   * one left open by an earlier withdrawal, so old access never returns; the
   * new wording counts only when the client agrees to it in this change.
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
      const chatChanged = changed.includes("shareSupportChat");
      const consentVersion = !(choices.shareSupportChat ?? current.shareSupportChat) ? null
        : update.supportChatConsentVersion ?? (chatChanged ? null : current.supportChatConsentVersion ?? null);
      const consentChanged = consentVersion !== (current.supportChatConsentVersion ?? null);
      if (changed.length === 0 && !exclusionsChanged && !consentChanged) return current;
      // With an audit writer, every change must say who made it; refuse before writing.
      if (this.audit && (!context?.actor?.uid || !context.correlationId)) {
        throw new Error("A privacy preference change requires its audit context.");
      }
      const closeEscalation = chatChanged
        ? await prepareEscalationClosure(this.firestore, transaction, clientId) : null;
      const updatedAt = Timestamp.now();
      const fields: Record<string, boolean | number | null | string[] | Timestamp> = { updated_at: updatedAt };
      for (const choice of changed) fields[sharingFields[choice]] = choices[choice]!;
      if (exclusionsChanged) fields[excludedMemberField] = [...nextExcluded];
      if (consentChanged) fields[supportChatConsentField] = consentVersion;
      transaction.set(reference, fields, { merge: true });
      closeEscalation?.("consent_withdrawn", this.audit && context ? { writer: this.audit, ...context } : undefined);
      if (context && this.audit) {
        // Agreeing to new wording while sharing stays on is recorded like turning it on.
        const recorded = consentChanged && !chatChanged ? [...changed, "shareSupportChat" as const] : changed;
        for (const choice of recorded) {
          // The target names the choice; the status is its new value. No other data.
          this.audit.appendInTransaction(transaction, {
            actor: context.actor, action: "privacy.updated", outcome: "succeeded",
            targetType: "account", targetId: `${clientId}/privacy/${sharingFields[choice]}`,
            clientId, status: (choices[choice] ?? current[choice]) ? "enabled" : "disabled",
            ...(choice === "shareSupportChat" && consentVersion !== null ? { version: consentVersion } : {}),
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
      return { ...saved, mealAdherenceExcludedMemberIds: nextExcluded, supportChatConsentVersion: consentVersion,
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
    supportChatConsentVersion: choices.shareSupportChat && typeof data?.[supportChatConsentField] === "number"
      ? data[supportChatConsentField] : null,
    updatedAt: updatedAt instanceof Timestamp
      ? updatedAt.toDate().toISOString()
      : null,
  };
}
