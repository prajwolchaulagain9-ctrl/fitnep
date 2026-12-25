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

  async list(actor: AuthenticatedUser) {
    const dietitian = actor.role === "dietitian";
    const clients = await this.db.collection("client_assignments")
      .where(dietitian ? "dietitian_id" : "staff_ids", dietitian ? "==" : "array-contains", actor.uid).get();
    const tasks = await Promise.all(clients.docs.map(row => this.db.runTransaction(async tx => {
      const assignment = await getCurrentAssignment(this.db, row.id, tx);
      if (!assignment || !assignmentIncludesActor(actor, assignment)) return [];
      await this.accounts.assertAssigned(actor, row.id, tx);
      const records = await tx.get(this.db.collection("tasks").where("client_id", "==", row.id)
        .where("status", "==", "open"));
      return records.docs.flatMap(doc => {
        const data = doc.data();
        if (data.kind !== "follow_up" || data.status !== "open" ||
            !(canComplete(actor, data) || data.created_by === actor.uid)) return [];
        return [{ id: doc.id, client_name: assignment.client.full_name || row.id,
          description: data.description, due_at: data.due_at, queue: data.queue,
          can_complete: canComplete(actor, data) }];
      });
    })));
    return tasks.flat().sort((a, b) => a.due_at.localeCompare(b.due_at));
  }

  complete(actor: AuthenticatedUser, id: string) {
    const ref = this.db.collection("tasks").doc(id);
    return this.db.runTransaction(async tx => {
      const task = (await tx.get(ref)).data();
      if (task?.kind !== "follow_up" || !canComplete(actor, task)) throw new PermissionDeniedError();
      await this.accounts.assertAssigned(actor, identifier(task.client_id), tx);
      if (task.status === "completed") return { completed_by: task.completed_by, completed_at: task.completed_at };
      if (task.status !== "open") throw new AccountInputError("Task is unavailable.");
      const result = { completed_by: actor.uid, completed_at: new Date().toISOString() };
      tx.update(ref, { status: "completed", ...result });
      return result;
    });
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

export function canComplete(actor: AuthenticatedUser, task: Record<string, unknown>) {
  return task.queue === "staff" ? actor.role === "staff" : task.assignee_id === actor.uid;
}
