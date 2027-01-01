import { raw, Router, Request, Response, NextFunction } from "express";
import { checkIn, checkOut, createAttendanceException, decideExtraHours, listAttendanceExceptions,
  listAttendanceReview, listOwnAttendance, listStaffAttendance, readAttendanceHistory, resolveCheckout,
  revokeAttendanceException,
} from "./staff_attendance";
import { FollowUps } from "./follow_ups";
import { listClientFlags } from "./client_flags";
import { FieldPath, Timestamp, Transaction } from "firebase-admin/firestore";
import { PrivateRecordsStore } from "./private_records";
import { HealthReadTarget, healthAuditTarget } from "./audited_health_reads";
import { AuthenticatedUser, isUserRole } from "./domain";
import { Account, AccountInputError, FirestoreAccountService, FirestoreAuditStore, identifier, accountFrom,
  assignmentIncludesActor, getCurrentAssignment, sessionPayload } from "./account_service";
import { canReadWorkflowRecord, permissions, PermissionDeniedError, requirePermission } from "./authorization_policy";
import { endpointAccess } from "./endpoint_access";
import { listAssignedDietitianClients } from "./assigned_clients";
import { dietitianDashboardSummary } from "./dietitian_dashboard_summary";
import { dietitianTaskSummary } from "./dietitian_task_summary";
import { listPendingIntakeReviews } from "./pending_intake_reviews";
import { listAuditEvents } from "./audit_reader";
import { onboarding, saveOnboarding } from "./client_measurement_setup";
import { readClientOnboardingProgress, readOnboardingRecords } from "./client_onboarding_progress";
import { isScheduledMealDate, readClientMealAdherence, readDailyMeals, readMealReminderPlan,
  swapDailyFood, saveDailyMealStatus } from "./client_daily_meals";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { readBmiCheckIn, recordBmiCheckIn } from "./client_bmi_check_ins";
import { readMeasurementHistory } from "./client_measurement_history";
import { readWeightReminderSchedule, saveWeightReminderSchedule } from "./weight_reminders";
import { readClientEngagement } from "./client_engagement_read";
import { isWaterDate, logWaterIntake, readWaterIntake, undoWaterIntake } from "./water_intake";
import { readWaterTargetSettings, setWaterTarget } from "./water_targets";
import { readStepGoal, setStepGoal } from "./step_goals";
import { deleteActivityHistory, parseActivityRange, readActivityDays, saveActivityDays } from "./activity_days";
import { parseMealAdherenceRange, readMealAdherence } from "./meal_adherence_summary";
import { getConsultation, listConsultations, listDietitianConsultations, scheduleConsultation,
  updateConsultation } from "./consultation_scheduling";
import { NotificationWorkflowService } from "./notification_service";
import type { NotificationRepository } from "./notification_repository";
import { dietPlanSnapshot, dietPlanSubmission, isSavedPlanVersion, legacyPublishedSnapshot, PlanAlreadySubmittedError, planVersionSubmission, publicDietPlan, readPlanVersionAttribution, readPlanVersionDecisions, writeDietPlan } from "./diet_plan_workflow";
import { addPlanComment, listPlanComments, resolvePlanComment } from "./plan_comments";
import { assertCurrentReviewer, listPlanReviews } from "./plan_review";
import { ClientIntakeError } from "./client_intake_service";
import { parseIntake } from "./firestore_client_intake_repository";
import { clientFoodRestrictions, foodCatalog, foodOption } from "./meal_plan_foods";
import { searchFoodCatalogue } from "./food_catalogue";
import { discoverAlternatives } from "./approved_alternatives";
import { listApprovalConfiguration, listApprovalHistory, listClientApprovalHistory, readClientApprovalDecisions,
  setApprovalStatus } from "./food_alternative_approvals";
import { createCustomFood, listCustomFoods } from "./custom_foods";
import { createLibraryMeal, listLibraryMeals, parseMealId, setLibraryMealStatus,
  updateLibraryMeal } from "./meal_library";
import { createExchangeList, listExchangeLists, parseExchangeListId, setExchangeListStatus,
  updateExchangeList } from "./exchange_lists";
import { createPlanTemplate, deletePlanTemplate, duplicatePlanTemplate, getPlanTemplate, listPlanTemplates,
  parseTemplateId, updatePlanTemplate } from "./plan_templates";
import { cancelStaffShift, createStaffShift, listStaffShifts, listTeamSchedule, updateStaffShift } from "./staff_shifts";
import { FirestorePackageService, PackageError } from "./package_membership_service";
import { SupportChatEscalationService } from "./support_chat_escalation";
import { isSupportChatRecord } from "./support_chat";
import { publicSupportChatMessage, supportChatAttachmentExtensions, SupportChatMessageService } from "./support_chat_messages";
import { createQuickReply, deleteQuickReply, listQuickReplies, parseQuickReplyId, updateQuickReply } from "./support_chat_quick_replies";
import {
  SupportChatAttachmentDownloadService, supportChatAttachmentFilePath,
} from "./support_chat_attachment_download";
import { SupportChatAttachmentSendService } from "./support_chat_attachment_send";
import { maxSupportChatAttachmentBytes, type SupportChatAttachmentStorage } from "./support_chat_attachment_storage";
import { FirestoreAuditWriter } from "./audit";
import type { CheckoutPayments } from "./checkout_payments";

export class BackendUnavailableError extends Error {}
export function createRbacRouter(accounts?: FirestoreAccountService, audit?: FirestoreAuditStore,
  healthReads?: PrivateRecordsStore, payments?: Pick<CheckoutPayments, "listClientPayments">,
  notifications?: NotificationRepository, chatAttachmentStorage?: SupportChatAttachmentStorage): Router {
  const router = Router();
  const store = () => { if (!accounts) throw new BackendUnavailableError(); return accounts; };
  const actor = (response: Response) => response.locals.user as AuthenticatedUser;
  const body = (request: Request): Record<string, unknown> => {
    if (!request.body || typeof request.body !== "object" || Array.isArray(request.body)) throw new AccountInputError("Invalid request.");
    return request.body;
  };
  const cursor = (request: Request) => request.query.after === undefined ? undefined : identifier(request.query.after);
  const page = (items: { id: string }[]) => items.length === 50 ? items.at(-1)!.id : null;
  const health = () => { if (!healthReads) throw new BackendUnavailableError(); return healthReads; };
  const readHealth = <T>(response: Response, target: HealthReadTarget,
    load: (transaction: Transaction) => Promise<{ data: T; recordIds?: readonly string[] }>) => {
    response.locals.healthAuditTarget = healthAuditTarget(target);
    return health().readResource(actor(response), target, load, response.locals.correlationId);
  };
  router.get("/session", wrap(async (_request, response) => {
    response.json({ data: { ...sessionPayload(await store().get(actor(response).uid)),
      must_change_password: actor(response).mustChangePassword === true } });
  }));
  router.post("/authorization/check", wrap(async (request, response) => {
    const submitted = body(request);
    if (typeof submitted.permission !== "string" || !permissions.includes(submitted.permission as typeof permissions[number])) {
      throw new AccountInputError("Unknown permission.");
    }
    response.locals.access = { permission: submitted.permission, resource: "feature:" + submitted.permission };
    const user = actor(response);
    requirePermission(user.role, submitted.permission as typeof permissions[number], user.permissions?.auditRead,
      user.permissions?.paymentsVerify, user.permissions?.plansReview);
    response.json({ data: { allowed: true } });
  }));
  router.get("/profile/me", wrap(async (_request, response) => {
    const user = actor(response);
    const account = await store().ownProfile(user);
    if (account.role !== "client") {
      response.json({ data: { account } });
      return;
    }
    const profile = await store().firestore.doc(`users/${user.uid}`).get();
    response.json({ data: { account, onboarding: onboarding(profile.get("onboarding")) } });
  }));
  router.put("/profile/me/onboarding", wrap(async (request, response) => {
    const value = await saveOnboarding(store().firestore, actor(response), body(request));
    response.json({ data: { onboarding: value } });
  }));
  router.get("/onboarding/me", wrap(async (_request, response) => {
    const user = actor(response);
    if (user.role !== "client") throw new PermissionDeniedError();
    const progress = await readClientOnboardingProgress(store().firestore, user.uid);
    response.json({ data: { onboarding: progress } });
  }));
  router.get("/clients/:id/onboarding", wrap(async (request, response) => {
    const user = actor(response);
    const clientId = identifier(request.params.id);
    const accounts = store();
    const progress = await accounts.firestore.runTransaction(async transaction => {
      await accounts.assertAssigned(user, clientId, transaction);
      return readClientOnboardingProgress(accounts.firestore, clientId, { respectSharing: true, transaction });
    }, { readOnly: true });
    response.json({ data: { onboarding: progress } });
  }));
  router.get("/consultations/me", wrap(async (_request, response) => {
    const user = actor(response);
    if (user.role !== "client") throw new PermissionDeniedError();
    response.json({ data: { consultations: await listConsultations(store().firestore, user.uid) } });
  }));
  router.get("/dietitian/consultations", wrap(async (_request, response) => {
    response.json({ data: {
      consultations: await listDietitianConsultations(store().firestore, actor(response)),
    } });
  }));
  // Dietitian Home figures: counts only (D2b). The service refuses every other role.
  router.get("/dietitian/dashboard-summary", wrap(async (_request, response) => {
    const data = await dietitianDashboardSummary(store().firestore, actor(response), response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/dietitian/task-summary", wrap(async (_request, response) => {
    const data = await dietitianTaskSummary(store().firestore, actor(response), response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/dietitian/pending-intake-reviews", wrap(async (request, response) => {
    const data = await listPendingIntakeReviews(store().firestore, actor(response), request.query,
      response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/consultations/:id", wrap(async (request, response) => {
    const consultation = await getConsultation(store().firestore, actor(response),
      identifier(request.params.id));
    response.json({ data: { consultation } });
  }));
  router.get("/clients/:id/consultations", wrap(async (request, response) => {
    const user = actor(response);
    const clientId = identifier(request.params.id);
    const accounts = store();
    const consultations = await accounts.firestore.runTransaction(async transaction => {
      if (user.role === "dietitian") await accounts.assertAssigned(user, clientId, transaction);
      else if (user.role !== "admin") throw new PermissionDeniedError();
      return listConsultations(accounts.firestore, clientId, transaction);
    }, { readOnly: true });
    response.json({ data: { consultations } });
  }));
  router.post("/clients/:id/consultations", wrap(async (request, response) => {
    const user = actor(response);
    const clientId = identifier(request.params.id);
    if (user.role === "dietitian") await store().assertAssigned(user, clientId);
    const consultation = await scheduleConsultation(store().firestore, user, clientId, body(request));
    if (notifications) await new NotificationWorkflowService(notifications).consultationScheduled(user, {
      consultationId: consultation.id, clientId, scheduledAt: consultation.scheduled_at,
    });
    response.status(201).json({ data: { consultation } });
  }));
  router.patch("/consultations/:id", wrap(async (request, response) => {
    const user = actor(response);
    const consultation = await updateConsultation(store().firestore, user,
      identifier(request.params.id), body(request));
    if (notifications && consultation.status === "scheduled") {
      await new NotificationWorkflowService(notifications).consultationScheduled(user, {
        consultationId: consultation.id, clientId: consultation.client_id,
        scheduledAt: consultation.scheduled_at,
      });
    } else if (notifications && consultation.status === "cancelled") {
      const profile = await store().firestore.collection("users")
        .doc(consultation.client_id).get();
      const clientName = profile.get("full_name");
      const assignment = await getCurrentAssignment(store().firestore, consultation.client_id);
      await new NotificationWorkflowService(notifications).consultationCancelled(user, {
        consultationId: consultation.id, clientId: consultation.client_id,
        dietitianId: consultation.dietitian_id ?? assignment?.team.dietitianId ?? null,
        scheduledAt: consultation.scheduled_at,
        clientName: typeof clientName === "string" ? clientName : undefined,
      });
    }
    response.json({ data: { consultation } });
  }));
  router.patch("/profile/me", wrap(async (request, response) => {
    if (["role", "permissions", "account_status"].some(key => Object.hasOwn(body(request), key))) {
      response.locals.access = { permission: "manage_user_roles", resource: "own_account_permissions", recordId: actor(response).uid };
    }
    response.json({ data: { account: await store().editOwnProfile(actor(response), body(request)) } });
  }));
  router.get("/admin/users", wrap(async (request, response) => {
    const role = request.query.role;
    if (role !== undefined && !isUserRole(role)) throw new AccountInputError("Invalid role filter.");
    const { accounts: users, nextCursor } = await store().list(cursor(request), role);
    response.json({ data: { users, next_cursor: nextCursor } });
  }));
  router.get("/admin/users/:id", wrap(async (request, response) => {
    response.json({ data: { account: await store().get(identifier(request.params.id)) } });
  }));
  router.patch("/admin/users/:id", wrap(async (request, response) => {
    response.json({ data: { account: await store().change(actor(response), identifier(request.params.id), body(request)) } });
  }));
  router.get("/admin/clients", wrap(async (request, response) => {
    const { accounts: clients, nextCursor } = await store().list(cursor(request), "client");
    response.json({ data: { clients: await Promise.all(clients.map(client => clientView(store(), client))), next_cursor: nextCursor } });
  }));
  router.get("/admin/clients/:id", wrap(async (request, response) => {
    const client = await store().get(identifier(request.params.id));
    if (client.role !== "client") throw new AccountInputError("Client account not found.");
    response.json({ data: { client: await clientView(store(), client, payments) } });
  }));
  router.patch("/admin/clients/:id/status", wrap(async (request, response) => {
    const id = identifier(request.params.id);
    if ((await store().get(id)).role !== "client") throw new PermissionDeniedError();
    response.json({ data: { account: await store().change(actor(response), id, body(request)) } });
  }));
  router.put("/admin/clients/:id/assignment", wrap(async (request, response) => {
    await store().assign(actor(response), identifier(request.params.id), body(request));
    response.json({ data: { saved: true } });
  }));
  router.get("/admin/clients/:id/assignment", wrap(async (request, response) => {
    const id = identifier(request.params.id);
    const db = store().firestore;
    const assignment = await db.runTransaction(async transaction => {
      const current = await getCurrentAssignment(db, id, transaction, { includeInactiveClient: true });
      if (current) return { dietitian_id: current.team.dietitianId, staff_ids: current.team.teamMemberIds };
      const cleared = (await transaction.get(db.doc(`client_assignments/${id}`))).data();
      return cleared?.active === false && cleared.dietitian_id === null
        ? { dietitian_id: null, staff_ids: cleared.staff_ids ?? [] }
        : null;
    });
    response.json({ data: { assignment } });
  }));
  // Staff schedule (US56 Phase 1): staff read names and times; only admins manage it.
  router.get("/staff/shifts", wrap(async (request, response) => {
    const data = await listTeamSchedule(store().firestore, actor(response), request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/admin/staff-shifts", wrap(async (request, response) => {
    const data = await listStaffShifts(store().firestore, request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/admin/staff-shifts", wrap(async (request, response) => {
    const shift = await createStaffShift(store().firestore, actor(response), body(request),
      response.locals.correlationId);
    response.status(201).json({ data: { shift } });
  }));
  router.patch("/admin/staff-shifts/:id", wrap(async (request, response) => {
    const shift = await updateStaffShift(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: { shift } });
  }));
  router.post("/admin/staff-shifts/:id/cancel", wrap(async (request, response) => {
    const shift = await cancelStaffShift(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: { shift } });
  }));
  // Attendance (US56 Task 3A): staff record only their own; admins review and settle.
  router.get("/staff/attendance", wrap(async (request, response) => {
    const data = await listOwnAttendance(store().firestore, actor(response), request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/staff/attendance/check-in", wrap(async (request, response) => {
    const attendance = await checkIn(store().firestore, actor(response), body(request), response.locals.correlationId);
    response.json({ data: { attendance } });
  }));
  router.post("/staff/attendance/:id/check-out", wrap(async (request, response) => {
    const attendance = await checkOut(store().firestore, actor(response), request.params.id ?? "", body(request),
      response.locals.correlationId);
    response.json({ data: { attendance } });
  }));
  router.get("/admin/staff-attendance", wrap(async (request, response) => {
    const data = await listStaffAttendance(store().firestore, request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/admin/staff-attendance/review", wrap(async (request, response) => {
    const data = await listAttendanceReview(store().firestore, request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/admin/staff-attendance/:id/history", wrap(async (request, response) => {
    const data = await readAttendanceHistory(store().firestore, request.params.id ?? "", request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/admin/staff-attendance/:id/resolve-checkout", wrap(async (request, response) => {
    const attendance = await resolveCheckout(store().firestore, actor(response), request.params.id ?? "", body(request),
      response.locals.correlationId);
    response.json({ data: { attendance } });
  }));
  router.post("/admin/staff-attendance/:id/extra-hours", wrap(async (request, response) => {
    const attendance = await decideExtraHours(store().firestore, actor(response), request.params.id ?? "", body(request),
      response.locals.correlationId);
    response.json({ data: { attendance } });
  }));
  router.get("/admin/attendance-exceptions", wrap(async (request, response) => {
    const data = await listAttendanceExceptions(store().firestore, request.query);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/admin/attendance-exceptions", wrap(async (request, response) => {
    const exception = await createAttendanceException(store().firestore, actor(response), body(request),
      response.locals.correlationId);
    response.status(201).json({ data: { exception } });
  }));
  router.post("/admin/attendance-exceptions/:id/revoke", wrap(async (request, response) => {
    const exception = await revokeAttendanceException(store().firestore, actor(response), request.params.id ?? "",
      body(request), response.locals.correlationId);
    response.json({ data: { exception } });
  }));
  router.get("/admin/audit-logs", wrap(async (request, response) => {
    requirePermission(actor(response).role, "view_audit_logs");
    if (!audit) throw new BackendUnavailableError();
    const logs = await audit.list(cursor(request), request.query.record_id === undefined ? undefined : identifier(request.query.record_id));
    response.json({ data: { logs, next_cursor: page(logs) } });
  }));
  router.get("/admin/audit-events", wrap(async (request, response) => {
    if (!audit) throw new BackendUnavailableError();
    const events = await listAuditEvents(audit.firestore, request.query);
    response.set("Cache-Control", "no-store").json({ data: events });
  }));
  router.get("/clients/assigned", wrap(async (request, response) => {
    const user = actor(response);
    const after = cursor(request);
    const data = user.role === "dietitian"
      ? await listAssignedDietitianClients(store().firestore, user, request.query, after, response.locals.correlationId)
      : await store().assigned(user, after);
    response.json({ data });
  }));
  router.get("/clients/:id/profile", wrap(async (request, response) => {
    const user = actor(response); const id = identifier(request.params.id);
    await store().assertAssigned(user, id);
    const client = await store().get(id);
    if (client.role !== "client" || client.account_status !== "active") throw new PermissionDeniedError();
    response.json({ data: { client: { id, full_name: client.full_name, email: client.email } } });
  }));
  router.get("/food-catalogue", wrap(async (request, response) => {
    const custom = accounts ? await listCustomFoods(accounts.firestore, actor(response).uid) : [];
    response.json({ data: { foods: searchFoodCatalogue(request.query, custom) } });
  }));
  router.post("/food-catalogue/custom", wrap(async (request, response) => {
    const food = await createCustomFood(store().firestore, actor(response), body(request));
    response.status(201).json({ data: { food } });
  }));
  router.get("/staff/client-flags", wrap(async (_request, response) => {
    const data = await listClientFlags(store().firestore, actor(response), response.locals.correlationId);
    response.json({ data });
  }));
  router.get("/follow-ups", wrap(async (_request, response) => {
    const tasks = await new FollowUps(store()).list(actor(response));
    response.set("Cache-Control", "no-store").json({ data: { tasks } });
  }));
  router.post("/follow-ups/:id/complete", wrap(async (request, response) => {
    const data = await new FollowUps(store()).complete(actor(response), identifier(request.params.id));
    response.json({ data });
  }));
  router.get("/follow-ups/:clientId/options", wrap(async (request, response) => {
    const accounts = store();
    const data = await accounts.firestore.runTransaction(tx =>
      new FollowUps(accounts).options(actor(response), identifier(request.params.clientId), tx));
    response.json({ data });
  }));
  router.post("/follow-ups/:clientId", wrap(async (request, response) => {
    const id = await new FollowUps(store()).create(actor(response), identifier(request.params.clientId), body(request));
    response.status(201).json({ data: { id } });
  }));
  // Support Chat (Phase B4): the client and assigned staff; the service checks every request.
  const supportChat = () => { const db = store().firestore; return new SupportChatMessageService(db, new FirestoreAuditWriter(db)); };
  router.post("/support-chat/unread", wrap(async (request, response) => {
    const data = await supportChat().inboxForStaff(actor(response), request.body, response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/support-chat-quick-replies", wrap(async (_request, response) => {
    const quickReplies = await listQuickReplies(store().firestore, actor(response));
    response.json({ data: { quick_replies: quickReplies } });
  }));
  router.post("/support-chat-quick-replies", wrap(async (request, response) => {
    const { reply, created } = await createQuickReply(store().firestore, actor(response), body(request));
    response.status(created ? 201 : 200).json({ data: { quick_reply: reply } });
  }));
  router.patch("/support-chat-quick-replies/:id", wrap(async (request, response) => {
    const reply = await updateQuickReply(store().firestore, actor(response), parseQuickReplyId(request.params.id), body(request));
    response.json({ data: { quick_reply: reply } });
  }));
  router.post("/support-chat-quick-replies/:id/delete", wrap(async (request, response) => {
    await deleteQuickReply(store().firestore, actor(response), parseQuickReplyId(request.params.id), body(request));
    response.json({ data: { deleted: true } });
  }));
  const escalations = () => {
    const db = store().firestore;
    return new SupportChatEscalationService(db, new FirestoreAuditWriter(db));
  };
  router.get("/support-chat-escalations", wrap(async (_request, response) => {
    response.set("Cache-Control", "no-store").json({ data: { escalations: await escalations().inbox(actor(response)) } });
  }));
  router.get("/support-chat/:clientId/escalation", wrap(async (request, response) => {
    const escalation = await escalations().state(actor(response), identifier(request.params.clientId));
    response.set("Cache-Control", "no-store").json({ data: { escalation } });
  }));
  router.get("/support-chat/:clientId/escalation/audit", wrap(async (request, response) => {
    const records = await escalations().audit(actor(response), identifier(request.params.clientId));
    response.set("Cache-Control", "no-store").json({ data: { records } });
  }));
  for (const action of ["escalate", "resolve"] as const) {
    router.post(`/support-chat/:clientId/escalation/${action}`, wrap(async (request, response) => {
      await escalations().change(actor(response), identifier(request.params.clientId), action, request.body,
        response.locals.correlationId);
      response.json({ data: { updated: true } });
    }));
  }
  router.post("/support-chat/:clientId/escalation/in-progress", wrap(async (request, response) => {
    await escalations().markInProgress(actor(response), identifier(request.params.clientId));
    response.json({ data: { updated: true } });
  }));
  router.get("/support-chat/:clientId", wrap(async (request, response) => {
    const state = await supportChat().state(actor(response), identifier(request.params.clientId),
      response.locals.correlationId);
    response.json({ data: { support_chat: state } });
  }));
  router.get("/support-chat/:clientId/messages", wrap(async (request, response) => {
    const page = await supportChat().history(actor(response), identifier(request.params.clientId), request.query,
      response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data: page });
  }));
  router.post("/support-chat/:clientId/messages", wrap(async (request, response) => {
    const { message, created } = await supportChat()
      .send(actor(response), identifier(request.params.clientId), request.body, response.locals.correlationId);
    response.status(created ? 201 : 200).json({ data: { message: publicSupportChatMessage(message) } });
  }));
  router.patch("/support-chat/:clientId/messages/:messageId", wrap(async (request, response) => {
    await supportChat().changeMessage(actor(response), identifier(request.params.clientId),
      request.params.messageId!, request.body, response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data: { updated: true } });
  }));
  router.patch("/support-chat/:clientId/preferences", wrap(async (request, response) => {
    const preferences = await supportChat().changePreferences(actor(response), identifier(request.params.clientId),
      request.body, response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data: preferences });
  }));
  router.post("/support-chat/:clientId/receipts", wrap(async (request, response) => {
    const data = await supportChat().receipts(actor(response), identifier(request.params.clientId), request.body);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get(supportChatAttachmentFilePath, wrap(async (request, response) => {
    const db = store().firestore;
    const { bytes, details } = await new SupportChatAttachmentDownloadService(db, new FirestoreAuditWriter(db),
      chatAttachmentStorage).download(actor(response), identifier(request.params.clientId),
      request.params.messageId!, response.locals.correlationId);
    response.attachment(details.file_name).type(details.content_type).set({
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      "Content-Length": String(bytes.length),
    }).end(request.method === "HEAD" ? undefined : bytes);
  }));
  // Send raw bytes with the file's MIME type and an encodeURIComponent file name.
  // Keep the upload ID and payload identical when retrying.
  const attachmentTypes = Object.keys(supportChatAttachmentExtensions);
  router.post("/support-chat/:clientId/attachments",
    raw({ type: attachmentTypes, limit: maxSupportChatAttachmentBytes, inflate: false }),
    wrap(async (request, response) => {
      let fileName: string;
      try {
        fileName = decodeURIComponent(request.header("X-FitNep-File-Name") ?? "");
      } catch {
        throw new AccountInputError("Supply a valid attachment file name.");
      }
      const db = store().firestore;
      const { message, created } = await new SupportChatAttachmentSendService(db, new FirestoreAuditWriter(db),
        chatAttachmentStorage).send(actor(response), identifier(request.params.clientId), {
        requestId: request.header("X-FitNep-Upload-Id"), fileName,
        contentType: request.is(attachmentTypes), body: request.body,
      }, response.locals.correlationId);
      response.status(created ? 201 : 200).json({ data: { message: publicSupportChatMessage(message) } });
    }));
  // A dietitian's own reusable meals. Every path is scoped to the caller.
  router.get("/meal-library", wrap(async (request, response) => {
    const data = await listLibraryMeals(store().firestore, actor(response), request.query);
    response.json({ data });
  }));
  router.post("/meal-library", wrap(async (request, response) => {
    const meal = await createLibraryMeal(store().firestore, actor(response), body(request), response.locals.correlationId);
    response.status(201).json({ data: { meal } });
  }));
  router.patch("/meal-library/:id", wrap(async (request, response) => {
    const meal = await updateLibraryMeal(store().firestore, actor(response), parseMealId(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: { meal } });
  }));
  for (const [path, status] of [["archive", "archived"], ["restore", "active"]] as const) {
    router.post(`/meal-library/:id/${path}`, wrap(async (request, response) => {
      const meal = await setLibraryMealStatus(store().firestore, actor(response), parseMealId(request.params.id),
        status, body(request), response.locals.correlationId);
      response.json({ data: { meal } });
    }));
  }
  router.get("/food-alternative-approvals", wrap(async (request, response) => {
    response.json({ data: await listApprovalConfiguration(store(), actor(response), request.query) });
  }));
  router.get("/food-alternative-approvals/history", wrap(async (request, response) => {
    response.json({ data: await listApprovalHistory(store(), actor(response), request.query) });
  }));
  router.get("/food-alternative-approvals/client-history", wrap(async (request, response) => {
    response.json({ data: await listClientApprovalHistory(store(), actor(response), request.query) });
  }));
  router.get("/food-alternative-approvals/eligibility", wrap(async (request, response) => {
    response.json({ data: await readClientApprovalDecisions(store(), actor(response), request.query) });
  }));
  router.put("/food-alternative-approvals", wrap(async (request, response) => {
    if (Object.keys(request.query).length) throw new AccountInputError("Supply the approval change in the request body.");
    const approval = await setApprovalStatus(store(), actor(response), body(request));
    response.json({ data: { approval } });
  }));
  // A dietitian's own exchange lists (dietitian-chosen alternatives only).
  router.get("/exchange-lists", wrap(async (request, response) => {
    const data = await listExchangeLists(store().firestore, actor(response), request.query);
    response.json({ data });
  }));
  router.post("/exchange-lists", wrap(async (request, response) => {
    const list = await createExchangeList(store().firestore, actor(response), body(request),
      response.locals.correlationId);
    response.status(201).json({ data: { list } });
  }));
  router.patch("/exchange-lists/:id", wrap(async (request, response) => {
    const list = await updateExchangeList(store().firestore, actor(response), parseExchangeListId(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: { list } });
  }));
  for (const [path, status] of [["archive", "archived"], ["restore", "active"]] as const) {
    router.post(`/exchange-lists/:id/${path}`, wrap(async (request, response) => {
      const list = await setExchangeListStatus(store().firestore, actor(response),
        parseExchangeListId(request.params.id), status, body(request), response.locals.correlationId);
      response.json({ data: { list } });
    }));
  }
  // Shared plan templates: every dietitian reads and duplicates; only the
  // creator edits or deletes (enforced in plan_templates.ts).
  router.get("/plan-templates", wrap(async (request, response) => {
    const data = await listPlanTemplates(store().firestore, actor(response), request.query);
    response.json({ data });
  }));
  router.post("/plan-templates", wrap(async (request, response) => {
    const template = await createPlanTemplate(store().firestore, actor(response), body(request),
      response.locals.correlationId);
    response.status(201).json({ data: { template } });
  }));
  router.get("/plan-templates/:id", wrap(async (request, response) => {
    const template = await getPlanTemplate(store().firestore, actor(response), parseTemplateId(request.params.id));
    response.json({ data: { template } });
  }));
  router.patch("/plan-templates/:id", wrap(async (request, response) => {
    const template = await updatePlanTemplate(store().firestore, actor(response), parseTemplateId(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: { template } });
  }));
  router.post("/plan-templates/:id/duplicate", wrap(async (request, response) => {
    const template = await duplicatePlanTemplate(store().firestore, actor(response),
      parseTemplateId(request.params.id), body(request), response.locals.correlationId);
    response.status(201).json({ data: { template } });
  }));
  router.post("/plan-templates/:id/delete", wrap(async (request, response) => {
    const result = await deletePlanTemplate(store().firestore, actor(response), parseTemplateId(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data: result });
  }));
  router.get("/clients/:id/diet-plans", wrap(async (request, response) => {
    const id = identifier(request.params.id);
    const after = cursor(request);
    const data = await readHealth(response, { clientId: id, category: "diet-plans" }, async transaction => {
      const db = store().firestore;
      const owner = actor(response).role === "client";
      const { publicationAfter } = await readOnboardingRecords(db, id, transaction, true, false);
      const plans: NonNullable<ReturnType<typeof publicDietPlan>>[] = [];
      if (owner && publicationAfter === null) return { data: { plans, next_cursor: null } };
      const query = db.collection("diet_plans").where("client_id", "==", id).orderBy(FieldPath.documentId());
      let position = after;
      while (plans.length <= 50) {
        const rows = await transaction.get((position ? query.startAfter(position) : query).limit(51));
        for (const doc of rows.docs) {
          const plan = publicDietPlan(doc.id, doc.data(), owner, publicationAfter);
          if (plan) plans.push(plan);
        }
        if (rows.size < 51) break;
        position = rows.docs.at(-1)!.id;
      }
      const next = plans.length > 50 ? plans[49]!.id : null;
      const visible = plans.slice(0, 50);
      return { data: { plans: visible, next_cursor: next }, recordIds: visible.map(plan => plan.id) };
    });
    response.json({ data });
  }));
  router.post("/food-alternatives", wrap(async (request, response) => {
    const clientId = actor(response).uid;
    const { name, portion, food_id } = body(request);
    if (typeof name !== "string" || !name.trim() || name.length > 300) {
      throw new AccountInputError("Choose a planned food.");
    }
    const data = await readHealth(response, { clientId, category: "intakes", ownerOnly: true }, async transaction => {
      return { data: await discoverAlternatives(store().firestore, transaction, clientId, name, portion, food_id) };
    });
    response.json({ data });
  }));
  router.get("/clients/:id/daily-meals", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const date = request.query.date;
    if (date !== undefined && !isScheduledMealDate(date)) {
      throw new AccountInputError("Choose a valid meal date (YYYY-MM-DD).");
    }
    const data = await readHealth(response, { clientId, category: "diet-plans", ownerOnly: true }, async transaction => {
      const db = store().firestore;
      const schedule = request.query.scope === "plan"
        ? await readMealReminderPlan(db, transaction, clientId)
        : await readDailyMeals(db, transaction, clientId, date);
      return { data: schedule, recordIds: schedule.plan ? [schedule.plan.id] : [] };
    });
    response.json({ data });
  }));
  router.get("/dietitian/assigned-clients/:id/meal-adherence", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const date = request.query.date;
    if (date !== undefined && !isScheduledMealDate(date)) {
      throw new AccountInputError("Choose a valid meal date (YYYY-MM-DD).");
    }
    const data = await readHealth(response, { clientId, category: "meal-adherence" }, async transaction => {
      const db = store().firestore;
      const schedule = await readClientMealAdherence(db, transaction, clientId, date);
      return { data: schedule,
        recordIds: schedule.plan ? [`${schedule.plan.id}:${schedule.plan.version}`] : [] };
    });
    response.json({ data });
  }));
  router.post("/clients/:id/daily-meals/swaps", wrap(async (request, response) => {
    const db = store().firestore;
    const clientId = identifier(request.params.id);
    const data = await db.runTransaction(tx => swapDailyFood(db, tx, actor(response), clientId, body(request)));
    response.json({ data });
  }));
  router.put("/clients/:id/daily-meals", wrap(async (request, response) => {
    const data = await saveDailyMealStatus(store().firestore, actor(response), identifier(request.params.id), body(request),
      response.locals.correlationId);
    response.json({ data });
  }));
  router.get("/clients/:id/water-intake", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const date = request.query.date;
    if (date !== undefined && !isWaterDate(date)) {
      throw new AccountInputError("Choose a valid date (YYYY-MM-DD).");
    }
    const data = await readHealth(response, { clientId, category: "water-intake", ownerOnly: true }, async transaction => {
      return { data: await readWaterIntake(store().firestore, transaction, actor(response), clientId, date) };
    });
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/clients/:id/water-intake", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const data = await logWaterIntake(store().firestore, actor(response), clientId, body(request),
      response.locals.correlationId);
    response.status(data.already_recorded ? 200 : 201).json({ data });
  }));
  router.post("/clients/:id/water-intake/undo", wrap(async (request, response) => {
    const data = await undoWaterIntake(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data });
  }));
  router.get("/clients/:id/engagement", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const data = await readHealth(response, { clientId, category: "engagement", ownerOnly: true }, async transaction =>
      ({ data: await readClientEngagement(store().firestore, transaction, actor(response), clientId,
        response.locals.correlationId) }));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  // The client's own goal, whatever they share: the care team never reads or sets it.
  router.get("/clients/:id/step-goal", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const data = await readHealth(response, { clientId, category: "step-goal", ownerOnly: true }, async transaction =>
      ({ data: await readStepGoal(store().firestore, transaction, clientId) }));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.put("/clients/:id/step-goal", wrap(async (request, response) => {
    const data = await setStepGoal(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  // Daily step history. The client always reads their own; the assigned dietitian and staff only while it is shared.
  router.get("/clients/:id/activity-days", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const now = Date.now();
    const range = parseActivityRange(request.query, now);
    const data = await readHealth(response, { clientId, category: "activity-days" }, async transaction =>
      ({ data: await readActivityDays(store().firestore, transaction, clientId, range, now) }));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.put("/clients/:id/activity-days", wrap(async (request, response) => {
    const data = await saveActivityDays(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.delete("/clients/:id/activity-days", wrap(async (request, response) => {
    const data = await deleteActivityHistory(store().firestore, actor(response), identifier(request.params.id),
      response.locals.correlationId);
    response.set("Cache-Control", "no-store").json({ data });
  }));
  // The assigned dietitian sets the target and sees only the target, never the water the client logged.
  router.get("/dietitian/assigned-clients/:id/water-target", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const data = await readHealth(response, { clientId, category: "water-target" }, async transaction =>
      ({ data: await readWaterTargetSettings(store().firestore, transaction, clientId) }));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.put("/dietitian/assigned-clients/:id/water-target", wrap(async (request, response) => {
    const data = await setWaterTarget(store().firestore, actor(response), identifier(request.params.id),
      body(request), response.locals.correlationId);
    response.json({ data });
  }));
  router.get("/clients/:id/diet-plans/food-options", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const after = cursor(request);
    const db = store().firestore;
    const data = await readHealth(response, { clientId, category: "intakes" }, async transaction => {
      const intake = await clientFoodRestrictions(db, transaction, clientId);
      let query = db.collection(foodCatalog).orderBy(FieldPath.documentId());
      if (after) query = query.startAfter(after);
      const rows = await transaction.get(query.limit(50));
      const foods = rows.docs.map(doc => foodOption(doc, intake)).filter(food => food !== null);
      return { data: { foods, next_cursor: page(rows.docs) } };
    });
    response.json({ data });
  }));
  router.get("/clients/:id/weight-history", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const after = cursor(request);
    const data = await readHealth(response, { clientId, category: "weight-history" }, transaction =>
      readMeasurementHistory(store().firestore, transaction, clientId, after));
    response.json({ data });
  }));
  router.get("/clients/:id/meal-adherence", wrap(async (request, response) => {
    // Set first, so refusals and invalid requests are not cached either.
    response.set("Cache-Control", "no-store");
    const clientId = identifier(request.params.id);
    const now = Date.now();
    const range = parseMealAdherenceRange(request.query as Record<string, unknown>, now);
    const data = await readHealth(response, { clientId, category: "meal-adherence-summary" }, transaction =>
      readMealAdherence(store().firestore, transaction, clientId, range, now));
    response.json({ data });
  }));
  router.put("/clients/:id/weight-reminder-schedule", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const schedule = readWeightReminderSchedule(body(request));
    const data = await readHealth(response, { clientId, category: "weight-history", ownerOnly: true }, async transaction => {
      await saveWeightReminderSchedule(store().firestore, transaction, clientId, schedule);
      return { data: { saved: true } };
    });
    response.json({ data });
  }));
  router.get("/clients/:id/bmi-check-in-schedule", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const data = await readHealth(response, { clientId, category: "bmi-check-ins", ownerOnly: true }, async transaction => {
      const data = await readBmiCheckIn(store().firestore, transaction, clientId);
      return { data, recordIds: data.schedule ? [data.schedule.plan_id] : [] };
    });
    response.json({ data });
  }));
  router.put("/clients/:id/bmi-check-ins/:cycle", wrap(async (request, response) => {
    const clientId = identifier(request.params.id);
    const cycle = identifier(request.params.cycle);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(cycle)) throw new AccountInputError("Invalid BMI check-in date.");
    const input = body(request);
    const data = await readHealth(response, { clientId, category: "bmi-check-ins", recordId: cycle, ownerOnly: true }, async transaction => {
      await recordBmiCheckIn(store().firestore, transaction, actor(response), cycle, input, response.locals.correlationId);
      return { data: { saved: true } };
    });
    response.json({ data });
  }));
  const savePlan = async (request: Request, response: Response) => {
    const planId = request.params.planId === undefined ? undefined : identifier(request.params.planId);
    const input = body(request);
    const clientId = identifier(request.params.id);
    try {
      const plan = await writeDietPlan(store().firestore, actor(response), clientId, planId, input, response.locals.correlationId);
      response.status(planId ? 200 : 201).json({ data: { plan } });
    } catch (error) {
      if (input.action !== "submit" || error instanceof AccountInputError || error instanceof ClientIntakeError ||
          error instanceof PermissionDeniedError || error instanceof PlanAlreadySubmittedError) throw error;
      console.error("Could not confirm diet plan submission", { correlationId: response.locals.correlationId });
      response.status(503).json({ code: "plan-submission-unavailable", error: "Unable to confirm the submission. Check the current plan status before trying again." });
    }
  };
  router.post("/clients/:id/diet-plans", wrap(savePlan));
  router.patch("/clients/:id/diet-plans/:planId", wrap(savePlan));
  router.get("/admin/plan-reviews", wrap(async (_request, response) => {
    response.set("Cache-Control", "no-store").json({ data: await listPlanReviews(store().firestore, actor(response)) });
  }));
  router.get("/admin/plan-reviews/:planId", wrap(async (request, response) => {
    const planId = identifier(request.params.planId);
    const db = store().firestore;
    const doc = await db.collection("diet_plans").doc(planId).get();
    if (!doc.exists) throw new PermissionDeniedError("The requested plan is unavailable.");
    const clientId = identifier(doc.get("client_id"));
    const data = await readHealth<Record<string, unknown>>(response,
      { clientId, category: "diet-plans", recordId: planId }, async transaction => {
      const current = await transaction.get(doc.ref);
      const user = actor(response);
      await assertCurrentReviewer(db, transaction, user);
      const assignment = await getCurrentAssignment(db, clientId, transaction);
      if (!current.exists || current.get("client_id") !== clientId ||
          !["submitted", "returned", "approved", "published"].includes(current.get("status")) || !assignment ||
          !assignmentIncludesActor(user, assignment)) {
        throw new PermissionDeniedError("The requested plan is unavailable for review.");
      }
      const intakeSnapshot = await transaction.get(db.doc(`client_intakes/${clientId}`));
      let allergies: string[] = [];
      if (intakeSnapshot.exists && intakeSnapshot.get("status") !== "draft" &&
          (intakeSnapshot.get("client_id") ?? clientId) === clientId) {
        try {
          allergies = parseIntake(clientId, intakeSnapshot.data()).allergies;
        } catch {
          // A malformed legacy intake must not hide an otherwise valid review.
        }
      }
      const saved = current.data()!;
      return { data: {
        plan: { ...publicDietPlan(planId, saved, false), client_id: clientId },
        is_author: (saved.saved_by_id ?? saved.assigned_by_id) === user.uid,
        client_name: assignment.client.full_name || assignment.client.email || "Client",
        dietitian_name: typeof current.get("dietitian_name") === "string" && current.get("dietitian_name")
          ? current.get("dietitian_name")
          : assignment.dietitian.full_name || assignment.dietitian.email || "Dietitian",
        allergies, acknowledged_warnings: planWarningList(saved),
      }, recordIds: [planId] };
    });
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.get("/diet-plans/:id/comments", wrap(async (request, response) => {
    const planId = identifier(request.params.id);
    const db = store().firestore;
    const plan = await db.collection("diet_plans").doc(planId).get();
    if (!plan.exists) throw new PermissionDeniedError();
    const clientId = identifier(plan.get("client_id"));
    const data = await readHealth(response, { clientId, category: "diet-plans", recordId: planId },
      async transaction => ({ data: await listPlanComments(db, transaction, planId, clientId) }));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  router.post("/diet-plans/:id/comments", wrap(async (request, response) => {
    const data = await addPlanComment(store().firestore, actor(response),
      identifier(request.params.id), body(request));
    response.set("Cache-Control", "no-store").status(201).json({ data });
  }));
  router.patch("/diet-plans/:id/comments/:commentId", wrap(async (request, response) => {
    const data = await resolvePlanComment(store().firestore, actor(response),
      identifier(request.params.id), identifier(request.params.commentId), body(request));
    response.set("Cache-Control", "no-store").json({ data });
  }));
  const versionPath = "/diet-plans/:id/versions/:version?";
  router.get(versionPath, wrap(async (request, response) => {
    requirePermission(actor(response).role, "manage_diet_plans");
    const planId = identifier(request.params.id);
    const version = planVersionNumber(request.params.version);
    const after = planVersionNumber(request.query.after);
    const ref = store().firestore.collection("diet_plans").doc(planId);
    const parent = await ref.get();
    if (!parent.exists) throw new PermissionDeniedError();
    const clientId = identifier(parent.get("client_id"));
    const data = await readHealth<Record<string, unknown>>(response,
      { clientId, category: "diet-plans", recordId: planId, version }, async transaction => {
      const current = (await transaction.get(ref)).data();
      if (!current || current.client_id !== clientId) throw new PermissionDeniedError();
      const versions = ref.collection("versions");
      const legacy = legacyPublishedSnapshot(current);
      if (version !== undefined) {
        const stored = (await transaction.get(versions.doc(String(version)))).data();
        const snapshot = stored && isSavedPlanVersion(stored) ? stored : undefined;
        const visible = snapshot ?? (legacy?.version === version ? legacy : undefined);
        if (!visible) throw new PermissionDeniedError("The requested version is unavailable.");
        const [attribution] = await readPlanVersionAttribution(transaction, ref, clientId, [visible]);
        return { data: { diet_plan: {
          ...dietPlanSnapshot(planId, visible), ...attribution,
          ...dietPlanSubmission(snapshot, actor(response), planId, clientId),
        } } };
      }
      let query = versions.orderBy("version", "desc");
      if (after !== undefined) query = query.startAfter(after);
      const limit = legacy ? 49 : 50;
      const rows = await transaction.get(query.limit(limit));
      const next = rows.size === limit ? rows.docs.at(-1)!.get("version") as number : null;
      const entries = rows.docs.map(doc => doc.data()).filter(isSavedPlanVersion);
      if (legacy && (after === undefined || legacy.version < after) && (next === null || legacy.version >= next) &&
          !entries.some(snapshot => snapshot.version === legacy.version)) {
        entries.push(legacy);
        entries.sort((first, second) => second.version - first.version);
      }
      const [attributions, reviews] = await Promise.all([
        readPlanVersionAttribution(transaction, ref, clientId, entries),
        readPlanVersionDecisions(transaction, ref, clientId, entries),
      ]);
      const history = entries.map((doc, index) => {
        const { version, status, created_at, revision_reason, previous_version } = dietPlanSnapshot(planId, doc);
        const review = reviews[index];
        const submission = planVersionSubmission(planId, clientId, doc);
        return { version, status, created_at,
          ...(revision_reason === undefined ? {} : { revision_reason }),
          ...(previous_version === undefined ? {} : { previous_version }),
          ...attributions[index],
          ...submission,
          ...(review ? { review } : {}) };
      });
      return { data: { versions: history, next_cursor: next === null ? null : String(next) },
        recordIds: history.map(snapshot => String(snapshot.version)) };
    });
    response.json({ data });
  }));
  router.post("/diet-plans/:id/versions/:version/restore", wrap(async (request, response) => {
    const planId = identifier(request.params.id);
    const version = planVersionNumber(request.params.version)!;
    const db = store().firestore;
    const plan = await db.collection("diet_plans").doc(planId).get();
    if (!plan.exists) throw new PermissionDeniedError();
    const result = await writeDietPlan(db, actor(response), identifier(plan.get("client_id")), planId,
      body(request), response.locals.correlationId, version);
    response.status(201).json({ data: result });
  }));
  // Saved versions are read-only. This middleware keeps the 405 explicit
  // without registering an "all methods" route that has no policy entry.
  router.use((request, response, next) => {
    if (!/^\/diet-plans\/[^/]+\/versions(?:\/[^/]+)?\/?$/.test(request.path)) return next();
    if (request.method === "GET" || request.method === "HEAD") return next();
    response.set("Allow", "GET, HEAD").status(405)
      .json({ code: "method-not-allowed", error: "Saved plan versions are read-only and cannot be deleted." });
  });
  router.get("/diet-plans/:id", wrap(async (request, response) => {
    const doc = await store().firestore.collection("diet_plans").doc(identifier(request.params.id)).get();
    if (!doc.exists) throw new PermissionDeniedError("The requested plan is unavailable to this account.");
    const clientId = identifier(doc.get("client_id"));
    const plan = await readHealth(response, { clientId, category: "diet-plans", recordId: doc.id }, async transaction => {
      const current = await transaction.get(doc.ref);
      if (!current.exists || current.get("client_id") !== clientId) throw new PermissionDeniedError();
      const user = actor(response);
      const owner = user.role === "client";
      const { publicationAfter } = await readOnboardingRecords(store().firestore, clientId, transaction, true, false);
      const plan = publicDietPlan(current.id, current.data()!, owner, publicationAfter);
      if (!plan) throw new PermissionDeniedError("The requested plan is unavailable to this account.");
      // Staff open the client's review screen from this plan, whichever layout it uses.
      const visible = user.role === "staff" ? { ...plan, client_id: clientId } : plan;
      const version = current.get("latest_submission_version");
      if (user.role === "client" || !Number.isSafeInteger(version) || version < 1) return { data: visible };
      const submitted = await transaction.get(doc.ref.collection("versions").doc(String(version)));
      return { data: { ...visible, ...dietPlanSubmission(submitted.data(), user, doc.id, clientId) } };
    });
    response.json({ data: { diet_plan: plan } });
  }));
  const messageClient = async (data: Record<string, unknown>, transaction?: Transaction): Promise<string> => {
    if (data.client_id !== undefined) return identifier(data.client_id);
    const participants = [...new Set(Array.isArray(data.participant_ids) ? data.participant_ids : [data.sender_id, data.recipient_id])]
      .filter(value => value !== undefined).map(identifier);
    const clients: string[] = [];
    for (const id of participants) {
      const reference = store().firestore.collection("users").doc(id);
      const account = accountFrom(id, (transaction ? await transaction.get(reference) : await reference.get()).data());
      if (account.role === "client") clients.push(id);
    }
    if (clients.length !== 1) throw new PermissionDeniedError("The conversation has no unambiguous client owner.");
    return clients[0]!;
  };
  for (const [path, collection, key] of [
    ["tasks", "tasks", "task"], ["payments", "payments", "payment"],
    ["conversations", "conversations", "conversation"], ["messages", "messages", "message"],
  ]) {
    router.get("/" + path + "/:id", wrap(async (request, response) => {
      const user = actor(response);
      const doc = await store().firestore.collection(collection!).doc(identifier(request.params.id)).get();
      const data = doc.data();
      // Support Chat documents are served only by the Support Chat service, never by these routes.
      if (path === "tasks" && data?.kind === "follow_up") {
        await store().assertAssigned(user, identifier(data.client_id));
      }
      if (!data || isSupportChatRecord(data) ||
        !canReadWorkflowRecord(user, path as "payments" | "tasks" | "messages" | "conversations", data)) {
        throw new PermissionDeniedError("The record is outside this account.");
      }
      const project = (record: Record<string, unknown>) => {
        const safe: Record<string, unknown> = { id: doc.id };
        for (const field of ["title", "description", "body", "message", "last_message", "sender_name",
          "status", "priority", "due_at", "created_at", "sent_at", "amount", "amount_npr", "currency", "payment_method", "paid_at"]) {
          if (record[field] !== undefined) safe[field] = record[field] instanceof Timestamp ? record[field].toDate().toISOString() : record[field];
        }
        return safe;
      };
      const clinical = path === "messages" || path === "conversations";
      let safe = clinical ? undefined : project(data);
      if (clinical) {
        const clientId = await messageClient(data);
        safe = await readHealth(response, { clientId, category: "messages", recordId: doc.id }, async transaction => {
          const current = (await transaction.get(doc.ref)).data();
          if (!current || isSupportChatRecord(current) ||
            !canReadWorkflowRecord(user, path as "messages" | "conversations", current) ||
            await messageClient(current, transaction) !== clientId) throw new PermissionDeniedError();
          return { data: project(current) };
        });
      }
      response.json({ data: { [key!]: safe } });
    }));
  }
  return router;
}
function planWarningList(data: Record<string, unknown>) {
  const warnings: { day: number | null; meal: string | null; food: string; conflict: string; reason: string | null }[] = [];
  const add = (food: Record<string, unknown>, day: number | null, meal: string | null) => {
    const acknowledgements = Array.isArray(food.acknowledgements) ? food.acknowledgements : [];
    for (const entry of acknowledgements) {
      if (entry && typeof entry === "object" && typeof (entry as Record<string, unknown>).conflict === "string" &&
          typeof (entry as Record<string, unknown>).reason === "string") {
        warnings.push({ day, meal, food: typeof food.name === "string" ? food.name : "Food",
          conflict: (entry as Record<string, unknown>).conflict as string,
          reason: (entry as Record<string, unknown>).reason as string });
      }
    }
    const acknowledgement = food.acknowledgement as Record<string, unknown> | undefined;
    if (acknowledgement && typeof acknowledgement === "object") {
      const tags = [acknowledgement.allergens, acknowledgement.restrictions]
        .flatMap(values => Array.isArray(values) ? values.filter(value => typeof value === "string") : []);
      warnings.push({ day, meal, food: typeof food.name === "string" ? food.name : "Food",
        conflict: tags.join(", ") || "Food warning",
        reason: typeof acknowledgement.reason === "string" ? acknowledgement.reason : null });
    }
  };
  if (Array.isArray(data.days)) {
    for (const [index, day] of data.days.entries()) {
      if (!day || typeof day !== "object") continue;
      const number = Number.isSafeInteger((day as Record<string, unknown>).day)
        ? (day as Record<string, unknown>).day as number : index + 1;
      const meals = (day as Record<string, unknown>).meals;
      if (!Array.isArray(meals)) continue;
      for (const meal of meals) {
        if (!meal || typeof meal !== "object") continue;
        const fields = meal as Record<string, unknown>;
        const type = typeof fields.title === "string" ? fields.title : typeof fields.type === "string"
          ? fields.type.replaceAll("_", " ").replace(/\b[a-z]/g, char => char.toUpperCase()) : null;
        const foods = fields.foods ?? fields.items;
        if (!Array.isArray(foods)) continue;
        for (const food of foods) if (food && typeof food === "object") {
          add(food as Record<string, unknown>, number, type);
        }
      }
    }
  }
  if (Array.isArray(data.food_items)) for (const food of data.food_items) {
    if (food && typeof food === "object") add(food as Record<string, unknown>, null, null);
  }
  if (Array.isArray(data.foods)) for (const food of data.foods) {
    if (food && typeof food === "object") add(food as Record<string, unknown>, null, null);
  }
  return warnings;
}

function planVersionNumber(value: unknown) {
  if (value === undefined) return undefined;
  if (typeof value !== "string" || !/^[1-9][0-9]*$/.test(value) || !Number.isSafeInteger(Number(value))) {
    throw new AccountInputError("Invalid plan version.");
  }
  return Number(value);
}

function wrap(fn: (request: Request, response: Response) => Promise<void>) {
  return (request: Request, response: Response, next: NextFunction) => {
    void (async () => {
      // The registered route is server-owned. Recheck its policy even if an
      // incoming URL alias was missed by the app-level permission middleware.
      const access = endpointAccess(request.method, request.route.path);
      if (!access) throw new PermissionDeniedError("The endpoint has no authorization policy.");
      const user = response.locals.user as AuthenticatedUser;
      requirePermission(user.role, access.permission, user.permissions?.auditRead, user.permissions?.paymentsVerify,
        user.permissions?.plansReview);
      await fn(request, response);
    })().catch(next);
  };
}
/** Payment receipts first, then older client-profile entries that have no
 * receipt. Only receipts carry `source: "payment"`: they are real payment
 * records the app can open, while older entries stay display-only. */
export function mergePaymentHistory(
  receipts: readonly { id: string; created_at: string; amount_npr: number; status: string; package: { name: string } }[],
  legacy: readonly unknown[]) {
  const receiptIds = new Set(receipts.map(receipt => receipt.id));
  return [
    ...receipts.map(receipt => ({
      id: receipt.id, date: receipt.created_at, amount: receipt.amount_npr,
      status: receipt.status === "verified" ? "paid" : receipt.status, description: receipt.package.name,
      source: "payment" as const,
    })),
    ...legacy.filter(entry => !receiptIds.has((entry as { id?: unknown } | null)?.id as string)),
  ];
}
async function clientView(store: FirestoreAccountService, account: Account,
  payments?: Pick<CheckoutPayments, "listClientPayments">) {
  const db = store.firestore;
  const [profileSnapshot, assignment, memberships, receipts] = await Promise.all([
    db.doc(`client_profiles/${account.id}`).get(),
    getCurrentAssignment(db, account.id, undefined, { includeInactiveClient: true }),
    new FirestorePackageService(db).membershipsWithLegacy(account.id).catch(error => {
      if (error instanceof PackageError && error.statusCode === 503) return [];
      throw error;
    }),
    payments?.listClientPayments(account.id) ?? [],
  ]);
  const profile = profileSnapshot.data() ?? {};
  const businessProfile: Record<string, unknown> = {};
  for (const field of ["phone", "gender", "dateOfBirth", "address", "packageId", "packageName",
    "deactivatedAt", "deactivationReason", "totalAmountPaid", "outstandingAmount",
    "lastPaymentDate", "paymentHistory", "packageHistory"]) {
    if (profile[field] !== undefined) businessProfile[field] =
      profile[field] instanceof Timestamp ? profile[field].toDate().toISOString() : profile[field];
  }
  const current = memberships.find(member => member.status === "active") ??
    memberships.find(member => member.status === "scheduled") ??
    memberships.find(member => member.status === "pending");
  if (memberships.length) {
    businessProfile.packageId = current?.package.id ?? "";
    businessProfile.packageName = current?.package.name ?? "No current package";
    businessProfile.packageStatus = current?.status ?? "expired";
  }
  if (receipts.length) {
    businessProfile.paymentHistory = mergePaymentHistory(receipts,
      Array.isArray(profile.paymentHistory) ? profile.paymentHistory : []);
  }
  if (payments && memberships.length) {
    const terms = memberships.flatMap(member => member.start_at && (member.end_at || member.package.duration_months === null) ? [{
      packageId: member.package.id, packageName: member.package.name, startDate: member.start_at, endDate: member.end_at ?? null,
    }] : []);
    const legacy = Array.isArray(profile.packageHistory) ? profile.packageHistory : [];
    businessProfile.packageHistory = [
      ...terms,
      ...legacy.filter(entry => !terms.some(term => term.packageId === entry?.packageId && term.startDate === entry?.startDate)),
    ];
  }
  return { ...businessProfile, id: account.id, name: account.full_name, email: account.email,
    status: account.account_status, joinDate: account.created_at,
    deactivatedAt: account.deactivated_at, deactivationReason: account.deactivation_reason,
    ...(payments ? { onboardingProgress: await readClientOnboardingProgress(db, account.id, { respectSharing: true }) } : {}),
    assignedDietitianId: assignment?.team.dietitianId ?? "",
    assignedDietitianName: assignment ? assignment.dietitian.full_name || assignment.dietitian.email || assignment.dietitian.id : "" };
}
