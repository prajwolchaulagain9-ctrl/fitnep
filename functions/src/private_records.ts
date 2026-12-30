import { AuthenticatedUser } from "./domain";
import type { Transaction } from "firebase-admin/firestore";
import type { HealthReadTarget } from "./audited_health_reads";
import type { ScheduledMealIdentity } from "./client_daily_meals";

export const recordSharingChoices = {
  "nutrition-records": "shareNutritionRecords",
  "meal-photos": "shareMealPhotos",
  "progress-photos": "shareProgressPhotos",
  "activity-data": "shareActivityData",
} as const;

export type RecordCategory = keyof typeof recordSharingChoices;
export type RecordDetails = Record<string, string | number>;
export type PrivateRecord = { id: string; recorded_at: string; details: RecordDetails };
export type PrivatePhoto = { bytes: Buffer; contentType: string };
export type MealPhotoReviewStatus = "pending" | "reviewed";
export type MealPhotoRating = "on_track" | "needs_improvement";
export type MealPhotoFeedback = {
  rating: MealPhotoRating;
  comment: string;
  author_name: string;
  reviewed_at: string;
};
export type MealPhotoReview = {
  client_id: string;
  photo_id: string;
  recorded_at: string;
  meal: ScheduledMealIdentity | null;
  status: MealPhotoReviewStatus;
  feedback?: MealPhotoFeedback;
};
export type MealPhotoReviewQueue = {
  reviews: MealPhotoReview[];
  clients: { id: string; name: string }[];
  next_cursor: string | null;
};
export type PhotoUpload = { uploadId: string; contentType: string };
export type ScheduledMealPhotoUpload = PhotoUpload & { meal: Record<string, unknown> };

export class PrivateRecordsError extends Error {
  constructor(readonly status: 400 | 404 | 409 | 503, message: string) {
    super(message);
  }
}

/** `activity-data` keeps its old undated records readable but takes no new ones. */
export class ActivityUploadClosedError extends Error {
  readonly statusCode = 410;
  readonly code = "activity-upload-closed";
  constructor() {
    super("This way of saving activity is closed. Update the app: daily steps are now saved with PUT /clients/:id/activity-days.");
    this.name = "ActivityUploadClosedError";
  }
}

export interface PrivateRecordsStore {
  readResource<T>(actor: AuthenticatedUser, target: HealthReadTarget,
    load: (transaction: Transaction) => Promise<{ data: T; recordIds?: readonly string[] }>, correlationId?: string): Promise<T>;
  list(actor: AuthenticatedUser, clientId: string, category: RecordCategory, after?: string, correlationId?: string): Promise<PrivateRecord[]>;
  read(actor: AuthenticatedUser, clientId: string, category: RecordCategory, id: string, correlationId?: string): Promise<PrivateRecord>;
  collect(actor: AuthenticatedUser, clientId: string, category: RecordCategory, body: unknown,
    progressUpload?: PhotoUpload): Promise<PrivateRecord>;
  collectScheduledMealPhoto(actor: AuthenticatedUser, clientId: string,
    body: unknown, upload: ScheduledMealPhotoUpload): Promise<PrivateRecord>;
  readPhoto(actor: AuthenticatedUser, clientId: string, category: RecordCategory, id: string, correlationId?: string): Promise<PrivatePhoto>;
  readMealPhotoReview(actor: AuthenticatedUser, clientId: string, photoId: string,
    correlationId?: string): Promise<MealPhotoReview>;
  submitMealPhotoReview(actor: AuthenticatedUser, clientId: string, photoId: string,
    input: unknown, correlationId?: string): Promise<MealPhotoReview>;
  listOwnMealPhotoFeedback(actor: AuthenticatedUser, clientId: string, query: Record<string, unknown>,
    correlationId?: string): Promise<MealPhotoReview[]>;
  listMealPhotoReviewQueue(actor: AuthenticatedUser, query: Record<string, unknown>,
    correlationId?: string): Promise<MealPhotoReviewQueue>;
}

export function isMealPhotoRating(value: unknown): value is MealPhotoRating {
  return value === "on_track" || value === "needs_improvement";
}

export function parseMealPhotoFeedback(input: unknown) {
  if (typeof input !== "object" || input === null || Array.isArray(input)) {
    throw new PrivateRecordsError(400, "Enter a rating and a short comment.");
  }
  const { rating, comment, ...extra } = input as Record<string, unknown>;
  if (!isMealPhotoRating(rating) || typeof comment !== "string" || !comment.trim() ||
      comment.trim().length > 500 || Object.keys(extra).length !== 0) {
    throw new PrivateRecordsError(400, "Select a rating and enter a comment of up to 500 characters.");
  }
  return { rating, comment: comment.trim() };
}

export function parseRecordCategory(value: string | undefined): RecordCategory {
  if (!value || !Object.hasOwn(recordSharingChoices, value)) {
    throw new PrivateRecordsError(404, "Record category not found.");
  }
  return value as RecordCategory;
}

export function parseRecordId(value: string | undefined): string {
  if (!value || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new PrivateRecordsError(400, "Invalid record identifier.");
  }
  return value;
}

export const maxPhotoBytes = 512 * 1024;
export const photoContentTypes = ["image/jpeg", "image/png", "image/webp"];
export const photoUploadOptions = { limit: maxPhotoBytes, type: photoContentTypes };
export const photoUploadMessage = "Supply a JPEG, PNG or WebP photo up to 512 KiB.";

export function isPhotoCategory(category: RecordCategory): boolean {
  return category === "meal-photos" || category === "progress-photos";
}

export function photoContentType(bytes: Buffer): string | null {
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return "image/jpeg";
  }
  if (bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex"))) {
    return "image/png";
  }
  if (bytes.length >= 12 && bytes.toString("ascii", 0, 4) === "RIFF" &&
      bytes.toString("ascii", 8, 12) === "WEBP") {
    return "image/webp";
  }
  return null;
}

export function parseRecord(category: RecordCategory, body: unknown): { details: RecordDetails; photo?: Buffer } {
  if (isPhotoCategory(category)) {
    const contentType = Buffer.isBuffer(body) && body.length <= maxPhotoBytes
      ? photoContentType(body) : null;
    if (!Buffer.isBuffer(body) || !contentType) {
      throw new PrivateRecordsError(400, photoUploadMessage);
    }
    return { details: { content_type: contentType }, photo: body };
  }
  if (typeof body !== "object" || body === null || Array.isArray(body) || Buffer.isBuffer(body)) {
    throw new PrivateRecordsError(400, "Invalid record.");
  }
  const fields = body as Record<string, unknown>;
  if (category === "activity-data") {
    const { steps, active_minutes } = fields;
    if (typeof steps === "number" && Number.isInteger(steps) && steps >= 0 &&
        typeof active_minutes === "number" && Number.isInteger(active_minutes) && active_minutes >= 0) {
      return { details: { steps, active_minutes } };
    }
    throw new PrivateRecordsError(400, "Supply nonnegative step and activity minute counts.");
  }
  const foodName = typeof fields.food_name === "string" ? fields.food_name.trim() : "";
  const calories = fields.calories;
  if (foodName.length === 0 || foodName.length > 200 ||
      typeof calories !== "number" || !Number.isFinite(calories) || calories < 0) {
    throw new PrivateRecordsError(400, "Supply a food name and a nonnegative calorie value.");
  }
  return { details: { food_name: foodName, calories } };
}
