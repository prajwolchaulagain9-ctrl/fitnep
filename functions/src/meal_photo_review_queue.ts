import { Timestamp } from "firebase-admin/firestore";

import { isScheduledMealDate } from "./client_daily_meals";
import { nepalOffsetMinutes } from "./nepal_time";
import { MealPhotoReviewStatus, parseRecordId, PrivateRecordsError } from "./private_records";

interface ReviewQueuePosition {
  time: Timestamp;
  photoId: string;
  clientId: string;
}

export function compareReviewPositions(left: ReviewQueuePosition, right: ReviewQueuePosition): number {
  const compareId = (a: string, b: string) => a === b ? 0 : a < b ? -1 : 1;
  return left.time.seconds - right.time.seconds ||
    left.time.nanoseconds - right.time.nanoseconds ||
    compareId(left.photoId, right.photoId) ||
    compareId(left.clientId, right.clientId);
}

export function reviewQueueCursor({ time, photoId, clientId }: ReviewQueuePosition): string {
  return Buffer.from(JSON.stringify([time.seconds, time.nanoseconds, photoId, clientId])).toString("base64url");
}

function readCursor(value: unknown): ReviewQueuePosition {
  try {
    if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,440}$/.test(value)) throw new Error();
    const tuple: unknown = JSON.parse(Buffer.from(value, "base64url").toString());
    if (!Array.isArray(tuple) || tuple.length !== 4 || !Number.isSafeInteger(tuple[0]) ||
        !Number.isSafeInteger(tuple[1]) || typeof tuple[2] !== "string" || typeof tuple[3] !== "string") {
      throw new Error();
    }
    return {
      time: new Timestamp(tuple[0], tuple[1]),
      photoId: parseRecordId(tuple[2]),
      clientId: parseRecordId(tuple[3]),
    };
  } catch {
    throw new PrivateRecordsError(400, "Invalid meal photo review cursor.");
  }
}

export function parseReviewQueueQuery(input: Record<string, unknown>) {
  const { client_id, date, status, after } = input;
  if (client_id !== undefined && typeof client_id !== "string") {
    throw new PrivateRecordsError(400, "Choose one client.");
  }
  if (date !== undefined && !isScheduledMealDate(date)) {
    throw new PrivateRecordsError(400, "Choose a valid upload date.");
  }
  if (status !== undefined && status !== "pending" && status !== "reviewed") {
    throw new PrivateRecordsError(400, "Choose a valid review status.");
  }

  let range: { start: Timestamp; end: Timestamp } | undefined;
  if (date !== undefined) {
    const start = Date.parse(date) - nepalOffsetMinutes * 60_000;
    try {
      range = { start: Timestamp.fromMillis(start), end: Timestamp.fromMillis(start + 86_400_000) };
    } catch {
      throw new PrivateRecordsError(400, "Choose a valid upload date.");
    }
  }
  return {
    clientId: client_id === undefined ? undefined : parseRecordId(client_id),
    status: status as MealPhotoReviewStatus | undefined,
    range,
    after: after === undefined ? undefined : readCursor(after),
  };
}
