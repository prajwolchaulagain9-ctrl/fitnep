import assert from "node:assert/strict";
import { it } from "node:test";
import { AccountInputError } from "../src/account_service";
import { AuthenticatedUser } from "../src/domain";
import { consultationHasStarted, parseConsultationInput } from "../src/consultation_scheduling";
import { formatNepalDateTime } from "../src/nepal_time";
import {
  NotificationWorkflowService,
  WorkflowAuthorizationError,
} from "../src/notification_service";
import { InMemoryNotificationRepository } from "./in_memory_notification_repository";

const client: AuthenticatedUser = { uid: "client-1", role: "client" };
const dietitian: AuthenticatedUser = { uid: "dietitian-1", role: "dietitian" };

function consultationWorkflows() {
  const repository = new InMemoryNotificationRepository();
  let sequence = 0;
  const workflows = new NotificationWorkflowService(repository, {
    now: () => new Date("2026-12-01T09:00:00.000Z"),
    idFactory: () => `notification-${++sequence}`,
  });
  return { repository, workflows };
}

const now = new Date("2026-12-01T09:00:00.000Z");
const future = "2026-12-03T10:30:00.000Z";

it("normalises a valid consultation request", () => {
  const parsed = parseConsultationInput({
    scheduled_at: future,
    duration_minutes: 45,
    mode: "in_person",
    location: "  FitNep Clinic, Kathmandu  ",
    notes: "  Bring your intake notes.  ",
  }, now);
  assert.equal(parsed.scheduledAt.toISOString(), future);
  assert.equal(parsed.durationMinutes, 45);
  assert.equal(parsed.mode, "in_person");
  assert.equal(parsed.location, "FitNep Clinic, Kathmandu");
  assert.equal(parsed.notes, "Bring your intake notes.");
});

it("defaults the duration and mode", () => {
  const parsed = parseConsultationInput({ scheduled_at: future }, now);
  assert.equal(parsed.durationMinutes, 30);
  assert.equal(parsed.mode, "video");
  assert.equal(parsed.location, null);
});

it("rejects past, malformed and unsupported scheduling input", () => {
  const invalid: Record<string, unknown>[] = [
    { scheduled_at: "2026-11-30T10:00:00.000Z" },
    { scheduled_at: "not-a-date" },
    { scheduled_at: future, duration_minutes: 5 },
    { scheduled_at: future, duration_minutes: 30.5 },
    { scheduled_at: future, mode: "carrier_pigeon" },
    { scheduled_at: future, mode: "in_person" },
    { scheduled_at: future, location: "x".repeat(201) },
    { scheduled_at: future, notes: "x".repeat(1001) },
    { scheduled_at: future, client_id: "someone-else" },
    { scheduled_at: future, extra: true },
  ];
  for (const input of invalid) {
    assert.throws(() => parseConsultationInput(input, now), AccountInputError);
  }
});

it("accepts an explicit Nepal offset and stores the correct UTC instant", () => {
  // 2027-01-01 00:15 in Nepal is 2026-12-31 18:30 UTC.
  const parsed = parseConsultationInput({
    scheduled_at: "2027-01-01T00:15:00+05:45",
  }, now);
  assert.equal(parsed.scheduledAt.toISOString(), "2026-12-31T18:30:00.000Z");
});

it("accepts a UTC consultation and normalises it", () => {
  const parsed = parseConsultationInput({
    scheduled_at: "2026-12-03T04:45:00Z",
  }, now);
  assert.equal(parsed.scheduledAt.toISOString(), "2026-12-03T04:45:00.000Z");
});

it("rejects a date-time without a timezone offset instead of guessing", () => {
  assert.throws(
    () => parseConsultationInput({ scheduled_at: "2026-12-03T10:30:00" }, now),
    AccountInputError,
  );
});

it("formats consultation instants in Nepal time across a date boundary", () => {
  const label = formatNepalDateTime("2026-12-31T18:30:00.000Z");
  assert.match(label, /Jan 1, 2027/);
  assert.match(label, /12:15 AM/);
  assert.match(label, /NPT$/);
});

it("accepts a consultation that starts within the past minute for clock skew", () => {
  const parsed = parseConsultationInput({ scheduled_at: "2026-12-01T08:59:30.000Z" }, now);
  assert.equal(parsed.scheduledAt.toISOString(), "2026-12-01T08:59:30.000Z");
});

it("allows completion only once the consultation has started", () => {
  assert.equal(consultationHasStarted({ scheduled_at: future }, now), false);
  assert.equal(consultationHasStarted({ scheduled_at: "2026-12-01T09:00:00.000Z" }, now), true);
  assert.equal(consultationHasStarted({ scheduled_at: "2026-12-01T08:30:00.000Z" }, now), true);
});

it("notifies the client and assigned dietitian when a consultation is cancelled", async () => {
  const { repository, workflows } = consultationWorkflows();
  await workflows.consultationCancelled(dietitian, {
    consultationId: "consultation-1",
    clientId: client.uid,
    dietitianId: dietitian.uid,
    scheduledAt: "2027-01-04T18:30:00.000Z",
    clientName: "Sita Client",
  });

  const records = repository.allRecords();
  assert.equal(records.length, 2);
  const toClient = records.find((record) => record.recipientId === client.uid)!;
  const toDietitian = records.find((record) => record.recipientId === dietitian.uid)!;
  assert.equal(toClient.type, "consultation");
  assert.equal(toClient.referenceId, "consultation-1");
  assert.match(toClient.message, /cancelled/);
  // 2027-01-04 18:30 UTC is 2027-01-05 00:15 in Nepal.
  assert.match(toClient.message, /Jan 5, 2027/);
  assert.match(toClient.message, /12:15 AM/);
  assert.equal(toDietitian.type, "consultation");
  assert.equal(toDietitian.referenceId, "consultation-1");
  assert.match(toDietitian.message, /Sita Client/);
  assert.match(toDietitian.message, /Jan 5, 2027/);
  assert.notEqual(toClient.eventKey, toDietitian.eventKey);
});

it("does not duplicate a cancellation notification when the event is retried", async () => {
  const { repository, workflows } = consultationWorkflows();
  const event = {
    consultationId: "consultation-1",
    clientId: client.uid,
    dietitianId: dietitian.uid,
    scheduledAt: "2027-01-04T18:30:00.000Z",
  };
  const first = await workflows.consultationCancelled(dietitian, event);
  const second = await workflows.consultationCancelled(dietitian, event);

  assert.deepEqual(first.map((result) => result.created), [true, true]);
  assert.deepEqual(second.map((result) => result.created), [false, false]);
  assert.equal(repository.allRecords().length, 2);
});

it("only notifies the client when the consultation has no assigned dietitian", async () => {
  const { repository, workflows } = consultationWorkflows();
  const results = await workflows.consultationCancelled(dietitian, {
    consultationId: "consultation-1",
    clientId: client.uid,
    dietitianId: null,
    scheduledAt: "2027-01-04T18:30:00.000Z",
  });

  assert.equal(results.length, 1);
  assert.equal(repository.allRecords()[0]!.recipientId, client.uid);
});

it("does not let a client send cancellation notifications", async () => {
  const { workflows } = consultationWorkflows();
  await assert.rejects(
    workflows.consultationCancelled(client, {
      consultationId: "consultation-1",
      clientId: client.uid,
      dietitianId: dietitian.uid,
      scheduledAt: "2027-01-04T18:30:00.000Z",
    }),
    WorkflowAuthorizationError,
  );
});
