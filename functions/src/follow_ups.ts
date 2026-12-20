import { randomUUID } from "node:crypto";
import { Transaction } from "firebase-admin/firestore";
import { AccountInputError, FirestoreAccountService, accountFrom, assignmentIncludesActor, getCurrentAssignment, identifier } from "./account_service";
import { PermissionDeniedError } from "./authorization_policy";
import { AuthenticatedUser } from "./domain";
import { FirestoreNotificationRepository } from "./firestore_notification_repository";
import { SupportChatService, toConversation } from "./support_chat";
import { FirestoreAuditWriter } from "./audit";

export function parseFollowUp(input: Record<string, unknown>) {
  const description = typeof input.description === "string" ? input.description.trim() : "";
  const due = input.due_at;
  const queue = input.queue === "staff";
  if (!description || description.length > 500 || typeof due !== "string" ||
      !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(due) ||
      !Number.isFinite(Date.parse(due)) || new Date(due).toISOString() !== due ||
      (queue ? input.assignee_id != null : input.queue != null) ||
      !["client", "chat"].includes(String(input.source)) || typeof input.source !== "string") {
    throw new AccountInputError("Invalid follow-up.");
  }
  return { description, due_at: due, source: input.source, queue: queue ? "staff" : null,
    assignee_id: queue ? null : identifier(input.assignee_id) };
}

export class FollowUps {
  constructor(private accounts: FirestoreAccountService) {}
  private get db() { return this.accounts.firestore; }

  async options(actor: AuthenticatedUser, client: string, tx: Transaction) {
    await this.accounts.assertAssigned(actor, client, tx);
    const assignment = (await getCurrentAssignment(this.db, client, tx))!;
    const staff = [];
    for (const uid of assignment.team.teamMemberIds) {
      const snapshot = await tx.get(this.db.collection("users").doc(uid));
      if (!snapshot.exists) continue;
      const user = accountFrom(uid, snapshot.data());
      if (user.role === "staff" && user.account_status === "active" &&
          assignmentIncludesActor({ uid, role: user.role, roleRevision: user.role_revision }, assignment)) {
        staff.push({ id: uid, name: user.full_name || uid });
      }
    }
    const dietitian = assignment.dietitian;
    return { queue: staff.length > 0, people: [{ id: dietitian.id, name: dietitian.full_name || dietitian.id }, ...staff] };
  }

  create(actor: AuthenticatedUser, client: string, body: Record<string, unknown>) {
    const fields = parseFollowUp(body);
    const ref = this.db.collection("tasks").doc();
    return this.db.runTransaction(async tx => {
      const options = await this.options(actor, client, tx);
      if (fields.queue ? !options.queue : !options.people.some(p => p.id === fields.assignee_id)) {
        throw new AccountInputError("Choose a current team member or available queue.");
      }
      if (fields.source === "chat") {
        await new SupportChatService(this.db, new FirestoreAuditWriter(this.db)).authorize(tx, actor, client, "read");
        toConversation(client, (await tx.get(this.db.collection("conversations").doc(client))).data());
      }
      const created_at = new Date().toISOString();
      if (fields.assignee_id) {
        await new FirestoreNotificationRepository(this.db).createManyInTransaction(tx, [{
          id: randomUUID(), recipientId: fields.assignee_id, type: "task", referenceId: ref.id,
          title: "New client follow-up", message: "Open your dashboard to review the assigned follow-up.",
          eventKey: "follow-up:" + ref.id, createdAt: created_at,
        }]);
      }
      tx.create(ref, { ...fields, kind: "follow_up", title: "Client follow-up", client_id: client,
        created_by: actor.uid, created_at, status: "open", completed_by: null, completed_at: null });
      return ref.id;
    });
  }
}
