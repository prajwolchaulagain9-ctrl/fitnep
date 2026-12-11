import { createHash } from "node:crypto";
import {
  IntakeAnswerError,
  IntakeAnswers,
  isObject,
  parseIntakeAnswers,
  validateIntakeMeasurements,
} from "./client_intake_answers";
import { AuthenticatedUser } from "./domain";
import { storedTimeMillis } from "./nepal_time";

export const clientIntakeReviewActions = [
  "reviewed",
  "missing_information",
  "clarification_requested",
] as const;

export type ClientIntakeReviewAction =
  (typeof clientIntakeReviewActions)[number];
export type ClientIntakeStatus =
  "submitted" | "reviewed" | "information_requested";

export function intakeReviewOperationId(clientId: string, version: number, revision: number): string {
  return createHash("sha256").update(`${clientId}:${version}:${revision}`).digest("hex");
}

export function submittedIntakeStatus(status: unknown, reviewAction: unknown): ClientIntakeStatus {
  if (status === "reviewed" || status === "information_requested") return status;
  if (reviewAction === "reviewed") return "reviewed";
  if (reviewAction === "missing_information" || reviewAction === "clarification_requested") {
    return "information_requested";
  }
  return "submitted";
}

export function recordedIntakeStatus(
  clientId: string, data: Record<string, unknown> | undefined,
): ClientIntakeStatus | null {
  if (!data || (data.client_id !== undefined && data.client_id !== clientId)) return null;
  const submittedAt = storedTimeMillis(data.submitted_at);
  if (!Number.isFinite(submittedAt) || submittedAt > Date.now()) return null;
  const { status, version } = data;
  if (version !== undefined && (typeof version !== "number" || !Number.isSafeInteger(version) || version < 1)) {
    return null;
  }
  if (status === "submitted" || status === "reviewed" || status === "information_requested" || status === undefined) {
    return submittedIntakeStatus(status, data.review_action);
  }
  return null;
}

export function intakeIsComplete(status: ClientIntakeStatus | null | undefined): boolean {
  return status === "submitted" || status === "reviewed";
}

export interface ClientIntakeReview {
  action: ClientIntakeReviewAction | null;
  note: string | null;
  updatedAt: string | null;
}

export interface ClientIntakeReviewUpdate {
  expectedVersion?: number;
  expectedReviewRevision?: number;
  action: ClientIntakeReviewAction;
  note: string | null;
  status: ClientIntakeStatus;
}

export interface ClientIntakeReviewContext {
  actor: AuthenticatedUser;
  correlationId: string;
}

export interface ClientIntakeField {
  label: string;
  value: string;
}

export interface ClientIntakeSection {
  title: string;
  fields: ClientIntakeField[];
}

export interface ClientIntakeRecord {
  version?: number;
  reviewRevision?: number;
  clientId: string;
  allergies: string[];
  medicalConditions: string[];
  sections: ClientIntakeSection[];
  submittedAt: string | null;
  updatedAt: string | null;
  status: ClientIntakeStatus;
  review: ClientIntakeReview;
}

export interface IntakeWorkspace {
  clientId: string;
  answers: IntakeAnswers;
  draftRevision: number;
  version: number;
  latest: ClientIntakeRecord | null;
  membershipActive: boolean;
  paymentVerified?: boolean;
  clientAge?: number;
  guardianConfirmed: boolean;
  profileReady: boolean;
}

export interface IntakeVersionIndex {
  versions: { version: number; submittedAt: string | null }[];
  nextBefore: number | null;
}

export interface IntakeDraftWrite {
  answers: IntakeAnswers;
  expectedVersion: number;
  expectedDraftRevision: number;
  guardianConfirmed: boolean;
}

export interface IntakeSubmission extends IntakeDraftWrite {
  requestId: string;
}

export interface ClientIntakeRepository {
  getForAssignedDietitian(
    clientId: string,
    dietitianId: string,
    context?: ClientIntakeReviewContext,
  ): Promise<ClientIntakeRecord>;
  getForOwner?(actor: AuthenticatedUser, correlationId: string): Promise<ClientIntakeRecord>;
  getWorkspace?(actor: AuthenticatedUser, correlationId: string): Promise<IntakeWorkspace>;
  saveDraft?(actor: AuthenticatedUser, input: IntakeDraftWrite, correlationId: string): Promise<IntakeWorkspace>;
  submit?(actor: AuthenticatedUser, input: IntakeSubmission, correlationId: string): Promise<IntakeWorkspace>;
  getSubmittedIntake?(
    actor: AuthenticatedUser, clientId: string, correlationId: string, version?: number,
  ): Promise<ClientIntakeRecord>;
  listSubmittedVersions?(
    actor: AuthenticatedUser, clientId: string, correlationId: string, before?: number,
  ): Promise<IntakeVersionIndex>;
  updateReviewForAssignedDietitian(
    clientId: string,
    dietitianId: string,
    review: ClientIntakeReviewUpdate,
    context: ClientIntakeReviewContext,
  ): Promise<ClientIntakeRecord>;
}

export class ClientIntakeError extends Error {
  constructor(
    readonly statusCode: 400 | 403 | 404 | 409 | 503,
    message: string,
  ) {
    super(message);
    this.name = "ClientIntakeError";
  }
}

export class ClientIntakeService {
  constructor(private readonly repository: ClientIntakeRepository) {}

  async getAssignedClientIntake(
    actor: AuthenticatedUser,
    clientIdInput: unknown,
    correlationId = "intake-read",
  ): Promise<ClientIntakeRecord> {
    if (actor.role !== "dietitian") {
      throw new ClientIntakeError(
        403,
        "Dietitian access is required to view client intake forms.",
      );
    }
    const clientId = requiredIdentifier(clientIdInput);
    return this.repository.getForAssignedDietitian(clientId, actor.uid, { actor, correlationId });
  }

  async getOwnIntake(actor: AuthenticatedUser, correlationId: string) {
    requireVerifiedClient(actor);
    if (!this.repository.getForOwner) throw new ClientIntakeError(503, "Intake storage is unavailable.");
    return this.repository.getForOwner(actor, correlationId);
  }

  async getOwnWorkspace(actor: AuthenticatedUser, correlationId: string): Promise<IntakeWorkspace> {
    requireVerifiedClient(actor);
    if (!this.repository.getWorkspace) {
      throw new ClientIntakeError(503, "Intake storage is unavailable.");
    }
    return this.repository.getWorkspace(actor, correlationId);
  }

  async saveOwnDraft(actor: AuthenticatedUser, input: unknown, correlationId: string): Promise<IntakeWorkspace> {
    requireVerifiedClient(actor);
    if (!this.repository.saveDraft) {
      throw new ClientIntakeError(503, "Intake storage is unavailable.");
    }
    const draft = parseDraftWrite(input, actor.uid);
    validateAnswers(() => validateIntakeMeasurements(draft.answers));
    return this.repository.saveDraft(actor, draft, correlationId);
  }

  async submitOwnIntake(actor: AuthenticatedUser, input: unknown, correlationId: string): Promise<IntakeWorkspace> {
    requireVerifiedClient(actor);
    if (!this.repository.submit) {
      throw new ClientIntakeError(503, "Intake storage is unavailable.");
    }
    if (!isObject(input)) throw new ClientIntakeError(400, "Supply an intake submission.");
    const { request_id: requestId, ...fields } = input;
    if (typeof requestId !== "string" || !/^[A-Za-z0-9_-]{16,128}$/.test(requestId)) {
      throw new ClientIntakeError(400, "A valid intake request ID is required.");
    }
    return this.repository.submit(actor, {
      ...parseDraftWrite(fields, actor.uid),
      requestId,
    }, correlationId);
  }

  async getSubmittedIntake(
    actor: AuthenticatedUser, clientIdInput: unknown, correlationId: string, versionInput?: unknown,
  ): Promise<ClientIntakeRecord> {
    if (actor.role === "client") requireVerifiedClient(actor);
    if (!this.repository.getSubmittedIntake) {
      throw new ClientIntakeError(503, "Intake storage is unavailable.");
    }
    const clientId = requiredIdentifier(clientIdInput);
    return this.repository.getSubmittedIntake(actor, clientId, correlationId, optionalVersion(versionInput));
  }

  async listSubmittedVersions(
    actor: AuthenticatedUser, clientIdInput: unknown, correlationId: string, beforeInput?: unknown,
  ): Promise<IntakeVersionIndex> {
    if (actor.role === "client") requireVerifiedClient(actor);
    if (!this.repository.listSubmittedVersions) throw new ClientIntakeError(503, "Intake storage is unavailable.");
    return this.repository.listSubmittedVersions(
      actor, requiredIdentifier(clientIdInput), correlationId, optionalVersion(beforeInput),
    );
  }

  async updateAssignedClientIntakeReview(
    actor: AuthenticatedUser,
    clientIdInput: unknown,
    input: unknown,
    correlationId: string,
  ): Promise<ClientIntakeRecord> {
    if (actor.role !== "dietitian") {
      throw new ClientIntakeError(
        403,
        "Dietitian access is required to review client intake forms.",
      );
    }
    const clientId = requiredIdentifier(clientIdInput);
    const review = reviewUpdate(input);
    return this.repository.updateReviewForAssignedDietitian(
      clientId,
      actor.uid,
      review,
      { actor, correlationId },
    );
  }
}

function reviewUpdate(value: unknown): ClientIntakeReviewUpdate {
  if (!isObject(value) ||
      Object.keys(value).some(key => !["action", "note", "expected_version", "expected_review_revision"].includes(key)) ||
      (value.expected_version !== undefined && (!Number.isSafeInteger(value.expected_version) || (value.expected_version as number) < 1)) ||
      (value.expected_review_revision !== undefined && (value.expected_version === undefined ||
        !Number.isSafeInteger(value.expected_review_revision) || (value.expected_review_revision as number) < 0)) ||
      typeof value.action !== "string" ||
      !clientIntakeReviewActions.includes(value.action as ClientIntakeReviewAction)) {
    throw new ClientIntakeError(400, "A valid intake review action is required.");
  }
  const action = value.action as ClientIntakeReviewAction;
  const revision = {
    expectedVersion: value.expected_version as number | undefined,
    expectedReviewRevision: value.expected_review_revision as number | undefined,
  };
  if (action === "reviewed") {
    if (value.note !== undefined && value.note !== null && value.note !== "") {
      throw new ClientIntakeError(
        400,
        "A note is only used when requesting information.",
      );
    }
    return { action, note: null, status: "reviewed", ...revision };
  }
  if (typeof value.note !== "string" ||
      !value.note.trim() || value.note.trim().length > 1000) {
    throw new ClientIntakeError(
      400,
      "Describe the missing or unclear information in 1000 characters or less.",
    );
  }
  return {
    action,
    note: value.note.trim(),
    status: "information_requested",
    ...revision,
  };
}

function requiredIdentifier(value: unknown): string {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new ClientIntakeError(400, "Client id is invalid.");
  }
  return value;
}

function optionalVersion(value: unknown): number | undefined {
  if (value === undefined) return undefined;
  if (typeof value !== "string" || !/^[1-9]\d*$/.test(value) ||
      !Number.isSafeInteger(Number(value))) {
    throw new ClientIntakeError(400, "A valid intake version is required.");
  }
  return Number(value);
}

function requireVerifiedClient(actor: AuthenticatedUser): void {
  if (actor.role !== "client" || actor.emailVerified !== true) {
    throw new ClientIntakeError(403, "A verified client account is required.");
  }
}

function parseDraftWrite(value: unknown, uid: string): IntakeDraftWrite {
  const fields = [
    "answers", "expected_client_id", "expected_version", "expected_draft_revision",
    "guardian_consent_confirmed",
  ];
  if (!isObject(value) || Object.keys(value).some(key => !fields.includes(key)) ||
      typeof value.expected_client_id !== "string" ||
      !isRevision(value.expected_version) || !isRevision(value.expected_draft_revision) ||
      typeof value.guardian_consent_confirmed !== "boolean") {
    throw new ClientIntakeError(400, "Supply the current intake version, draft revision and form answers.");
  }
  if (value.expected_client_id !== uid) {
    throw new ClientIntakeError(403, "The signed-in account changed. Reopen the intake form.");
  }
  return {
    answers: validateAnswers(() => parseIntakeAnswers(value.answers)),
    expectedVersion: value.expected_version,
    expectedDraftRevision: value.expected_draft_revision,
    guardianConfirmed: value.guardian_consent_confirmed,
  };
}

function validateAnswers<T>(validate: () => T): T {
  try {
    return validate();
  } catch (error) {
    if (error instanceof IntakeAnswerError) throw new ClientIntakeError(400, error.message);
    throw error;
  }
}

function isRevision(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}
