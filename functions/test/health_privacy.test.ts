import assert from "node:assert/strict";
import { it } from "node:test";
import { Transaction } from "firebase-admin/firestore";

import { AuditEventInput, auditActions, AuditUnavailableError, FirestoreAuditWriter } from "../src/audit";
import { AuditedHealthReadService, careTeamOnlyHealthCategories, healthSharingChoices, staffOnlyHealthCategories }
  from "../src/audited_health_reads";
import { AuthenticatedUser } from "../src/domain";
import { currentAssignedTeam, PrivateRecordAccessService, PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { defaultSharingChoices } from "../src/privacy_preferences_repository";
import { isSupportChatRecord } from "../src/support_chat";

const client: AuthenticatedUser = { uid: "client-a", role: "client" };
const otherClient: AuthenticatedUser = { uid: "client-b", role: "client" };
const dietitian: AuthenticatedUser = { uid: "dietitian-1", role: "dietitian" };
const staff: AuthenticatedUser = { uid: "staff-1", role: "staff" };
const admin: AuthenticatedUser = { uid: "admin-1", role: "admin", permissions: { auditRead: true, paymentsVerify: true, plansReview: false } };

function fixture() {
  const state = { assignment: { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] } as Record<string, unknown>,
    accepted: true, shared: true, adherenceShared: true, excluded: [] as string[] };
  const access = new PrivateRecordAccessService({
    async getCurrentTeam() { return currentAssignedTeam(state.assignment); },
  }, {
    async getForClient() {
      return { ...defaultSharingChoices, shareNutritionRecords: state.shared, shareMealPhotos: state.shared,
        shareMealAdherence: state.adherenceShared, shareProgressPhotos: state.shared, shareActivityData: state.shared,
        shareSupportChat: state.shared, mealAdherenceExcludedMemberIds: state.excluded, updatedAt: null };
    },
  }, { async hasCurrentAcceptance() { return state.accepted; } });
  return { state, access };
}

it("uses one owner/current-team policy for current reads and future plan, weight, message and intake adapters", async () => {
  const { access } = fixture();
  for (const choice of Object.values(healthSharingChoices)) {
    for (const actor of [client, dietitian, staff, admin]) {
      if (choice === "shareProgressPhotos" && (actor.role === "staff" || actor.role === "admin")) {
        await assert.rejects(access.assertCanRead(actor, client.uid, choice), PrivateRecordAuthorizationError);
      } else await access.assertCanRead(actor, client.uid, choice);
    }
    for (const actor of [otherClient, { ...dietitian, uid: "dietitian-2" }, { ...staff, uid: "staff-2" }, { ...admin, uid: "admin-2" }]) {
      await assert.rejects(access.assertCanRead(actor, client.uid, choice), PrivateRecordAuthorizationError);
    }
  }
});

it("keeps Support Chat, meal-photo and nutrition-record consent independent", async () => {
  assert.equal(defaultSharingChoices.shareSupportChat, false);
  assert.equal(healthSharingChoices["support-chat"], "shareSupportChat");
  assert.equal(healthSharingChoices["meal-photos"], "shareMealPhotos");
  const choices = { ...defaultSharingChoices };
  const access = new PrivateRecordAccessService({
    async getCurrentTeam() {
      return currentAssignedTeam({ active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid] });
    },
  }, { async getForClient() { return { ...choices, mealAdherenceExcludedMemberIds: [], updatedAt: null }; } },
  { async hasCurrentAcceptance() { return true; } });

  // Meal-photo uploads follow Share meal photos only, never Support Chat consent.
  choices.shareMealPhotos = true;
  await access.assertCanCollect(client, client.uid, "shareMealPhotos");
  choices.shareSupportChat = true;
  choices.shareMealPhotos = false;
  await assert.rejects(access.assertCanCollect(client, client.uid, "shareMealPhotos"), PrivateRecordAuthorizationError);

  // Turning nutrition sharing off leaves Support Chat consent in force, and the reverse.
  choices.shareNutritionRecords = false;
  await access.assertCanRead(staff, client.uid, "shareSupportChat");
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareNutritionRecords"), PrivateRecordAuthorizationError);
  choices.shareSupportChat = false;
  choices.shareNutritionRecords = true;
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareSupportChat"), PrivateRecordAuthorizationError);
  await access.assertCanRead(staff, client.uid, "shareNutritionRecords");
});

it("lets only the client and current assigned staff read routine meal photos, not the dietitian or admins", async () => {
  const { state, access } = fixture();
  assert.deepEqual([...staffOnlyHealthCategories], ["meal-photos", "meal-photo-reviews", "support-chat"]);
  assert.equal(healthSharingChoices["meal-photo-reviews"], "shareMealPhotos");
  const events: AuditEventInput[] = [];
  const reader = new AuditedHealthReadService(access, {
    appendInTransaction(_transaction, event) { events.push(event); return "audit-id"; },
  });
  const read = async (actor: AuthenticatedUser, category: keyof typeof healthSharingChoices, recordId?: string) => {
    let loaded = false;
    const result = reader.read({} as Transaction, actor, { clientId: client.uid, category, recordId }, "request-1",
      async () => { loaded = true; return { data: "record" }; });
    return { result, wasLoaded: () => loaded };
  };
  // List (no record ID) and single-record reads use the same rule.
  for (const recordId of [undefined, "meal-1"]) {
    for (const actor of [client, staff]) assert.equal(await (await read(actor, "meal-photos", recordId)).result, "record");
    for (const actor of [dietitian, admin]) {
      const attempt = await read(actor, "meal-photos", recordId);
      await assert.rejects(attempt.result, PrivateRecordAuthorizationError);
      assert.equal(attempt.wasLoaded(), false);
    }
  }
  assert.equal(events.length, 4);
  assert.equal(await (await read(staff, "meal-photo-reviews", "meal-1")).result, "record");
  for (const actor of [client, dietitian, admin]) {
    const attempt = await read(actor, "meal-photo-reviews", "meal-1");
    await assert.rejects(attempt.result, PrivateRecordAuthorizationError);
    assert.equal(attempt.wasLoaded(), false);
  }
  // Support Chat follows the same staff-only rule.
  for (const actor of [client, staff]) assert.equal(await (await read(actor, "support-chat")).result, "record");
  for (const actor of [dietitian, admin]) await assert.rejects((await read(actor, "support-chat")).result, PrivateRecordAuthorizationError);
  // Every other category keeps its earlier care-team access.
  for (const category of Object.keys(healthSharingChoices) as (keyof typeof healthSharingChoices)[]) {
    if (staffOnlyHealthCategories.has(category) || careTeamOnlyHealthCategories.has(category) || category === "progress-photos" || category === "weight-history") continue;
    if (category === "meal-adherence") {
      for (const actor of [dietitian, staff, admin]) assert.equal(await (await read(actor, category)).result, "record");
      await assert.rejects((await read(client, category)).result, PrivateRecordAuthorizationError);
      continue;
    }
    for (const actor of [client, dietitian, staff, admin]) assert.equal(await (await read(actor, category)).result, "record");
  }
  // Staff removed from the current assignment, or inactive on it, lose access at once.
  state.assignment = { active: true, dietitian_id: dietitian.uid, team_member_ids: [admin.uid] };
  await assert.rejects((await read(staff, "meal-photos")).result, PrivateRecordAuthorizationError);
  state.assignment = { active: false, dietitian_id: dietitian.uid, team_member_ids: [staff.uid] };
  await assert.rejects((await read(staff, "meal-photos")).result, PrivateRecordAuthorizationError);
  // Share meal photos still governs staff reads; the client keeps their own.
  state.assignment = { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid] };
  state.shared = false;
  await assert.rejects((await read(staff, "meal-photos")).result, PrivateRecordAuthorizationError);
  assert.equal(await (await read(client, "meal-photos")).result, "record");
  // The flag is ignored for the owner and never widens access for other clients.
  await assert.rejects(access.assertCanRead(otherClient, client.uid, "shareMealPhotos", false, true), PrivateRecordAuthorizationError);
});

it("keeps progress photos between the owner and current dietitian with separate consent", async () => {
  const { access, state } = fixture();
  for (const actor of [client, dietitian]) await access.assertCanRead(actor, client.uid, "shareProgressPhotos");
  for (const actor of [otherClient, staff, admin]) {
    await assert.rejects(access.assertCanRead(actor, client.uid, "shareProgressPhotos"), PrivateRecordAuthorizationError);
    await assert.rejects(access.assertCanCollect(actor, client.uid, "shareProgressPhotos"), PrivateRecordAuthorizationError);
  }
  state.shared = false;
  await access.assertCanRead(client, client.uid, "shareProgressPhotos");
  await assert.rejects(access.assertCanRead(dietitian, client.uid, "shareProgressPhotos"), PrivateRecordAuthorizationError);
  await assert.rejects(access.assertCanCollect(client, client.uid, "shareProgressPhotos"), PrivateRecordAuthorizationError);
  state.shared = true;
  state.assignment.dietitian_id = "replacement";
  await assert.rejects(access.assertCanRead(dietitian, client.uid, "shareProgressPhotos"), PrivateRecordAuthorizationError);
  await access.assertCanRead({ uid: "replacement", role: "dietitian" }, client.uid, "shareProgressPhotos");
});

it("rechecks assignment and sharing on every request and leaves owner-only drafts private", async () => {
  const { state, access } = fixture();
  for (const assignment of [undefined, { active: false, dietitian_id: dietitian.uid },
    { active: true, dietitian_id: dietitian.uid, team_member_ids: null },
    { active: true, dietitian_id: "dietitian-2", team_member_ids: ["staff-2"] }]) {
    state.assignment = assignment as Record<string, unknown>;
    for (const actor of [dietitian, staff, admin]) {
      await assert.rejects(access.assertCanRead(actor, client.uid, "shareNutritionRecords"), PrivateRecordAuthorizationError);
    }
    await access.assertCanRead(client, client.uid, "shareNutritionRecords");
  }
  state.assignment = { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] };
  state.shared = false;
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareNutritionRecords"), PrivateRecordAuthorizationError);
  await access.assertCanRead(client, client.uid, "shareNutritionRecords");
  state.shared = true;
  for (const actor of [dietitian, staff, admin]) {
    await assert.rejects(access.assertCanRead(actor, client.uid, "shareNutritionRecords", true), PrivateRecordAuthorizationError);
  }
  await access.assertCanRead(client, client.uid, "shareNutritionRecords", true);
});

it("requires the current team policy for internal reads and collection", async () => {
  const { state, access } = fixture();
  state.accepted = false;
  for (const actor of [dietitian, staff, admin]) {
    await assert.rejects(access.assertCanRead(actor, client.uid, "shareMealPhotos"), PrivateRecordAuthorizationError);
  }
  await assert.rejects(access.assertCanCollect(client, client.uid, "shareNutritionRecords"), PrivateRecordAuthorizationError);
  await access.assertCanRead(client, client.uid, "shareMealPhotos");
});

it("requires a current care-team assignment, enabled meal-adherence sharing and no member exclusion", async () => {
  const { state, access } = fixture();
  for (const actor of [dietitian, staff, admin]) {
    await access.assertCanReadMealAdherence(actor, client.uid);
  }
  await assert.rejects(access.assertCanReadMealAdherence(client, client.uid), PrivateRecordAuthorizationError);
  await assert.rejects(access.assertCanReadMealAdherence(otherClient, client.uid), PrivateRecordAuthorizationError);
  for (const actor of [
    { ...dietitian, uid: "dietitian-2" },
    { ...staff, uid: "staff-2" },
    { ...admin, uid: "admin-2" },
  ]) {
    await assert.rejects(access.assertCanReadMealAdherence(actor, client.uid), PrivateRecordAuthorizationError);
  }

  // Assignment is checked before sharing, so unassigned accounts never learn
  // whether the client enabled meal-adherence sharing.
  state.assignment = { active: true, dietitian_id: dietitian.uid, team_member_ids: [admin.uid] };
  await assert.rejects(access.assertCanReadMealAdherence(staff, client.uid), PrivateRecordAuthorizationError);
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareMealAdherence"), PrivateRecordAuthorizationError);
  state.assignment = { active: false, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] };
  await assert.rejects(access.assertCanReadMealAdherence(staff, client.uid), PrivateRecordAuthorizationError);

  state.assignment = { active: true, dietitian_id: dietitian.uid, team_member_ids: [staff.uid, admin.uid] };
  // Meal-adherence consent is independent from other sharing choices.
  state.shared = false;
  state.adherenceShared = true;
  for (const actor of [dietitian, staff, admin]) {
    await access.assertCanReadMealAdherence(actor, client.uid);
  }
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareMealPhotos"), PrivateRecordAuthorizationError);

  state.adherenceShared = false;
  for (const actor of [dietitian, staff, admin]) {
    await assert.rejects(access.assertCanReadMealAdherence(actor, client.uid), error =>
      error instanceof PrivateRecordAuthorizationError && error.disabledSharingChoice === "shareMealAdherence");
    await assert.rejects(access.assertCanRead(actor, client.uid, "shareMealAdherence"), error =>
      error instanceof PrivateRecordAuthorizationError && error.disabledSharingChoice === "shareMealAdherence");
  }

  state.adherenceShared = true;
  state.shared = true;
  state.excluded = [staff.uid];
  await assert.rejects(access.assertCanReadMealAdherence(staff, client.uid), PrivateRecordAuthorizationError);
  await assert.rejects(access.assertCanRead(staff, client.uid, "shareMealAdherence"), PrivateRecordAuthorizationError);
  await access.assertCanReadMealAdherence(dietitian, client.uid);
  await access.assertCanReadMealAdherence(admin, client.uid);
  await access.assertCanRead(staff, client.uid, "shareNutritionRecords");

  state.accepted = false;
  for (const actor of [dietitian, staff, admin]) {
    await assert.rejects(access.assertCanReadMealAdherence(actor, client.uid), PrivateRecordAuthorizationError);
  }
});

it("audits the exact returned IDs and resource version while excluding clinical values", async () => {
  const { access } = fixture();
  const events: AuditEventInput[] = [];
  const transaction = {} as Transaction;
  const reader = new AuditedHealthReadService(access, {
    appendInTransaction(actual, event) { assert.equal(actual, transaction); events.push(event); return "audit-id"; },
  });
  const answers = [{ id: "submitted-2", allergy: "private answer" }];
  const result = await reader.read(transaction, staff, { clientId: client.uid, category: "intakes", version: 2 }, "server-correlation",
    async () => ({ data: answers, recordIds: ["submitted-2"] }));
  assert.equal(result, answers);
  assert.equal(events[0]?.action, "health.read");
  assert.equal(events[0]?.targetId, "client-a/intakes");
  assert.deepEqual(events[0]?.recordIds, ["submitted-2"]);
  assert.equal(events[0]?.version, 2);
  assert.equal(events[0]?.dietitianId, dietitian.uid);
  assert.equal(JSON.stringify(events).includes("private answer"), false);
});

it("returns no health result when authorization or audit persistence fails", async () => {
  const { access } = fixture();
  let loaded = false;
  const reader = new AuditedHealthReadService(access, {
    appendInTransaction() { throw new AuditUnavailableError(); },
  });
  const load = async () => { loaded = true; return { data: "private data" }; };
  const target = { clientId: client.uid, category: "weight-history" as const, recordId: "weight-1" };
  await assert.rejects(reader.read({} as Transaction, otherClient, target, "request-1", load), PrivateRecordAuthorizationError);
  assert.equal(loaded, false);
  for (const actor of [staff, admin]) {
    await assert.rejects(reader.read({} as Transaction, actor, target, "request-2", load), PrivateRecordAuthorizationError);
    assert.equal(loaded, false);
  }
  await assert.rejects(reader.read({} as Transaction, dietitian, target, "request-3", load), AuditUnavailableError);
  assert.equal(loaded, true);
});

it("registers Support Chat audit actions and target types, and marks chat documents for the legacy routes", () => {
  for (const action of ["chat.conversation_created", "chat.message_sent", "chat.messages_read", "chat.read",
    "chat.inbox_viewed"] as const) assert(auditActions.includes(action));
  const appended: Record<string, unknown>[] = [];
  const writer = new FirestoreAuditWriter({ collection: () => ({ doc: () => ({ id: "audit-1" }) }) } as never);
  const transaction = { create: (_reference: unknown, data: Record<string, unknown>) => appended.push(data) } as never;
  for (const targetType of ["support_chat", "support_chat_inbox"] as const) {
    writer.appendInTransaction(transaction, { actor: staff, action: "chat.inbox_viewed", outcome: "succeeded",
      targetType, targetId: staff.uid, correlationId: "request-1" });
  }
  assert.deepEqual(appended.map(event => event.target_type), ["support_chat", "support_chat_inbox"]);
  assert.throws(() => writer.appendInTransaction(transaction, { actor: staff, action: "chat.read", outcome: "succeeded",
    targetType: "chat_message" as never, targetId: "client-a", correlationId: "request-1" }), /Invalid audit metadata/);
  assert.equal(isSupportChatRecord({ kind: "support_chat" }), true);
  for (const data of [undefined, {}, { kind: "direct" }, { participant_ids: ["client-a"] }]) {
    assert.equal(isSupportChatRecord(data), false);
  }
});
