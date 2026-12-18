import { AuthenticatedUser } from "./domain";
import { PrivacyPreferencesRepository, SharingChoice } from "./privacy_preferences_repository";
import { hasPermission, PermissionDeniedError } from "./authorization_policy";

export interface CurrentAssignedTeam {
  dietitianId: string;
  teamMemberIds: readonly string[];
}

/** Only the active, current assignment grants access; history never does. */
export interface CurrentTeamAssignmentReader {
  getCurrentTeam(clientId: string): Promise<CurrentAssignedTeam | null>;
}

export function currentAssignedTeam(data: Record<string, unknown> | undefined): CurrentAssignedTeam | null {
  const validUid = (value: unknown): value is string => typeof value === "string" &&
    value.length > 0 && value.length <= 128 && !/[\u0000-\u0020\u007f]/.test(value);
  if (data?.active !== true || !validUid(data.dietitian_id)) return null;
  const members = data.team_member_ids === undefined ? (data.staff_ids ?? []) : data.team_member_ids;
  if (!Array.isArray(members) || !members.every(validUid)) return null;
  return { dietitianId: data.dietitian_id, teamMemberIds: [...new Set(members)] };
}

export class PrivateRecordAuthorizationError extends PermissionDeniedError {
  constructor(reason = "The account cannot access these records.", readonly disabledSharingChoice?: SharingChoice) {
    super(reason);
  }
}

export class PrivateRecordAccessService {
  constructor(
    private readonly assignments: CurrentTeamAssignmentReader,
    private readonly preferences: Pick<PrivacyPreferencesRepository, "getForClient">,
    private readonly acceptance: { hasCurrentAcceptance(clientId: string): Promise<boolean> },
  ) {}

  async assertCanRead(
    user: AuthenticatedUser,
    clientId: string,
    choice: SharingChoice,
    ownerOnly = false,
    staffOnly = false,
  ): Promise<CurrentAssignedTeam | null> {
    if (user.role === "client" && user.uid === clientId) return null;
    // Staff-only categories (routine meal photos): never the dietitian or admins, even on the team.
    if (user.role === "client" || ownerOnly || (staffOnly && user.role !== "staff") ||
        (choice === "shareProgressPhotos" && user.role !== "dietitian")) {
      throw new PrivateRecordAuthorizationError();
    }

    const team = await this.assignments.getCurrentTeam(clientId);
    const assigned = team && (user.role === "dietitian"
      ? team.dietitianId === user.uid
      : (user.role === "staff" || user.role === "admin") && team.teamMemberIds.includes(user.uid));
    if (!assigned || !(await this.acceptance.hasCurrentAcceptance(clientId))) {
      throw new PrivateRecordAuthorizationError();
    }

    const preference = await this.preferences.getForClient(clientId);
    if (!preference[choice]) {
      throw new PrivateRecordAuthorizationError("The client has not enabled sharing for this category.", choice);
    }
    if (choice === "shareMealAdherence" &&
        preference.mealAdherenceExcludedMemberIds.includes(user.uid)) {
      throw new PrivateRecordAuthorizationError(
        "The client has restricted meal adherence sharing for this care-team member.",
      );
    }
    return team;
  }

  /**
   * Meal adherence is private clinical workflow data. Only the assigned
   * dietitian or a current care-team member whose role permits client records
   * may read it, and only while the client has enabled meal adherence sharing
   * without excluding that member. The client owner is intentionally refused
   * on the dietitian-facing endpoint; clients read their own meals separately.
   */
  async assertCanReadMealAdherence(
    user: AuthenticatedUser,
    clientId: string,
  ): Promise<CurrentAssignedTeam> {
    if (user.role === "client" || !hasPermission(user.role, "view_client_records")) {
      throw new PrivateRecordAuthorizationError();
    }
    const team = await this.assignments.getCurrentTeam(clientId);
    const assigned = team && (user.role === "dietitian"
      ? team.dietitianId === user.uid
      : team.teamMemberIds.includes(user.uid));
    if (!assigned || !(await this.acceptance.hasCurrentAcceptance(clientId))) {
      throw new PrivateRecordAuthorizationError();
    }
    const preference = await this.preferences.getForClient(clientId);
    if (!preference.shareMealAdherence) {
      throw new PrivateRecordAuthorizationError(
        "The client has not enabled meal adherence sharing.",
        "shareMealAdherence",
      );
    }
    if (preference.mealAdherenceExcludedMemberIds.includes(user.uid)) {
      throw new PrivateRecordAuthorizationError(
        "The client has restricted meal adherence sharing for this care-team member.",
      );
    }
    return team;
  }

  async assertCanCollect(
    user: AuthenticatedUser,
    clientId: string,
    choice: SharingChoice,
  ): Promise<void> {
    if (user.role !== "client" || user.uid !== clientId ||
      !(await this.acceptance.hasCurrentAcceptance(clientId))) {
      throw new PrivateRecordAuthorizationError();
    }
    // Manually entered nutrition logs belong to the client even when private.
    if (choice === "shareNutritionRecords") return;
    if (!(await this.preferences.getForClient(clientId))[choice]) {
      throw new PrivateRecordAuthorizationError(undefined, choice);
    }
  }
}
