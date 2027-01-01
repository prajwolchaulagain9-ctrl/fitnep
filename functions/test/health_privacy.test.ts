import assert from "node:assert/strict";
import { it } from "node:test";
import { Transaction } from "firebase-admin/firestore";

import { AuditUnavailableError } from "../src/audit";
import { AuditedHealthReadService }
  from "../src/audited_health_reads";
import { AuthenticatedUser } from "../src/domain";
import { currentAssignedTeam, PrivateRecordAccessService, PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { defaultSharingChoices } from "../src/privacy_preferences_repository";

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

// Regression protection: body photos have their own consent. Only the client and the current dietitian may
// see them, never staff, admins or an earlier dietitian.
it("Given progress photos, when access is requested, then separate consent limits sharing to the owner and current dietitian", async () => {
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

// Regression protection: every health read must be recorded. If the audit entry cannot be saved, the data is
// not returned either.
it("Given a health request, when authorization or audit storage fails, then no result is returned", async () => {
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
