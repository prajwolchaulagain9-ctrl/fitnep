import { DocumentReference, DocumentSnapshot, FieldPath, FieldValue, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { createHash, randomUUID } from "node:crypto";
import { ClientIntakeError } from "./client_intake_service";
import { isScheduledMealDate, parseScheduledMealIdentity, requireClientScheduledMeal, ScheduledMealIdentity } from "./client_daily_meals";

import { AuditWriter, AuditUnavailableError, FirestoreAuditWriter } from "./audit";
import { AuditedHealthReadService, healthAuditTarget, HealthReadTarget, staffOnlyHealthCategories } from "./audited_health_reads";
import { AuthenticatedUser } from "./domain";
import { Account, accountFrom, AccountInputError, accountMatchesActor, assignmentIncludesActor, getCurrentAssignment } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { PrivateRecordAccessService, PrivateRecordAuthorizationError } from "./nutrition_record_access_service";
import { FirestorePrivacyAcceptanceStore } from "./privacy_policy_acceptance";
import { isPhotoMimeType, PhotoMimeType, PrivatePhotoStorage } from "./cloudinary_photo_storage";
import { isTransactionContention } from "./support_chat";
import { compareReviewPositions, parseReviewQueueQuery, reviewQueueCursor } from "./meal_photo_review_queue";
import { SupportChatPhotoMessageWriter } from "./support_chat_messages";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";
import {
  MealPhotoFeedback,
  MealPhotoReview,
  MealPhotoReviewQueue,
  PhotoUpload,
  PrivatePhoto,
  ActivityUploadClosedError,
  PrivateRecord,
  PrivateRecordsError,
  PrivateRecordsStore,
  RecordCategory,
  RecordDetails,
  ScheduledMealPhotoUpload,
  isPhotoCategory,
  isMealPhotoRating,
  parseMealPhotoFeedback,
  parseRecord,
  parseRecordId,
  photoContentType,
  photoContentTypes,
  recordSharingChoices,
} from "./private_records";

type KeyedPhotoUpload = PhotoUpload & Partial<Pick<ScheduledMealPhotoUpload, "meal">>;

type PendingPhoto = {
  client_id: string;
  category: RecordCategory;
  content_type: PhotoMimeType;
  recorded_at: Timestamp;
  meal?: ScheduledMealIdentity;
  request_fingerprint?: string;
};

export class FirestorePrivateRecordsStore implements PrivateRecordsStore {
  constructor(
    private readonly firestore: Firestore,
    private readonly preferences: FirestorePrivacyPreferencesRepository,
    private readonly audit: Pick<AuditWriter, "appendInTransaction"> = new FirestoreAuditWriter(firestore),
    private readonly photoStorage?: PrivatePhotoStorage,
  ) {}

  list(actor: AuthenticatedUser, clientId: string, category: RecordCategory, after?: string, correlationId?: string): Promise<PrivateRecord[]> {
    return this.auditedRead(actor, { clientId, category }, correlationId, async (transaction) => {
      const ordered = this.records(clientId, category).orderBy(FieldPath.documentId());
      const query = (after === undefined ? ordered : ordered.startAfter(after))
        .select("recorded_at", "details").limit(50);
      const result = await transaction.get(query);
      return { data: result.docs.map(doc => this.toRecord(doc, category)), recordIds: result.docs.map(doc => doc.id) };
    });
  }

  read(actor: AuthenticatedUser, clientId: string, category: RecordCategory, id: string, correlationId?: string): Promise<PrivateRecord> {
    return this.auditedRead(actor, { clientId, category, recordId: id }, correlationId, async (transaction) => {
      const record = await transaction.get(this.records(clientId, category).doc(id));
      if (!record.exists) throw new PrivateRecordsError(404, "Record not found.");
      return { data: this.toRecord(record, category) };
    });
  }

  readMealPhotoReview(actor: AuthenticatedUser, clientId: string, photoId: string,
    correlationId?: string): Promise<MealPhotoReview> {
    return this.auditedRead(actor, { clientId, category: "meal-photo-reviews", recordId: photoId },
      correlationId, async transaction => {
        const [photo] = await transaction.getAll(this.records(clientId, "meal-photos").doc(photoId),
          { fieldMask: ["recorded_at", "details"] });
        if (!photo?.exists) throw new PrivateRecordsError(404, "Meal photo not found.");
        const saved = await transaction.get(this.mealPhotoReview(clientId, photoId));
        const feedback = this.mealPhotoFeedback(saved);
        return { data: {
          ...this.toMealPhotoReview(clientId, photo, saved),
          ...(feedback ? { feedback } : {}),
        } };
      });
  }

  submitMealPhotoReview(actor: AuthenticatedUser, clientId: string, photoId: string,
    input: unknown, correlationId: string = randomUUID()): Promise<MealPhotoReview> {
    if (actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    const target = { clientId, category: "meal-photo-reviews", recordId: photoId } as const;
    return this.withCurrentActor(actor, async (transaction, account) => {
      const team = await this.access(transaction, actor)
        .assertCanRead(actor, clientId, recordSharingChoices["meal-photos"], false, true);
      const { rating, comment } = parseMealPhotoFeedback(input);
      const reference = this.mealPhotoReview(clientId, photoId);
      const [[photo], saved] = await Promise.all([
        transaction.getAll(this.records(clientId, "meal-photos").doc(photoId),
          { fieldMask: ["recorded_at", "details"] }),
        transaction.get(reference),
      ]);
      if (!photo?.exists) throw new PrivateRecordsError(404, "Meal photo not found.");
      const review = this.toMealPhotoReview(clientId, photo, saved);
      if (review.status === "reviewed") {
        const feedback = this.mealPhotoFeedback(saved);
        if (feedback?.rating === rating && feedback.comment === comment && saved.get("author_id") === actor.uid) {
          return { ...review, feedback };
        }
        throw new PrivateRecordsError(409, "This meal photo already has feedback.");
      }
      const reviewedAt = Timestamp.now();
      const feedback: MealPhotoFeedback = {
        rating, comment, author_name: account.full_name.trim() || "FitNep staff",
        reviewed_at: reviewedAt.toDate().toISOString(),
      };
      const eventKey = `meal-photo-feedback:${clientId}:${photoId}`;
      await new FirestoreNotificationRepository(this.firestore).createManyInTransaction(transaction, [{
        id: photoId, recipientId: clientId, type: "meal_photo_feedback", referenceId: photoId, eventKey,
        title: "Meal photo feedback", message: "Your care team left feedback on a meal photo.",
        createdAt: feedback.reviewed_at,
      }]);
      transaction.set(reference, {
        ...review, status: "reviewed", recorded_at: mealPhotoUploadTime(photo),
        ...feedback, reviewed_at: reviewedAt, author_id: actor.uid,
      });
      this.audit.appendInTransaction(transaction, {
        actor, action: "meal_photo.reviewed", outcome: "succeeded", correlationId,
        ...healthAuditTarget(target), ...(team ? { dietitianId: team.dietitianId } : {}),
      });
      return { ...review, status: "reviewed", feedback };
    });
  }

  listOwnMealPhotoFeedback(actor: AuthenticatedUser, clientId: string, input: Record<string, unknown>,
    correlationId?: string): Promise<MealPhotoReview[]> {
    if (actor.role !== "client" || actor.uid !== clientId) throw new PrivateRecordAuthorizationError();
    const { photo_id, date, ...extra } = input;
    if (Object.keys(extra).length !== 0 || (photo_id === undefined) === (date === undefined) ||
        (date !== undefined && !isScheduledMealDate(date)) ||
        (photo_id !== undefined && typeof photo_id !== "string")) {
      throw new PrivateRecordsError(400, "Choose one photo or a valid meal date.");
    }
    const photoId = photo_id === undefined ? undefined : parseRecordId(photo_id);
    return this.auditedRead(actor, {
      clientId, category: "meal-photo-feedback", ownerOnly: true, recordId: photoId,
    }, correlationId, async transaction => {
      const collection = this.mealPhotoReviews(clientId);
      const snapshots = photoId === undefined
        ? (await transaction.get(collection.where("meal.scheduled_date", "==", date))).docs
        : [await transaction.get(collection.doc(photoId))];
      const data = snapshots.flatMap(record => {
        const feedback = this.mealPhotoFeedback(record);
        if (!feedback) return [];
        const rawMeal = record.get("meal") as Record<string, unknown> | null;
        return [{
          client_id: clientId, photo_id: record.id, recorded_at: mealPhotoUploadTime(record).toDate().toISOString(),
          meal: rawMeal ? parseScheduledMealIdentity(rawMeal) : null,
          status: "reviewed" as const, feedback,
        }];
      }).sort((left, right) => right.feedback.reviewed_at.localeCompare(left.feedback.reviewed_at));
      return { data, recordIds: data.map(review => review.photo_id) };
    });
  }

  private mealPhotoFeedback(record: DocumentSnapshot): MealPhotoFeedback | undefined {
    const reviewedAt: unknown = record.get("reviewed_at");
    if (record.get("status") !== "reviewed" || reviewedAt === undefined) return undefined;
    const rating: unknown = record.get("rating");
    const comment: unknown = record.get("comment");
    const authorName: unknown = record.get("author_name");
    if (!isMealPhotoRating(rating) || typeof comment !== "string" || typeof authorName !== "string" ||
        !(reviewedAt instanceof Timestamp)) {
      throw new PrivateRecordsError(503, "Meal photo feedback is temporarily unavailable.");
    }
    return { rating, comment, author_name: authorName, reviewed_at: reviewedAt.toDate().toISOString() };
  }

  async listMealPhotoReviewQueue(actor: AuthenticatedUser, query: Record<string, unknown>,
    correlationId: string = randomUUID()): Promise<MealPhotoReviewQueue> {
    if (actor.role !== "staff") throw new PrivateRecordAuthorizationError();
    const filter = parseReviewQueueQuery(query);
    const pageSize = 25;
    return this.withCurrentActor(actor, async transaction => {
      const assignments = this.firestore.collection("client_assignments");
      const [current, legacy] = await Promise.all([
        transaction.get(assignments.where("team_member_ids", "array-contains", actor.uid).select()),
        transaction.get(assignments.where("staff_ids", "array-contains", actor.uid).select()),
      ]);
      const clientIds = [...new Set([...current.docs, ...legacy.docs].map(doc => doc.id))];
      const access = this.access(transaction, actor);
      const eligible = await Promise.all(clientIds.map(async id => {
        try {
          await access.assertCanRead(actor, id, recordSharingChoices["meal-photos"], false, true);
        } catch (error) {
          if (error instanceof PrivateRecordAuthorizationError) return null;
          throw error;
        }
        const client = await transaction.get(this.firestore.collection("users").doc(id));
        const name: unknown = client.get("full_name");
        return { id, name: (typeof name === "string" ? name.trim() : "") || "Client" };
      }));
      const clients = eligible.filter(client => client !== null)
        .sort((left, right) => left.name.localeCompare(right.name));
      const batches = await Promise.all(clients
        .filter(client => filter.clientId === undefined || client.id === filter.clientId)
        .map(async ({ id }) => {
          let photos = this.records(id, "meal-photos").orderBy("recorded_at").orderBy(FieldPath.documentId());
          if (filter.range) {
            photos = photos.where("recorded_at", ">=", filter.range.start).where("recorded_at", "<", filter.range.end);
          }
          if (filter.after) {
            const { time, photoId, clientId } = filter.after;
            // For equal timestamps and photo IDs, the client ID breaks ties across collections.
            photos = id > clientId ? photos.startAt(time, photoId) : photos.startAfter(time, photoId);
          }
          const rows = await transaction.get(photos.select("recorded_at", "details").limit(pageSize + 1));
          return rows.docs.map(photo => ({
            clientId: id, photoId: photo.id, time: mealPhotoUploadTime(photo), photo,
          }));
        }));
      const ordered = batches.flat().sort(compareReviewPositions);
      const page = ordered.slice(0, pageSize);
      const saved = page.length ? await transaction.getAll(
        ...page.map(({ clientId, photoId }) => this.mealPhotoReview(clientId, photoId)),
      ) : [];
      const reviews = page.map(({ clientId, photo }, index) => this.toMealPhotoReview(clientId, photo, saved[index]!))
        .filter(review => filter.status === undefined || filter.status === review.status);
      const reviewedIds = new Map<string, string[]>();
      for (const { client_id, photo_id } of reviews) {
        if (!reviewedIds.has(client_id)) reviewedIds.set(client_id, []);
        reviewedIds.get(client_id)!.push(photo_id);
      }
      for (const [clientId, recordIds] of reviewedIds) {
        this.audit.appendInTransaction(transaction, {
          actor, action: "health.read", outcome: "succeeded", correlationId, recordIds,
          ...healthAuditTarget({ clientId, category: "meal-photo-reviews" }),
        });
      }
      return { reviews, clients, next_cursor: ordered.length > pageSize ? reviewQueueCursor(page.at(-1)!) : null };
    });
  }

  private toMealPhotoReview(clientId: string, photo: DocumentSnapshot, saved: DocumentSnapshot): MealPhotoReview {
    const status: unknown = saved.exists ? saved.get("status") : "pending";
    if (status !== "pending" && status !== "reviewed") {
      throw new PrivateRecordsError(503, "Meal photo review is temporarily unavailable.");
    }
    const record = this.toRecord(photo, "meal-photos");
    return {
      client_id: clientId, photo_id: photo.id, recorded_at: record.recorded_at,
      meal: record.details.plan_id === undefined ? null : parseScheduledMealIdentity(record.details),
      status,
    };
  }

  collect(actor: AuthenticatedUser, clientId: string, category: RecordCategory, body: unknown,
    progressUpload?: PhotoUpload): Promise<PrivateRecord> {
    if (category === "activity-data") {
      // Closed here, not only in the route, so nothing can write a second kind of activity record.
      return Promise.reject(actor.role === "client" && actor.uid === clientId
        ? new ActivityUploadClosedError() : new PrivateRecordAuthorizationError());
    }
    return this.collectRecord(actor, clientId, category, body, category === "progress-photos" ? progressUpload : undefined);
  }

  collectScheduledMealPhoto(actor: AuthenticatedUser, clientId: string, body: unknown,
    upload: ScheduledMealPhotoUpload): Promise<PrivateRecord> {
    return this.collectRecord(actor, clientId, "meal-photos", body, upload);
  }

  private collectRecord(actor: AuthenticatedUser, clientId: string, category: RecordCategory, body: unknown,
    upload?: KeyedPhotoUpload): Promise<PrivateRecord> {
    if (this.photoStorage && isPhotoCategory(category)) {
      return this.collectStoredPhoto(this.photoStorage, actor, clientId, category, body, upload);
    }
    return this.firestore.runTransaction(async (transaction) => {
      // Reading consent and writing the entry in one transaction makes collection
      // and consent withdrawal serialize against the same Firestore document.
      const { record, meal, fingerprint } = await this.prepareRecord(transaction, actor, clientId, category, body, upload);
      const details = { ...record.details, ...meal };
      const records = this.records(clientId, category);
      const reference = upload ? records.doc(photoRecordId(clientId, category, upload.uploadId)) : records.doc();
      if (fingerprint) {
        const saved = await this.readPhotoReplay(transaction, reference, category, fingerprint);
        if (saved) return saved;
        const pending = await transaction.get(this.firestore.collection("private_photo_uploads").doc(reference.id));
        if (pending.exists) {
          requireMatchingUpload(pending, fingerprint);
          throw unavailablePhoto();
        }
        if (meal) await requireClientScheduledMeal(this.firestore, transaction, actor, clientId, meal);
      }
      const recordedAt = Timestamp.now();
      // Every new meal photo also becomes a Support Chat message, in this commit (B5).
      const chatMessage = category === "meal-photos"
        ? await this.photoMessages().prepare(transaction, clientId, reference.id) : null;
      transaction.create(reference, {
        ...record, details, recorded_at: recordedAt, ...(fingerprint ? { request_fingerprint: fingerprint } : {}),
      });
      if (category === "meal-photos") {
        this.createMealPhotoReview(transaction, clientId, reference.id, recordedAt, meal);
      }
      if (chatMessage) {
        this.photoMessages().write(transaction, chatMessage, {
          contentType: String(record.details.content_type), meal: meal ?? null, recordedAt, actor,
        });
      }
      return {
        id: reference.id, recorded_at: recordedAt.toDate().toISOString(), details,
      };
    }).catch(error => unavailableOnContention(error, category));
  }

  private async prepareRecord(transaction: Transaction, actor: AuthenticatedUser, clientId: string,
    category: RecordCategory, body: unknown, upload?: KeyedPhotoUpload) {
    await this.assertCurrentActor(transaction, actor);
    await this.access(transaction, actor).assertCanCollect(actor, clientId, recordSharingChoices[category]);
    const record = parseRecord(category, body);
    if (!upload) return { record, meal: undefined, fingerprint: undefined };

    const meal = upload.meal === undefined ? undefined : parseScheduledMealIdentity(upload.meal);
    if (!record.photo || record.details.content_type !== upload.contentType) {
      throw new PrivateRecordsError(400, "The file does not match its declared image type.");
    }
    const fingerprint = createHash("sha256").update(JSON.stringify(meal ?? null)).update(record.photo).digest("hex");
    return { record, meal, fingerprint };
  }

  private async readPhotoReplay(transaction: Transaction, reference: DocumentReference,
    category: RecordCategory, fingerprint: string): Promise<PrivateRecord | undefined> {
    const saved = await transaction.get(reference);
    if (!saved.exists) return undefined;
    requireMatchingUpload(saved, fingerprint);
    return this.toRecord(saved, category);
  }

  async readPhoto(actor: AuthenticatedUser, clientId: string, category: RecordCategory, id: string, correlationId?: string): Promise<PrivatePhoto> {
    if (!isPhotoCategory(category)) {
      throw new PrivateRecordsError(404, "Photo not found.");
    }
    const photo = await this.auditedRead<PrivatePhoto | { contentType: PhotoMimeType }>(
      actor, { clientId, category, recordId: id }, correlationId, async (transaction) => {
      const snapshot = await transaction.get(this.records(clientId, category).doc(id));
      if (snapshot.get("photo_storage") === "cloudinary") {
        const contentType: unknown = snapshot.get("details.content_type");
        if (!this.photoStorage || !isPhotoMimeType(contentType)) throw unavailablePhoto();
        return { data: { contentType } };
      }
      const bytes: unknown = snapshot.get("photo");
      const contentType = Buffer.isBuffer(bytes) ? photoContentType(bytes) : null;
      if (!Buffer.isBuffer(bytes) || !contentType) {
        throw new PrivateRecordsError(404, "Photo not found.");
      }
      return { data: { bytes, contentType } };
    });
    if ("bytes" in photo) return photo;
    // Fetch only after the existing consent, assignment and audit transaction.
    const bytes = await this.photoStorage!.read(id, photo.contentType);
    if (actor.uid !== clientId) {
      // Sharing or assignment may change while the private download is in flight.
      await this.withCurrentActor(actor, transaction =>
        this.access(transaction, actor).assertCanRead(actor, clientId, recordSharingChoices[category], false,
          staffOnlyHealthCategories.has(category)));
    }
    return { bytes, contentType: photo.contentType };
  }

  private async collectStoredPhoto(
    storage: PrivatePhotoStorage, actor: AuthenticatedUser, clientId: string,
    category: RecordCategory, body: unknown, upload?: KeyedPhotoUpload,
  ): Promise<PrivateRecord> {
    const pending = this.firestore.collection("private_photo_uploads");
    const ref = upload ? pending.doc(photoRecordId(clientId, category, upload.uploadId)) : pending.doc();
    const prepared = await this.firestore.runTransaction(async transaction => {
      const { record: photo, meal, fingerprint } = await this.prepareRecord(transaction, actor, clientId, category, body, upload);
      const contentType = photo.details.content_type;
      if (!photo.photo || !isPhotoMimeType(contentType)) throw unavailablePhoto();
      const retryAt = Timestamp.fromMillis(Date.now() + 5 * 60_000);
      if (fingerprint) {
        const saved = await this.readPhotoReplay(transaction, this.records(clientId, category).doc(ref.id), category, fingerprint);
        if (saved) return { saved };
        const prior = await transaction.get(ref);
        if (prior.exists) {
          requireMatchingUpload(prior, fingerprint);
          const nextRecovery = prior.get("retry_at");
          if (!(nextRecovery instanceof Timestamp) || nextRecovery.toMillis() <= Date.now()) {
            transaction.update(ref, { retry_at: retryAt });
          }
          return { reservation: prior.data() as PendingPhoto, bytes: photo.photo, retry: true };
        }
        if (meal) await requireClientScheduledMeal(this.firestore, transaction, actor, clientId, meal);
      }
      const reservation: PendingPhoto = {
        client_id: clientId, category, content_type: contentType, recorded_at: Timestamp.now(),
        ...(meal ? { meal } : {}),
        ...(fingerprint ? { request_fingerprint: fingerprint } : {}),
      };
      // The reservation is private and invisible to the record list until upload completes.
      transaction.create(ref, { ...reservation, retry_at: retryAt });
      return { reservation, bytes: photo.photo, retry: false };
    }).catch(error => unavailableOnContention(error, category));
    if (prepared.saved) return prepared.saved;
    const { reservation, bytes, retry } = prepared;
    try {
      const alreadyStored = retry && await storage.read(ref.id, reservation.content_type).then(() => true, () => false);
      if (!alreadyStored) {
        try {
          await storage.write(ref.id, bytes, reservation.content_type);
        } catch (error) {
          if (!upload) throw error;
          // The Cloudinary ID is stable and overwrite is disabled, even across concurrent calls.
          await storage.read(ref.id, reservation.content_type);
        }
      }
      return await this.finishPhotoUpload(ref, reservation, actor);
    } catch (error) {
      if (error instanceof PrivateRecordAuthorizationError ||
          error instanceof PrivateRecordsError && error.status === 409) throw error;
      // The host can finish a successfully uploaded photo after a crash or lost response.
      throw unavailablePhoto();
    }
  }

  async recoverPhotoUploads(): Promise<void> {
    const storage = this.photoStorage;
    if (!storage) return;
    const now = Date.now();
    const pending = await this.firestore.collection("private_photo_uploads")
      .where("retry_at", "<=", Timestamp.fromMillis(now)).orderBy("retry_at").limit(5).get();
    await Promise.all(pending.docs.map(async snapshot => {
      const data = snapshot.data();
      if (typeof data.client_id !== "string" || !isPhotoCategory(data.category) ||
          !isPhotoMimeType(data.content_type) || !(data.recorded_at instanceof Timestamp)) return;
      const reservation = data as PendingPhoto;
      try {
        await storage.read(snapshot.id, reservation.content_type);
        await this.finishPhotoUpload(snapshot.ref, reservation);
      } catch (error) {
        await this.firestore.runTransaction(async transaction => {
          const current = await transaction.get(snapshot.ref);
          if (!current.updateTime?.isEqual(snapshot.updateTime!)) return;
          if (error instanceof PrivateRecordsError && error.status === 404 &&
              now - reservation.recorded_at.toMillis() > 60 * 60_000) {
            // Stop polling an expired attempt while keeping the upload ID bound to its original payload.
            if (reservation.request_fingerprint) transaction.update(snapshot.ref, { retry_at: FieldValue.delete() });
            else transaction.delete(snapshot.ref);
          } else {
            transaction.update(snapshot.ref, { retry_at: Timestamp.fromMillis(now + 15 * 60_000) });
          }
        });
      }
    }));
  }

  /**
   * Creates the record of an uploaded photo (and, for meal photos, its Support
   * Chat message in the same commit). `actor` is the uploading client; recovery
   * has none.
   */
  private finishPhotoUpload(pending: DocumentReference, reservation: PendingPhoto,
    actor?: AuthenticatedUser): Promise<PrivateRecord> {
    const record = this.records(reservation.client_id, reservation.category).doc(pending.id);
    return this.firestore.runTransaction(async transaction => {
      const staged = await transaction.get(pending);
      const details = { content_type: reservation.content_type, ...reservation.meal };
      if (reservation.meal || reservation.category === "progress-photos") {
        const owner = { uid: reservation.client_id, role: "client" } as const;
        const account = await transaction.get(this.firestore.collection("users").doc(owner.uid));
        if (account.get("role") !== owner.role || account.get("account_status") !== "active") {
          throw new PrivateRecordAuthorizationError();
        }
        await this.access(transaction, owner).assertCanCollect(
          owner, owner.uid, recordSharingChoices[reservation.category]);
      }
      if (!staged.exists) {
        const saved = await transaction.get(record);
        if (!saved.exists) throw unavailablePhoto();
        if (reservation.request_fingerprint) requireMatchingUpload(saved, reservation.request_fingerprint);
        return this.toRecord(saved, reservation.category);
      }
      if (reservation.request_fingerprint) requireMatchingUpload(staged, reservation.request_fingerprint);
      const chatMessage = reservation.category === "meal-photos"
        ? await this.photoMessages().prepare(transaction, reservation.client_id, record.id) : null;
      transaction.create(record, {
        details,
        recorded_at: reservation.recorded_at,
        photo_storage: "cloudinary",
        ...(reservation.request_fingerprint ? { request_fingerprint: reservation.request_fingerprint } : {}),
      });
      transaction.delete(pending);
      if (reservation.category === "meal-photos") {
        this.createMealPhotoReview(transaction, reservation.client_id, record.id, reservation.recorded_at, reservation.meal);
      }
      if (chatMessage) {
        this.photoMessages().write(transaction, chatMessage, {
          contentType: reservation.content_type, meal: reservation.meal ?? null, recordedAt: reservation.recorded_at,
          actor: actor?.uid === reservation.client_id ? actor : undefined,
        });
      }
      return { id: record.id, details, recorded_at: reservation.recorded_at.toDate().toISOString() };
    });
  }

  private photoMessages() {
    return new SupportChatPhotoMessageWriter(this.firestore, this.audit);
  }

  private records(clientId: string, category: RecordCategory) {
    return this.firestore.collection("client_records").doc(clientId).collection(category);
  }

  private mealPhotoReview(clientId: string, photoId: string) {
    return this.mealPhotoReviews(clientId).doc(photoId);
  }

  private mealPhotoReviews(clientId: string) {
    return this.firestore.collection("client_records").doc(clientId).collection("meal-photo-reviews");
  }

  private createMealPhotoReview(transaction: Transaction, clientId: string, photoId: string,
    recordedAt: Timestamp, meal?: ScheduledMealIdentity): void {
    transaction.create(this.mealPhotoReview(clientId, photoId), {
      client_id: clientId, photo_id: photoId, recorded_at: recordedAt, meal: meal ?? null, status: "pending",
    });
  }

  readResource<T>(actor: AuthenticatedUser, target: HealthReadTarget,
    load: (transaction: Transaction) => Promise<{ data: T; recordIds?: readonly string[] }>, correlationId?: string): Promise<T> {
    return this.auditedRead(actor, target, correlationId, load);
  }

  private auditedRead<T>(actor: AuthenticatedUser, target: HealthReadTarget, correlationId: string | undefined,
    load: (transaction: Transaction) => Promise<{ data: T; recordIds?: readonly string[] }>): Promise<T> {
    return this.withCurrentActor(actor, transaction => new AuditedHealthReadService(this.access(transaction, actor), this.audit)
      .read(transaction, actor, target, correlationId ?? randomUUID(), () => load(transaction)));
  }

  private withCurrentActor<T>(actor: AuthenticatedUser, read: (transaction: Transaction, account: Account) => Promise<T>): Promise<T> {
    return this.firestore.runTransaction(async transaction => {
      const account = await this.assertCurrentActor(transaction, actor);
      return read(transaction, account);
    }).catch(error => {
      if (error instanceof PrivateRecordAuthorizationError || error instanceof PrivateRecordsError ||
        error instanceof AuditUnavailableError || error instanceof ClientIntakeError) throw error;
      if (error instanceof PermissionDeniedError) throw new PrivateRecordAuthorizationError(error.reason);
      throw new PrivateRecordsError(503, "Private record storage is temporarily unavailable.");
    });
  }

  private async assertCurrentActor(transaction: Transaction, actor: AuthenticatedUser) {
    const current = accountFrom(actor.uid,
      (await transaction.get(this.firestore.collection("users").doc(actor.uid))).data());
    if (!accountMatchesActor(current, actor)) throw new PrivateRecordAuthorizationError();
    return current;
  }

  private toRecord(snapshot: DocumentSnapshot, category: RecordCategory): PrivateRecord {
    const details = snapshot.get("details") as RecordDetails | undefined;
    const recordedAt = snapshot.get("recorded_at");
    if (!details || !(recordedAt instanceof Timestamp)) {
      throw new PrivateRecordsError(503, "Private record storage is temporarily unavailable.");
    }
    // Project the permitted fields even if a later producer stores extra metadata.
    let safeDetails: RecordDetails;
    if (isPhotoCategory(category)) {
      const contentType = details.content_type;
      if (typeof contentType !== "string" || !photoContentTypes.includes(contentType)) {
        throw new PrivateRecordsError(503, "Private record storage is temporarily unavailable.");
      }
      safeDetails = { content_type: contentType };
      if (category === "meal-photos" && details.plan_id !== undefined) {
        try {
          safeDetails = { ...safeDetails, ...parseScheduledMealIdentity(details) };
        } catch (error) {
          // Keep older photo records readable when their meal association is incomplete.
          if (!(error instanceof AccountInputError)) throw error;
        }
      }
    } else {
      safeDetails = parseRecord(category, details).details;
    }
    return { id: snapshot.id, recorded_at: recordedAt.toDate().toISOString(), details: safeDetails };
  }

  private access(transaction: Transaction, actor: AuthenticatedUser): PrivateRecordAccessService {
    return new PrivateRecordAccessService({
      getCurrentTeam: async (clientId) => {
        const assignment = await getCurrentAssignment(this.firestore, clientId, transaction);
        return assignment && assignmentIncludesActor(actor, assignment) ? assignment.team : null;
      },
    }, {
      getForClient: (clientId) => this.preferences.getForClient(clientId, transaction),
    }, {
      hasCurrentAcceptance: clientId => new FirestorePrivacyAcceptanceStore(this.firestore)
        .hasCurrentAcceptance(clientId, transaction),
    });
  }
}

function mealPhotoUploadTime(photo: DocumentSnapshot): Timestamp {
  const time: unknown = photo.get("recorded_at");
  if (!(time instanceof Timestamp)) {
    throw new PrivateRecordsError(503, "Meal photo upload time is temporarily unavailable.");
  }
  return time;
}

function unavailablePhoto() {
  return new PrivateRecordsError(503, "Photo storage is temporarily unavailable.");
}

/**
 * Every new meal photo updates its client's one conversation document, so
 * photos and texts sent together compete for it. Firestore already retries a
 * contended transaction; if that runs out nothing was saved, and the same
 * upload can be sent again. Any other failure passes through unchanged.
 */
function unavailableOnContention(error: unknown, category: RecordCategory): never {
  if (!isTransactionContention(error)) throw error;
  throw isPhotoCategory(category) ? unavailablePhoto()
    : new PrivateRecordsError(503, "Private record storage is temporarily unavailable.");
}

function photoRecordId(clientId: string, category: RecordCategory, uploadId: string) {
  const prefix = category === "progress-photos" ? "progress-" : "meal-";
  return prefix + createHash("sha256").update(JSON.stringify([clientId, uploadId])).digest("hex");
}

function requireMatchingUpload(snapshot: DocumentSnapshot, fingerprint: string) {
  if (snapshot.get("request_fingerprint") !== fingerprint) {
    throw new PrivateRecordsError(409, "This upload ID was already used for a different photo.");
  }
}
