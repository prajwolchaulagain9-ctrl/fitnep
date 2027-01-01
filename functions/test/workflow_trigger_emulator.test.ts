import assert from "node:assert/strict";
import { after, before, beforeEach, describe, it } from "node:test";

import { App, deleteApp, initializeApp } from "firebase-admin/app";
import { Firestore, getFirestore } from "firebase-admin/firestore";

import { NotificationRecord } from "../src/domain";
import { FirestoreNotificationRepository } from "../src/firestore_notification_repository";
import { resetFirestoreEmulator } from "./reset_firestore_emulator";

const projectId = "demo-fitnep";
const emulatorHost = process.env.FIRESTORE_EMULATOR_HOST;
const runTriggerTests = process.env.FITNEP_RUN_TRIGGER_TESTS === "true";
const emulatorDescribe =
  emulatorHost === undefined || !runTriggerTests ? describe.skip : describe;

emulatorDescribe("Given Firestore workflow events, when notification triggers run, then only eligible recipients are notified once", () => {
  let app: App;
  let firestore: Firestore;
  let repository: FirestoreNotificationRepository;

  before(() => {
    app = initializeApp({ projectId }, "workflow-trigger-tests");
    firestore = getFirestore(app);
    repository = new FirestoreNotificationRepository(firestore);
  });

  beforeEach(() => resetFirestoreEmulator(emulatorHost!, projectId));

  after(async () => {
    await deleteApp(app);
  });

  // Notices must reach the right person only, and a payment confirmed twice must not send a second one.
  it(
    "Given workflow events, when triggers repeat, then each intended recipient gets one notification",
    { timeout: 90_000 },
    async () => {
      await firestore.collection("diet_plans").doc("plan-trigger").create({
        client_id: "client-a",
        assigned_by_id: "dietitian-1",
        assigned_by_role: "dietitian",
        title: "Trigger diet plan",
      });
      await firestore.collection("messages").doc("message-trigger").create({
        conversation_id: "conversation-trigger",
        recipient_id: "client-b",
        sender_name: "Client A",
      });
      await firestore.collection("tasks").doc("task-trigger").create({
        assignee_id: "client-a",
        assigned_by_id: "dietitian-1",
        assigned_by_role: "dietitian",
        title: "Trigger task",
      });

      const payment = firestore.collection("payments").doc("payment-trigger");
      await payment.create({
        recipient_id: "client-a",
        status: "pending",
        amount_label: "NPR 2,500",
      });
      await payment.update({ status: "succeeded" });

      const [clientA, clientB] = await Promise.all([
        waitForNotifications(repository, "client-a", 3),
        waitForNotifications(repository, "client-b", 1),
      ]);

      assert.deepEqual(notificationKeys(clientA), [
        "diet_plan:plan-trigger",
        "payment:payment-trigger",
        "task:task-trigger",
      ]);
      assert.deepEqual(notificationKeys(clientB), [
        "message:conversation-trigger",
      ]);

      await payment.update({ status: "confirmed" });
      await waitForSettledTriggers();

      assert.equal(
        (await repository.listForRecipient("client-a")).length,
        3,
      );
      assert.equal(
        (await repository.listForRecipient("client-b")).length,
        1,
      );
    },
  );

  // A notice about an unpaid package would tell the client something untrue.
  it(
    "Given pending or failed payments, when triggers run, then no notification is sent",
    { timeout: 20_000 },
    async () => {
      const payment = firestore.collection("payments").doc("payment-failed");
      await payment.create({
        recipient_id: "client-a",
        status: "pending",
      });
      await payment.update({ status: "failed" });
      await waitForSettledTriggers();

      assert.deepEqual(await repository.listForRecipient("client-a"), []);
    },
  );
});

function notificationKeys(notifications: NotificationRecord[]): string[] {
  return notifications
    .map((notification) => `${notification.type}:${notification.referenceId}`)
    .sort();
}

async function waitForNotifications(
  repository: FirestoreNotificationRepository,
  recipientId: string,
  expectedCount: number,
): Promise<NotificationRecord[]> {
  // Cold emulators start a separate Node runtime for each workflow trigger.
  const deadline = Date.now() + 60_000;
  let notifications: NotificationRecord[] = [];

  while (Date.now() < deadline) {
    notifications = await repository.listForRecipient(recipientId);
    if (notifications.length === expectedCount) return notifications;
    await delay(250);
  }

  throw new Error(
    `Expected ${expectedCount} notifications for ${recipientId}, found ${notifications.length}.`,
  );
}

function waitForSettledTriggers(): Promise<void> {
  return delay(1_500);
}

function delay(milliseconds: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}
