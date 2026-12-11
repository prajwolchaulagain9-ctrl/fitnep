import { createHash } from "node:crypto";

import {
  DocumentData,
  DocumentSnapshot,
  Firestore,
  Query,
  QueryDocumentSnapshot,
  Timestamp,
  Transaction,
} from "firebase-admin/firestore";

import {
  CreateNotificationResult,
  NewNotification,
  NotificationRecord,
  notificationTypes,
  NotificationType,
} from "./domain";
import { NotificationRepository } from "./notification_repository";
import { canReadPlanReviewNotification, isPlanReviewNotification } from "./plan_review_notifications";

const collectionName = "notifications";
const reminderIdPrefix = "reminder-";
const maxListSize = 250;
const batchSize = 400;
const fields = {
  recipientId: "recipient_id",
  referenceId: "reference_id",
  isRead: "is_read",
  createdAt: "created_at",
  eventKey: "event_key",
} as const;

export class FirestoreNotificationRepository
  implements NotificationRepository
{
  constructor(private readonly firestore: Firestore) {}

  async listForRecipient(recipientId: string): Promise<NotificationRecord[]> {
    const [workflow, reminders] = await Promise.all([
      this.listWorkflowNotifications(recipientId),
      this.remindersFor(recipientId).orderBy(fields.createdAt, "desc").limit(maxListSize).get(),
    ]);
    return [...workflow, ...reminders.docs.map(fromSnapshot)]
      .sort((left, right) => right.createdAt.localeCompare(left.createdAt))
      .slice(0, maxListSize);
  }

  private async listWorkflowNotifications(recipientId: string): Promise<NotificationRecord[]> {
    const query = this.collection
      .where(fields.recipientId, "==", recipientId)
      .orderBy(fields.createdAt, "desc")
      .limit(maxListSize);
    const notifications: NotificationRecord[] = [];
    let cursor: QueryDocumentSnapshot | undefined;
    while (notifications.length < maxListSize) {
      const page = await (cursor ? query.startAfter(cursor) : query).get();
      notifications.push(...await this.visibleRecords(page.docs.map(fromSnapshot)));
      if (page.size < maxListSize) break;
      cursor = page.docs.at(-1);
    }
    return notifications.slice(0, maxListSize);
  }

  async getForRecipient(
    notificationId: string,
    recipientId: string,
  ): Promise<NotificationRecord | null> {
    const snapshot = await this.referenceForRecipient(notificationId, recipientId).get();
    if (
      !snapshot.exists ||
      snapshot.get(fields.recipientId) !== recipientId
    ) {
      return null;
    }
    const [notification] = await this.visibleRecords([fromSnapshot(snapshot)]);
    return notification ?? null;
  }

  markReadForRecipient(
    notificationId: string,
    recipientId: string,
  ): Promise<NotificationRecord | null> {
    const reference = this.referenceForRecipient(notificationId, recipientId);
    return this.firestore.runTransaction(async (transaction) => {
      const snapshot = await transaction.get(reference);
      if (
        !snapshot.exists ||
        snapshot.get(fields.recipientId) !== recipientId
      ) {
        return null;
      }
      const [notification] = await this.visibleRecords([fromSnapshot(snapshot)], transaction);
      if (!notification) return null;
      if (!snapshot.get(fields.isRead)) {
        transaction.update(reference, { [fields.isRead]: true });
      }
      return { ...notification, isRead: true };
    });
  }

  async markAllReadForRecipient(recipientId: string): Promise<number> {
    const [workflow, reminders] = await Promise.all([
      this.markUnread(this.collection.where(fields.recipientId, "==", recipientId)),
      this.markUnread(this.remindersFor(recipientId)),
    ]);
    return workflow + reminders;
  }

  private async markUnread(collectionQuery: Query): Promise<number> {
    let updatedCount = 0;
    let cursor: QueryDocumentSnapshot | undefined;
    const query = collectionQuery
      .where(fields.isRead, "==", false)
      .limit(batchSize);

    while (true) {
      const result = await this.firestore.runTransaction(async transaction => {
        const snapshot = await transaction.get(cursor ? query.startAfter(cursor) : query);
        const visible = await this.visibleRecords(snapshot.docs.map(fromSnapshot), transaction);
        const visibleIds = new Set(visible.map(notification => notification.id));
        for (const doc of snapshot.docs) {
          if (visibleIds.has(doc.id)) transaction.update(doc.ref, { [fields.isRead]: true });
        }
        return { count: visible.length, cursor: snapshot.size === batchSize ? snapshot.docs.at(-1) : undefined };
      });
      updatedCount += result.count;
      cursor = result.cursor;
      if (!cursor) return updatedCount;
    }
  }

  private async visibleRecords(records: NotificationRecord[], transaction?: Transaction) {
    if (!records.some(isPlanReviewNotification)) return records;
    const filter = async (tx: Transaction) => {
      const allowed = await Promise.all(records.map(notification => !isPlanReviewNotification(notification) ||
        canReadPlanReviewNotification(this.firestore, tx, notification)));
      return records.filter((_, index) => allowed[index]);
    };
    return transaction ? filter(transaction) : this.firestore.runTransaction(filter);
  }

  createIfAbsent(
    input: NewNotification,
  ): Promise<CreateNotificationResult> {
    return this.firestore.runTransaction(async transaction =>
      (await this.createManyInTransaction(transaction, [input]))[0]!);
  }

  async createManyInTransaction(transaction: Transaction, inputs: NewNotification[]): Promise<CreateNotificationResult[]> {
    const references = inputs.map(input => this.collection.doc(documentIdForEvent(input.eventKey)));
    const snapshots = await Promise.all(references.map(reference => transaction.get(reference)));
    return inputs.map((input, index) => {
      const reference = references[index]!;
      const snapshot = snapshots[index]!;
      if (snapshot.exists) {
        const existing = fromSnapshot(snapshot);
        if (existing.eventKey !== input.eventKey) {
          throw new Error("Notification event-key hash collision detected.");
        }
        return { notification: existing, created: false };
      }

      const createdAt = parseCreatedAt(input.createdAt);
      const record: NotificationRecord = {
        ...input,
        id: reference.id,
        isRead: false,
        createdAt: createdAt.toDate().toISOString(),
      };
      transaction.create(reference, {
        [fields.recipientId]: record.recipientId,
        title: record.title,
        message: record.message,
        type: record.type,
        [fields.referenceId]: record.referenceId,
        [fields.isRead]: false,
        [fields.createdAt]: createdAt,
        [fields.eventKey]: record.eventKey,
      });
      return { notification: record, created: true };
    });
  }

  private get collection() {
    return this.firestore.collection(collectionName);
  }

  private remindersFor(recipientId: string) {
    return this.firestore.collection("users").doc(recipientId).collection(collectionName);
  }

  private referenceForRecipient(id: string, recipientId: string) {
    return (id.startsWith(reminderIdPrefix) ? this.remindersFor(recipientId) : this.collection).doc(id);
  }
}

function documentIdForEvent(eventKey: string): string {
  return createHash("sha256").update(eventKey).digest("hex");
}

function parseCreatedAt(value: string | undefined): Timestamp {
  const date = value === undefined ? new Date() : new Date(value);
  if (Number.isNaN(date.getTime())) {
    throw new Error("Notification createdAt is invalid.");
  }
  return Timestamp.fromDate(date);
}

function fromSnapshot(
  snapshot:
    | QueryDocumentSnapshot<DocumentData>
    | DocumentSnapshot<DocumentData>,
): NotificationRecord {
  const data = snapshot.data();
  if (data === undefined) throw new Error("Notification record is missing.");

  const type = requiredType(data.type);
  const createdAt = data[fields.createdAt];
  if (!(createdAt instanceof Timestamp)) {
    throw new Error("Notification createdAt is invalid.");
  }

  return {
    id: snapshot.id,
    recipientId: requiredString(data[fields.recipientId], fields.recipientId),
    title: requiredString(data.title, "title"),
    message: requiredString(data.message, "message"),
    type,
    referenceId: requiredString(data[fields.referenceId], fields.referenceId),
    isRead: data[fields.isRead] === true,
    createdAt: createdAt.toDate().toISOString(),
    eventKey: requiredString(data[fields.eventKey], fields.eventKey),
  };
}

function requiredString(value: unknown, field: string): string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new Error(`Notification ${field} is invalid.`);
  }
  return value;
}

function requiredType(value: unknown): NotificationType {
  if (
    typeof value !== "string" ||
    !notificationTypes.includes(value as NotificationType)
  ) {
    throw new Error("Notification type is invalid.");
  }
  return value as NotificationType;
}
