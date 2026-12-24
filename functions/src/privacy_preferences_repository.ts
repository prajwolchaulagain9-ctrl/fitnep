import { AuthenticatedUser } from "./domain";

/**
 * Each choice is independent: none implies another. `shareSupportChat` covers
 * Support Chat text communication only; meal photos keep `shareMealPhotos`.
 * Assigned support staff may read while it is on; the assigned dietitian also
 * needs the client's agreement to the current wording (`supportChatConsentVersion`).
 */
export const sharingFields = {
  shareNutritionRecords: "share_nutrition_records",
  shareMealAdherence: "share_meal_adherence",
  shareMealPhotos: "share_meal_photos",
  shareProgressPhotos: "share_progress_photos",
  shareActivityData: "share_activity_data",
  shareSupportChat: "share_support_chat",
} as const;

/**
 * The Support Chat consent wording in force. Version 2 (2026-12-24) tells the
 * client what the assigned dietitian sees when staff escalate a concern.
 * Consent saved without a version was given under the earlier wording, which
 * said dietitians do not read the chat, so it never opens dietitian access.
 */
export const supportChatConsentVersion = 2;
export const supportChatConsentField = "support_chat_consent_version";

/** Whether the client shares Support Chat under the current wording. */
export function acceptsDietitianEscalation(
  preferences: Pick<PrivacyPreferences, "shareSupportChat" | "supportChatConsentVersion">,
): boolean {
  return preferences.shareSupportChat && preferences.supportChatConsentVersion === supportChatConsentVersion;
}

export type SharingChoice = keyof typeof sharingFields;
export type SharingChoices = Record<SharingChoice, boolean>;
export const sharingChoices = Object.keys(sharingFields) as SharingChoice[];

export const defaultSharingChoices: Readonly<SharingChoices> = Object.freeze({
  shareNutritionRecords: false,
  shareMealAdherence: false,
  shareMealPhotos: false,
  shareProgressPhotos: false,
  shareActivityData: false,
  shareSupportChat: false,
});

export interface PrivacyPreferences extends SharingChoices {
  /** Care-team member IDs the client has excluded from meal adherence. */
  readonly mealAdherenceExcludedMemberIds: readonly string[];
  /** The Support Chat wording the client agreed to; null while sharing is off or was given before versions. */
  readonly supportChatConsentVersion?: number | null;
  updatedAt: string | null;
}

export interface PrivacyPreferencesUpdate {
  choices?: Partial<SharingChoices>;
  mealAdherenceExcludedMemberIds?: readonly string[];
  /** Set only when the client agrees to this wording while sharing Support Chat. */
  supportChatConsentVersion?: number;
}

/** Who changed the choices, for the `privacy.updated` audit events. */
export interface SharingChangeContext {
  actor: AuthenticatedUser;
  correlationId: string;
}

export interface PrivacyPreferencesRepository {
  getForClient(clientId: string): Promise<PrivacyPreferences>;

  updateSharing(
    clientId: string,
    changes: Partial<SharingChoices>,
    context?: SharingChangeContext,
  ): Promise<PrivacyPreferences>;

  updatePreferences(
    clientId: string,
    update: PrivacyPreferencesUpdate,
    context?: SharingChangeContext,
  ): Promise<PrivacyPreferences>;
}

export class PrivacyPreferencesStorageNotConfiguredError extends Error {
  constructor() {
    super("Privacy preferences storage is not configured.");
    this.name = "PrivacyPreferencesStorageNotConfiguredError";
  }
}

export class UnconfiguredPrivacyPreferencesRepository
  implements PrivacyPreferencesRepository
{
  private unavailable(): never {
    throw new PrivacyPreferencesStorageNotConfiguredError();
  }

  async getForClient(): Promise<PrivacyPreferences> {
    return this.unavailable();
  }

  async updateSharing(): Promise<PrivacyPreferences> {
    return this.unavailable();
  }

  async updatePreferences(): Promise<PrivacyPreferences> {
    return this.unavailable();
  }
}
