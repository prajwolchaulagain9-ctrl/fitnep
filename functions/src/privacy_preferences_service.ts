import { randomUUID } from "node:crypto";

import { AuthenticatedUser } from "./domain";
import { requirePermission } from "./authorization_policy";
import {
  PrivacyPreferences,
  PrivacyPreferencesRepository,
  SharingChoices,
  sharingChoices,
  sharingFields,
  supportChatConsentField,
  supportChatConsentVersion,
} from "./privacy_preferences_repository";

export class PrivacyPreferencesAuthorizationError extends Error {
  constructor() {
    super("Only the client can manage their privacy preferences.");
    this.name = "PrivacyPreferencesAuthorizationError";
  }
}

export class InvalidPrivacyPreferencesError extends Error {
  constructor() {
    super("Supply supported sharing choices as booleans, or meal adherence member exclusions as a list of member IDs.");
    this.name = "InvalidPrivacyPreferencesError";
  }
}

const excludedMemberKey = "meal_adherence_excluded_member_ids";
const memberIdPattern = /^[A-Za-z0-9_-]{1,128}$/;

export class PrivacyPreferencesService {
  constructor(private readonly repository: PrivacyPreferencesRepository) {}

  getForUser(user: AuthenticatedUser): Promise<PrivacyPreferences> {
    requireClient(user);
    return this.repository.getForClient(user.uid);
  }

  updateSharing(
    user: AuthenticatedUser,
    body: unknown,
    correlationId: string = randomUUID(),
  ): Promise<PrivacyPreferences> {
    requireClient(user);
    if (typeof body !== "object" || body === null || Array.isArray(body)) {
      throw new InvalidPrivacyPreferencesError();
    }
    const submitted = Object.entries(body);
    if (submitted.length === 0) throw new InvalidPrivacyPreferencesError();

    const changes: Partial<SharingChoices> = {};
    let excludedMemberIds: string[] | undefined;
    let acceptsConsent = false;
    for (const [key, value] of submitted) {
      if (key === excludedMemberKey) {
        if (!Array.isArray(value) || value.length > 50 ||
            !value.every(item => typeof item === "string" && memberIdPattern.test(item))) {
          throw new InvalidPrivacyPreferencesError();
        }
        excludedMemberIds = [...new Set(value as string[])];
        continue;
      }
      if (key === supportChatConsentField) {
        // Only the wording in force can be agreed to, and only while turning sharing on or keeping it on.
        if (value !== supportChatConsentVersion || (body as Record<string, unknown>).share_support_chat !== true) {
          throw new InvalidPrivacyPreferencesError();
        }
        acceptsConsent = true;
        continue;
      }
      const choice = sharingChoices.find((choice) => sharingFields[choice] === key);
      if (choice === undefined || typeof value !== "boolean") {
        throw new InvalidPrivacyPreferencesError();
      }
      changes[choice] = value;
    }
    if (Object.keys(changes).length === 0 && excludedMemberIds === undefined) {
      throw new InvalidPrivacyPreferencesError();
    }
    return this.repository.updatePreferences(user.uid, {
      ...(Object.keys(changes).length ? { choices: changes } : {}),
      ...(excludedMemberIds === undefined ? {} : { mealAdherenceExcludedMemberIds: excludedMemberIds }),
      ...(acceptsConsent ? { supportChatConsentVersion } : {}),
    }, { actor: user, correlationId });
  }
}

function requireClient(user: AuthenticatedUser): void {
  requirePermission(user.role, "manage_own_privacy");
}
