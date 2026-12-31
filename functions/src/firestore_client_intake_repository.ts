import {
  DocumentData,
  DocumentSnapshot,
  FieldValue,
  Firestore,
  Timestamp,
  Transaction,
} from "firebase-admin/firestore";

import { AuditWriter, FirestoreAuditWriter } from "./audit";
import { getCurrentAssignment, legacyProfileDetails } from "./account_service";
import { prepareBmiCheckIn } from "./client_bmi_check_ins";
import {
  ageRequiresGuardian, hasLegacyIntakeDetails, intakeAge, IntakeAnswerError, IntakeAnswers,
  parseIntakeAnswers, validateIntakeSubmission, IntakeField,
} from "./client_intake_answers";
import { intakeFields as intakeAnswerFields } from "./client_intake_answers";
import { AuthenticatedUser } from "./domain";
import { FirestorePrivateRecordsStore } from "./firestore_private_records_store";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { FirestorePackageService, hasVerifiedPackage } from "./package_membership_service";
import { hasValidPrivacyAcceptance } from "./privacy_policy_acceptance";
import { completedWeightPeriod, weightReminderPreferences } from "./weight_reminders";
import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";

import {
  ClientIntakeError,
  ClientIntakeField,
  ClientIntakeRecord,
  ClientIntakeRepository,
  ClientIntakeReviewAction,
  ClientIntakeReviewContext,
  ClientIntakeReviewUpdate,
  ClientIntakeSection,
  IntakeDraftWrite,
  IntakeSubmission,
  IntakeVersionIndex,
  IntakeWorkspace,
  intakeReviewOperationId,
  submittedIntakeStatus,
  recordedIntakeStatus,
} from "./client_intake_service";

const reservedKeys = new Set([
  "answers",
  "client_id",
  "allergies",
  "food_allergies",
  "medical_conditions",
  "health_conditions",
  "health_information",
  "goals",
  "training_preferences",
  "restrictions",
  "dietary_restrictions",
  "responses",
  "submitted_at",
  "updated_at",
  "status",
  "review_action",
  "review_note",
  "review_updated_at",
  "reviewed_by_id",
  "version",
  "review_revision",
]);

const basicProfileKeys = new Set(["full_name", "age", "date_of_birth", "contact_email", "contact_phone"]);

export class FirestoreClientIntakeRepository implements ClientIntakeRepository {
  constructor(
    private readonly firestore: Firestore,
    private readonly audit: Pick<AuditWriter, "appendInTransaction" | "appendWithEvent"> =
      new FirestoreAuditWriter(firestore),
    private readonly reads: Pick<FirestorePrivateRecordsStore, "readResource"> =
      new FirestorePrivateRecordsStore(firestore, new FirestorePrivacyPreferencesRepository(firestore), audit),
    private readonly membership: Pick<FirestorePackageService, "membershipStatusForDisplay"> =
      new FirestorePackageService(firestore),
  ) {}

  getForAssignedDietitian(
    clientId: string,
    dietitianId: string,
    context?: ClientIntakeReviewContext,
  ): Promise<ClientIntakeRecord> {
    return this.readFor(context?.actor ?? { uid: dietitianId, role: "dietitian" }, clientId, context?.correlationId);
  }

  getForOwner(actor: AuthenticatedUser, correlationId: string) {
    return this.readFor(actor, actor.uid, correlationId);
  }

  getSubmittedIntake(actor: AuthenticatedUser, clientId: string, correlationId: string, version?: number) {
    return this.readFor(actor, clientId, correlationId, version);
  }

  listSubmittedVersions(
    actor: AuthenticatedUser, clientId: string, correlationId: string, before?: number,
  ): Promise<IntakeVersionIndex> {
    return this.reads.readResource(actor, { clientId, category: "intakes" }, async transaction => {
      if (actor.role === "client") await this.currentAcceptance(transaction, clientId);
      const intake = this.firestore.doc(`client_intakes/${clientId}`);
      const limit = 20;
      const versions = intake.collection("versions")
        .select("client_id", "version", "submitted_at", "status")
        .orderBy("version", "desc");
      const [[head], snapshots] = await Promise.all([
        transaction.getAll(intake, { fieldMask: ["client_id", "version", "submitted_at", "status"] }),
        transaction.get((before === undefined ? versions : versions.startAfter(before)).limit(limit + 1)),
      ]);
      const indexed = new Map<number, string | null>();
      for (const snapshot of snapshots.docs) {
        const data = snapshot.data();
        if (data.client_id !== clientId || !readableIntakeStatus(clientId, data) ||
            !Number.isSafeInteger(data.version) || data.version < 1 || snapshot.id !== String(data.version)) {
          throw invalidIntake();
        }
        indexed.set(data.version, dateValue(data.submitted_at));
      }
      // A legacy intake may be the only stored record before the first revision.
      if (head?.exists && readableIntakeStatus(clientId, head.data())) {
        const owner = head.get("client_id");
        const version = head.get("version") ?? 1;
        if ((owner !== undefined && owner !== clientId) || !Number.isSafeInteger(version) || version < 1) {
          throw invalidIntake();
        }
        if (!indexed.has(version) && (before === undefined || version < before)) {
          indexed.set(version, dateValue(head.get("submitted_at")));
        }
      }
      const ordered = [...indexed].sort(([left], [right]) => right - left);
      const page = ordered.slice(0, limit).map(([version, submittedAt]) => ({ version, submittedAt }));
      return {
        data: { versions: page, nextBefore: ordered.length > limit ? page.at(-1)!.version : null },
        recordIds: page.map(item => String(item.version)),
      };
    }, correlationId);
  }

  getWorkspace(actor: AuthenticatedUser, correlationId: string): Promise<IntakeWorkspace> {
    return this.reads.readResource(actor, {
      clientId: actor.uid, category: "intakes", recordId: "draft", ownerOnly: true,
    }, async transaction => {
      const { workspace } = await this.loadWorkspace(transaction, actor);
      return { data: workspace };
    }, correlationId);
  }

  saveDraft(actor: AuthenticatedUser, input: IntakeDraftWrite, correlationId: string): Promise<IntakeWorkspace> {
    return this.reads.readResource(actor, {
      clientId: actor.uid, category: "intakes", recordId: "draft", ownerOnly: true,
    }, async transaction => {
      const { workspace, draft, acceptance, profile, legacy } = await this.loadWorkspace(transaction, actor);
      const healthOnly = !hasLegacyIntakeDetails(input.answers);
      if (healthOnly && !workspace.profileReady) throw profileIncomplete();
      // A response can be lost after the transaction commits. Return the
      // saved answers only when they match the very next draft revision.
      if (draft.exists && workspace.version === input.expectedVersion &&
          workspace.draftRevision === input.expectedDraftRevision + 1 &&
          isDeepStrictEqual(workspace.answers, input.answers)) {
        return { data: workspace };
      }
      requireCurrentWorkspace(workspace, input);
      const guardianConfirmed = healthOnly ? workspace.guardianConfirmed
        : this.confirmGuardian(transaction, actor, acceptance, input, correlationId, profile.get("date_of_birth"));
      if (healthOnly && Object.keys(legacy).length) transaction.update(profile.ref, legacy);
      const revision = workspace.draftRevision + 1;
      transaction.set(draft.ref, {
        client_id: actor.uid,
        revision,
        answers: input.answers,
        updated_at: FieldValue.serverTimestamp(),
      });
      return { data: {
        ...workspace, answers: input.answers, draftRevision: revision, guardianConfirmed,
      } };
    }, correlationId);
  }

  submit(actor: AuthenticatedUser, input: IntakeSubmission, correlationId: string): Promise<IntakeWorkspace> {
    return this.reads.readResource(actor, {
      clientId: actor.uid, category: "intakes", recordId: "submitted", ownerOnly: true,
    }, async transaction => {
      const { workspace, intake, draft, acceptance, profile, legacy, membership } = await this.loadWorkspace(transaction, actor);
      const healthOnly = !hasLegacyIntakeDetails(input.answers);
      const operationId = createHash("sha256").update(input.requestId).digest("hex");
      const receiptRef = intake.ref.collection("submissions").doc(operationId);
      const receipt = await transaction.get(receiptRef);
      const fingerprint = createHash("sha256").update(JSON.stringify([
        input.expectedVersion, input.expectedDraftRevision, input.guardianConfirmed, input.answers,
      ])).digest("hex");
      if (receipt.exists) {
        if (receipt.get("fingerprint") !== fingerprint) {
          throw new ClientIntakeError(409, "This request ID was used for different intake answers.");
        }
        return { data: workspace };
      }

      requireCurrentWorkspace(workspace, input);
      if (!hasVerifiedPackage(membership)) {
        throw new ClientIntakeError(409, "Your package payment must be verified before you submit your health intake.");
      }
      if (healthOnly && !workspace.profileReady) throw profileIncomplete();
      const now = Timestamp.now();
      let bmi: number;
      try {
        bmi = validateIntakeSubmission(input.answers, now.toDate(), healthOnly);
      } catch (error) {
        if (error instanceof IntakeAnswerError) throw new ClientIntakeError(400, error.message);
        throw error;
      }
      const versions = intake.ref.collection("versions");
      const reminderRef = weightReminderPreferences(this.firestore, actor.uid);
      const [previous, assignment, reminderPreferences, saveCheckIn] = await Promise.all([
        workspace.version === 0 ? null : transaction.get(versions.doc(String(workspace.version))),
        getCurrentAssignment(this.firestore, actor.uid, transaction),
        transaction.get(reminderRef),
        prepareBmiCheckIn(this.firestore, transaction, actor.uid, now),
      ]);
      const guardianConfirmed = healthOnly ? workspace.guardianConfirmed
        : this.confirmGuardian(transaction, actor, acceptance, input, correlationId, profile.get("date_of_birth"));
      if (healthOnly && Object.keys(legacy).length) transaction.update(profile.ref, legacy);
      const version = workspace.version + 1;
      const submitted = submittedData(actor.uid, input.answers, version, bmi, now);
      // Keep intake answers that are not mapped into a structured
      // projection (personal details, choices, lifestyle questions) on the
      // submitted document so they appear in the intake record sections.
      for (const key of Object.keys(intakeAnswerFields) as IntakeField[]) {
        if (input.answers[key] !== undefined && !(key in submitted)) {
          submitted[key] = input.answers[key];
        }
      }
      // Preserve records written before immutable version documents existed.
      if (previous && !previous.exists) {
        transaction.create(previous.ref, {
          ...intake.data(),
          client_id: actor.uid,
          version: workspace.version,
        });
      }
      transaction.create(versions.doc(String(version)), submitted);
      transaction.set(intake.ref, submitted);
      if (saveCheckIn) {
        saveCheckIn({
          intake_version: version,
          height_cm: submitted.health_information.height_cm,
          weight_kg: submitted.health_information.weight_kg,
          bmi,
        });
      }
      const period = completedWeightPeriod(reminderPreferences.get("weight_reminder_schedule"), now);
      if (period) transaction.update(reminderRef, { weight_reminder_completed_period: period });
      if (draft.exists) transaction.delete(draft.ref);
      transaction.create(receiptRef, { version, fingerprint });
      const action = workspace.version === 0 ? "intake.submitted" : "intake.revised";
      this.audit.appendWithEvent(transaction, {
        actor, action, targetType: "intake", targetId: actor.uid, clientId: actor.uid,
        ...(assignment ? { dietitianId: assignment.team.dietitianId } : {}),
        version, status: "submitted", outcome: "succeeded", correlationId, operationId,
      }, action);
      return { data: {
        ...workspace, answers: input.answers, version, draftRevision: 0,
        latest: parseIntake(actor.uid, submitted), guardianConfirmed,
      } };
    }, correlationId);
  }

  private async loadWorkspace(transaction: Transaction, actor: AuthenticatedUser) {
    const acceptance = await this.currentAcceptance(transaction, actor.uid);
    const intakeRef = this.firestore.doc(`client_intakes/${actor.uid}`);
    const [intake, draft, membership, profile] = await Promise.all([
      transaction.get(intakeRef),
      transaction.get(intakeRef.collection("private").doc("draft")),
      this.membership.membershipStatusForDisplay(actor.uid, transaction, true),
      transaction.get(this.firestore.doc(`users/${actor.uid}`)),
    ]);
    if ((draft.exists && draft.get("client_id") !== actor.uid) ||
        (intake.get("client_id") !== undefined && intake.get("client_id") !== actor.uid)) {
      throw invalidIntake();
    }
    const latest = !intake.exists || intake.get("status") === "draft"
      ? null : parseIntake(actor.uid, intake.data());
    const revision = draft.exists ? draft.get("revision") : 0;
    if (!Number.isSafeInteger(revision) || revision < 0 || (draft.exists && draft.get("answers") === undefined)) {
      throw invalidIntake();
    }
    const savedAnswers = draft.exists ? draft.get("answers") : intake.get("answers");
    const displayName = actor.displayName?.trim();
    const email = actor.email?.trim();
    const legacy = legacyProfileDetails(profile.data() ?? {}, draft.get("answers"), intake.get("answers"));
    const birthDate = profile.get("date_of_birth") ?? legacy.date_of_birth;
    const guardianConfirmed = acceptance.get("guardian_consent_confirmed") === true;
    let clientAge: number | undefined;
    if (typeof birthDate === "string") {
      try {
        clientAge = intakeAge(birthDate, new Date());
      } catch (error) {
        if (!(error instanceof IntakeAnswerError)) throw error;
      }
    }
    const workspace: IntakeWorkspace = {
      clientId: actor.uid,
      latest,
      version: latest?.version ?? 0,
      draftRevision: revision,
      answers: savedAnswers === undefined
        ? {
          ...(displayName && displayName !== email ? { full_name: displayName.slice(0, 160) } : {}),
        }
        : parseSavedAnswers(savedAnswers),
      membershipActive: membership === "active",
      paymentVerified: hasVerifiedPackage(membership),
      clientAge,
      guardianConfirmed,
      profileReady: clientAge !== undefined && (clientAge >= 18 || guardianConfirmed),
    };
    return { workspace, intake, draft, acceptance, profile, legacy, membership };
  }

  private async currentAcceptance(transaction: Transaction, uid: string) {
    const acceptance = await transaction.get(this.firestore.doc(`privacy_acceptances/${uid}`));
    if (!hasValidPrivacyAcceptance(acceptance.data())) {
      throw new ClientIntakeError(403, "A current privacy acceptance is required to open intake.");
    }
    return acceptance;
  }

  private confirmGuardian(
    transaction: Transaction,
    actor: AuthenticatedUser,
    acceptance: DocumentSnapshot,
    input: IntakeDraftWrite,
    correlationId: string,
    profileBirthDate: unknown,
  ): boolean {
    const existing = acceptance.get("guardian_consent_confirmed") === true;
    let minor: boolean;
    try {
      const now = new Date();
      minor = ageRequiresGuardian(input.answers, now) ||
        (typeof profileBirthDate === "string" && intakeAge(profileBirthDate, now) < 18);
    } catch (error) {
      if (error instanceof IntakeAnswerError) throw new ClientIntakeError(400, error.message);
      throw error;
    }
    if (!minor || existing) return existing;
    if (!input.guardianConfirmed) {
      throw new ClientIntakeError(400, "Confirm permission from a parent or guardian before saving.");
    }
    transaction.update(acceptance.ref, {
      guardian_consent_confirmed: true,
      guardian_consent_confirmed_at: FieldValue.serverTimestamp(),
    });
    this.audit.appendInTransaction(transaction, {
      actor, action: "privacy.accepted", targetType: "account", targetId: actor.uid,
      clientId: actor.uid, status: "guardian_confirmed", outcome: "succeeded", correlationId,
    });
    return true;
  }

  private readFor(actor: AuthenticatedUser, clientId: string, correlationId?: string, version?: number) {
    return this.reads.readResource(actor, {
      clientId, category: "intakes", recordId: "submitted", version,
    }, async transaction => {
      if (actor.role === "client") await this.currentAcceptance(transaction, clientId);
      const reference = this.firestore.doc(`client_intakes/${clientId}`);
      let intake = await transaction.get(version === undefined
        ? reference : reference.collection("versions").doc(String(version)));
      if (version !== undefined && !intake.exists) {
        // Intakes created before version snapshots have only a current document.
        intake = await transaction.get(reference);
        if (intake.get("answers") !== undefined || (intake.get("version") ?? 1) !== version) {
          throw new ClientIntakeError(404, "Client intake version not found.");
        }
      }
      if (!intake.exists) {
        throw new ClientIntakeError(404, "Client intake form not found.");
      }
      if (!readableIntakeStatus(clientId, intake.data())) {
        throw new ClientIntakeError(404, "No submitted intake form exists.");
      }
      if (version !== undefined && (intake.get("version") ?? 1) !== version) throw invalidIntake();
      return { data: parseIntake(clientId, intake.data()) };
    }, correlationId);
  }

  updateReviewForAssignedDietitian(
    clientId: string,
    dietitianId: string,
    review: ClientIntakeReviewUpdate,
    context: ClientIntakeReviewContext,
  ): Promise<ClientIntakeRecord> {
    return this.reads.readResource(context.actor, { clientId, category: "intakes", recordId: "submitted" }, async transaction => {
      const assignmentReference = this.firestore
        .collection("client_assignments")
        .doc(clientId);
      const intakeReference = this.firestore
        .collection("client_intakes")
        .doc(clientId);
      const [assignment, intake] = await Promise.all([
        transaction.get(assignmentReference),
        transaction.get(intakeReference),
      ]);
      requireAssignment(assignment, dietitianId);
      if (!intake.exists) {
        throw new ClientIntakeError(404, "Client intake form not found.");
      }
      const version = intake.get("version") ?? 1;
      const currentRevision = intake.get("review_revision") ?? 0;
      if (!Number.isSafeInteger(version) || version < 1 || !Number.isSafeInteger(currentRevision) || currentRevision < 0) {
        throw new ClientIntakeError(503, "Intake version metadata needs attention.");
      }
      const needsVersion = intake.get("answers") !== undefined;
      if (needsVersion && review.expectedVersion === undefined) {
        throw new ClientIntakeError(400, "Supply the version of the submitted intake being reviewed.");
      }
      if (review.expectedVersion !== undefined && review.expectedVersion !== version) {
        throw new ClientIntakeError(409, "The intake version changed. Reload before reviewing.");
      }
      if (recordedIntakeStatus(clientId, intake.data()) === null) {
        throw new ClientIntakeError(400, "Only submitted intake versions can be reviewed.");
      }
      const sameReview = intake.get("review_action") === review.action &&
        (intake.get("review_note") ?? null) === review.note && intake.get("reviewed_by_id") === dietitianId;
      const expectedRevision = review.expectedReviewRevision;
      if (sameReview && (expectedRevision === undefined || expectedRevision === currentRevision ||
          expectedRevision + 1 === currentRevision)) {
        return { data: parseIntake(clientId, intake.data()) };
      }
      if (expectedRevision !== undefined && expectedRevision !== currentRevision) {
        throw new ClientIntakeError(409, "This intake was reviewed elsewhere. Reload before reviewing.");
      }
      const revision = currentRevision + 1;
      const updatedAt = Timestamp.now();
      transaction.update(intakeReference, {
        status: review.status,
        review_action: review.action,
        review_note: review.note ?? FieldValue.delete(),
        review_updated_at: updatedAt,
        reviewed_by_id: dietitianId,
        review_revision: revision,
      });
      transaction.create(this.firestore.collection("intake_review_history").doc(`${clientId}_v${version}_r${revision}`), {
        client_id: clientId, version, revision, reviewed_by_id: dietitianId, action: review.action,
        status: review.status, note: review.note, reviewed_at: updatedAt,
      });
      const auditInput = {
        actor: context.actor,
        action: review.action === "reviewed"
          ? "intake.reviewed" as const
          : "intake.information_requested" as const,
        targetType: "intake" as const,
        targetId: clientId,
        clientId,
        dietitianId,
        status: review.status,
        outcome: "succeeded" as const,
        correlationId: context.correlationId,
        version,
        operationId: intakeReviewOperationId(clientId, version, revision),
      };
      if (review.action === "reviewed") this.audit.appendInTransaction(transaction, auditInput);
      else this.audit.appendWithEvent(transaction, auditInput, "intake.information_requested");
      return { data: parseIntake(clientId, {
        ...intake.data(),
        status: review.status,
        review_action: review.action,
        review_note: review.note,
        review_updated_at: updatedAt,
        reviewed_by_id: dietitianId,
        review_revision: revision,
      }) };
    }, context.correlationId);
  }
}

function requireCurrentWorkspace(workspace: IntakeWorkspace, input: IntakeDraftWrite): void {
  if (workspace.version !== input.expectedVersion || workspace.draftRevision !== input.expectedDraftRevision) {
    throw new ClientIntakeError(409, "Your intake changed. Reload the saved form before trying again.");
  }
}

function profileIncomplete() {
  return new ClientIntakeError(400, "Complete your date of birth and any required guardian consent first.");
}

function submittedData(
  clientId: string, answers: IntakeAnswers, version: number, bmi: number, now: Timestamp,
): DocumentData {
  return {
    client_id: clientId,
    answers,
    version,
    status: "submitted",
    submitted_at: now,
    updated_at: now,
    health_information: {
      ...(answers.age ? { age: Number(answers.age) } : {}),
      ...(answers.date_of_birth ? { date_of_birth: answers.date_of_birth } : {}),
      height_cm: Number(answers.height_cm),
      weight_kg: Number(answers.weight_kg),
      ...(answers.waist_cm ? { waist_cm: Number(answers.waist_cm) } : {}),
      ...(answers.hip_cm ? { hip_cm: Number(answers.hip_cm) } : {}),
      ...(answers.chest_cm ? { chest_cm: Number(answers.chest_cm) } : {}),
      BMI: bmi,
    },
    allergies: reportedItems(answers.allergies!),
    medical_conditions: reportedItems(answers.medical_history!),
    goals: answers.fitness_goals === undefined ? {} : { fitness_goals: answers.fitness_goals },
    training_preferences: Object.fromEntries(
      (["training_location", "gym_name", "training_experience", "workout_days", "session_duration", "workout_plan"] as const)
        .flatMap(key => answers[key] ? [[key, answers[key]]] : []),
    ),
    restrictions: { dietary_restrictions: answers.dietary_restrictions },
    responses: {
      ...(answers.full_name ? { full_name: answers.full_name } : {}),
      ...(answers.contact_email ? { contact_email: answers.contact_email } : {}),
      ...(answers.contact_phone ? { contact_phone: answers.contact_phone } : {}),
      ...(answers.food_preferences ? { food_preferences: answers.food_preferences } : {}),
    },
  };
}

function reportedItems(answer: string): string[] {
  return answer.toLowerCase() === "none" ? [] : [answer];
}

function requireAssignment(
  assignment: DocumentSnapshot,
  dietitianId: string,
): void {
  if (!assignment.exists || assignment.get("active") !== true ||
      assignment.get("dietitian_id") !== dietitianId) {
    throw new ClientIntakeError(
      403,
      "This client is not currently assigned to you.",
    );
  }
}

export function parseIntake(
  clientId: string,
  data: DocumentData | undefined,
): ClientIntakeRecord {
  const status = readableIntakeStatus(clientId, data);
  if (data === undefined || status === null) throw invalidIntake();

  const sections: ClientIntakeSection[] = [];
  addSection(sections, "Health information", data.health_information);
  addSection(sections, "Goals", data.goals);
  addSection(sections, "Training preferences", data.training_preferences);
  addSection(
    sections,
    "Restrictions",
    data.restrictions ?? data.dietary_restrictions,
  );
  addSection(sections, "Additional information", data.responses);

  const remaining: DocumentData = {};
  for (const [key, value] of Object.entries(data)) {
    if (!reservedKeys.has(key)) remaining[key] = value;
  }
  addSection(sections, "Other intake information", remaining);

  return {
    version: Number.isSafeInteger(data.version) && data.version > 0 ? data.version : 1,
    reviewRevision: Number.isSafeInteger(data.review_revision) && data.review_revision >= 0 ? data.review_revision : 0,
    clientId,
    allergies: stringList(data.allergies ?? data.food_allergies),
    medicalConditions: stringList(
      data.medical_conditions ?? data.health_conditions,
    ),
    sections,
    submittedAt: dateValue(data.submitted_at),
    updatedAt: dateValue(data.updated_at),
    status,
    review: {
      action: reviewAction(data.review_action),
      note: optionalText(data.review_note),
      updatedAt: dateValue(data.review_updated_at),
    },
  };
}

export function readableIntakeStatus(clientId: string, data: DocumentData | undefined) {
  if (!data || (data.client_id !== undefined && data.client_id !== clientId)) return null;
  const recorded = recordedIntakeStatus(clientId, data);
  if (recorded !== null) return recorded;
  // Older clinical records can still be read without implying a dated onboarding submission.
  if (data.answers === undefined && data.submitted_at == null &&
      (data.status === "submitted" || data.status === "reviewed" || data.status === "information_requested")) {
    return submittedIntakeStatus(data.status, data.review_action);
  }
  return null;
}

function reviewAction(value: unknown): ClientIntakeReviewAction | null {
  return value === "reviewed" || value === "missing_information" ||
      value === "clarification_requested"
    ? value
    : null;
}

function optionalText(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== "string") throw invalidIntake();
  return value.trim() || null;
}

function addSection(
  sections: ClientIntakeSection[],
  title: string,
  value: unknown,
): void {
  const fields = intakeFields(title, value);
  if (fields.length > 0) sections.push({ title, fields });
}

function intakeFields(defaultLabel: string, value: unknown): ClientIntakeField[] {
  if (value === null || value === undefined) return [];
  if (isPlainObject(value)) {
    return Object.entries(value).flatMap(([key, entry]) => {
      if (basicProfileKeys.has(key)) return [];
      const formatted = displayValue(entry);
      return formatted === null
        ? []
        : [{ label: displayLabel(key), value: formatted }];
    });
  }
  const formatted = displayValue(value);
  return formatted === null
    ? []
    : [{ label: defaultLabel, value: formatted }];
}

function displayValue(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (typeof value === "string") return value.trim() || null;
  if (typeof value === "number" || typeof value === "boolean") {
    return String(value);
  }
  if (Array.isArray(value)) {
    const values = value
      .map(displayValue)
      .filter((entry): entry is string => entry !== null);
    return values.length === 0 ? null : values.join(", ");
  }
  if (isPlainObject(value)) {
    const values = Object.entries(value).flatMap(([key, entry]) => {
      const formatted = displayValue(entry);
      return formatted === null ? [] : [`${displayLabel(key)}: ${formatted}`];
    });
    return values.length === 0 ? null : values.join("; ");
  }
  throw invalidIntake();
}

function stringList(value: unknown): string[] {
  if (value === null || value === undefined) return [];
  const values = Array.isArray(value) ? value : [value];
  return values.flatMap(entry => {
    if (typeof entry !== "string") throw invalidIntake();
    const trimmed = entry.trim();
    return trimmed ? [trimmed] : [];
  });
}

function dateValue(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (typeof value === "string" && !Number.isNaN(Date.parse(value))) {
    return new Date(value).toISOString();
  }
  throw invalidIntake();
}

function displayLabel(key: string): string {
  const words = key
    .replace(/([a-z0-9])([A-Z])/g, "$1 $2")
    .replace(/[_-]+/g, " ")
    .trim();
  if (!words) throw invalidIntake();
  return words[0]!.toUpperCase() + words.slice(1);
}

function isPlainObject(value: unknown): value is DocumentData {
  return typeof value === "object" && value !== null &&
    !Array.isArray(value) && !(value instanceof Timestamp);
}

function invalidIntake(): ClientIntakeError {
  return new ClientIntakeError(
    503,
    "The saved client intake form needs attention.",
  );
}

function parseSavedAnswers(value: unknown) {
  try {
    return parseIntakeAnswers(value);
  } catch (error) {
    if (error instanceof IntakeAnswerError) throw invalidIntake();
    throw error;
  }
}
