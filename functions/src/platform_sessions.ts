import { createHash, randomBytes } from "node:crypto";
import { DocumentSnapshot, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";

import { AuditWriter } from "./audit";
import { AuthenticationError } from "./auth";
import { AuthenticatedUser } from "./domain";
import { hasValidPrivacyAcceptance } from "./privacy_policy_acceptance";
import { accountFrom } from "./account_service";

export const platformSessionHeader = "X-FitNEP-Session";
export const defaultIdleTimeoutSeconds = 15 * 60;

/**
 * A deletion-only session lets a client who has not accepted the current
 * privacy policy delete their own step history, and nothing else. It has its
 * own header and collection, so no normal session check can ever accept it.
 */
export const deletionSessionHeader = "X-FitNEP-Deletion-Session";
export const deletionSessionSeconds = 5 * 60;
/** Deleting for good needs a fresh sign-in, not one left open on a phone. */
export const recentSignInSeconds = 15 * 60;

export interface DeletionSessionView {
  uid: string;
  session_id: string;
  scope: "delete_step_history";
  expires_at: string;
}

export interface PlatformSessionView {
  uid: string;
  role: AuthenticatedUser["role"];
  role_version: number;
  expires_at: string;
  ready: true;
  permissions: { audit_read: boolean; payments_verify: boolean; plans_review: boolean };
}

export interface PlatformSessionService {
  start(actor: AuthenticatedUser, correlationId: string): Promise<PlatformSessionView & { session_id: string }>;
  /** `acceptanceRequired: false` skips only the current privacy policy; every other session check stays. */
  verify(actor: AuthenticatedUser, sessionId: string | undefined,
    options?: { acceptanceRequired?: boolean }): Promise<PlatformSessionView>;
  activity(actor: AuthenticatedUser, sessionId: string | undefined): Promise<PlatformSessionView>;
  end(actor: AuthenticatedUser, sessionId: string | undefined, correlationId: string): Promise<void>;
  startDeletion(actor: AuthenticatedUser, correlationId: string): Promise<DeletionSessionView>;
  verifyDeletion(actor: AuthenticatedUser, sessionId: string | undefined): Promise<void>;
}

export class FirestorePlatformSessionService implements PlatformSessionService {
  constructor(
    private readonly firestore: Firestore,
    private readonly audit: AuditWriter,
    private readonly idleTimeoutSeconds = defaultIdleTimeoutSeconds,
    private readonly now = () => new Date(),
  ) {
    if (!Number.isSafeInteger(idleTimeoutSeconds) || idleTimeoutSeconds < 1 || idleTimeoutSeconds > 86_400) {
      throw new Error("The session idle timeout must be between 1 and 86400 seconds.");
    }
  }

  start(actor: AuthenticatedUser, correlationId: string) {
    assertReady(actor);
    const context = this.context(actor);
    const reference = this.firestore.collection("platform_sessions").doc(randomBytes(32).toString("base64url"));
    return this.firestore.runTransaction(async transaction => {
      const account = await this.assertCurrentReadiness(transaction, actor);
      const previous = (await transaction.get(context)).data();
      if (previous?.closed === true) throw endedSession();
      if (previous?.session_id !== undefined) {
        const oldReference = this.session(previous.session_id);
        const old = (await transaction.get(oldReference)).data();
        if (!old || old.uid !== actor.uid || old.auth_time !== actor.authTime || old.revoked_at !== null ||
            !(old.expires_at instanceof Timestamp) || !(old.last_activity_at instanceof Timestamp) ||
            old.expires_at.toMillis() <= this.now().getTime()) throw endedSession();
        if (this.matchesAuthority(actor, old)) {
          return { ...this.view(actor, old.expires_at), session_id: previous.session_id as string };
        }
        // Rotate an OPEN context after an authority change. No background
        // refresh can extend its expiry, resurrect logout, or reuse the old ID.
        transaction.update(oldReference, { revoked_at: Timestamp.fromDate(this.now()) });
        transaction.create(reference, { ...old, role: actor.role, role_version: actor.roleVersion ?? 0,
          audit_read: actor.permissions?.auditRead === true,
          payments_verify: actor.permissions?.paymentsVerify === true,
          plans_review: actor.permissions?.plansReview === true, revoked_at: null });
        transaction.update(context, { session_id: reference.id });
        this.audit.appendInTransaction(transaction, { actor, action: "session.started", targetType: "account",
          targetId: actor.uid, outcome: "succeeded", correlationId });
        return { ...this.view(actor, old.expires_at), session_id: reference.id };
      }
      const createdAt = Timestamp.fromDate(this.now());
      const expiresAt = Timestamp.fromMillis(createdAt.toMillis() + this.idleTimeoutSeconds * 1000);
      transaction.create(reference, {
        uid: actor.uid, role: actor.role, role_version: actor.roleVersion ?? 0,
        auth_time: actor.authTime, created_at: createdAt, last_activity_at: createdAt,
        expires_at: expiresAt, revoked_at: null,
        audit_read: actor.permissions?.auditRead === true,
        payments_verify: actor.permissions?.paymentsVerify === true,
        plans_review: actor.permissions?.plansReview === true,
      });
      transaction.create(context, { session_id: reference.id, closed: false });
      this.recordClientActivity(transaction, account, createdAt);
      this.audit.appendInTransaction(transaction, {
        actor, action: "session.started", targetType: "account", targetId: actor.uid,
        outcome: "succeeded", correlationId,
      });
      this.audit.appendInTransaction(transaction, {
        actor, action: "auth.login", targetType: "account", targetId: actor.uid,
        outcome: "succeeded", correlationId,
      });
      return { ...this.view(actor, expiresAt), session_id: reference.id };
    });
  }

  verify(actor: AuthenticatedUser, sessionId: string | undefined, { acceptanceRequired = true } = {}) {
    return this.firestore.runTransaction(async transaction => {
      const session = await this.read(transaction, actor, sessionId, acceptanceRequired);
      return this.view(actor, session.expires_at);
    });
  }

  activity(actor: AuthenticatedUser, sessionId: string | undefined) {
    return this.firestore.runTransaction(async transaction => {
      const session = await this.read(transaction, actor, sessionId);
      const now = this.now().getTime();
      // Regular requests never renew expiry; the human-activity endpoint is throttled.
      if (now - session.last_activity_at.toMillis() < 60_000) {
        return this.view(actor, session.expires_at);
      }
      const expiresAt = Timestamp.fromMillis(now + this.idleTimeoutSeconds * 1000);
      const activityAt = Timestamp.fromMillis(now);
      transaction.update(this.session(sessionId), {
        last_activity_at: activityAt, expires_at: expiresAt,
      });
      this.recordClientActivity(transaction, session.account, activityAt);
      return this.view(actor, expiresAt);
    });
  }

  end(actor: AuthenticatedUser, sessionId: string | undefined, correlationId: string) {
    return this.firestore.runTransaction(async transaction => {
      const reference = this.session(sessionId);
      const data = (await transaction.get(reference)).data();
      if (data?.uid !== actor.uid || data.auth_time !== actor.authTime) throw endedSession();
      const context = this.context(actor);
      await transaction.get(context);
      if (data.revoked_at !== null) return;
      transaction.update(reference, { revoked_at: Timestamp.fromDate(this.now()) });
      transaction.set(context, { session_id: reference.id, closed: true });
      this.audit.appendInTransaction(transaction, {
        actor, action: "session.ended", targetType: "account", targetId: actor.uid,
        outcome: "succeeded", correlationId,
      });
    });
  }

  /**
   * At most one per sign-in. Asking again returns the same session with the
   * same expiry; once it has expired only a new sign-in can start another.
   */
  startDeletion(actor: AuthenticatedUser, correlationId: string): Promise<DeletionSessionView> {
    assertReady(actor);
    assertDeletionClient(actor);
    const context = this.context(actor);
    return this.firestore.runTransaction(async transaction => {
      await this.assertCurrentReadiness(transaction, actor, false);
      const [login, acceptance, existing] = await Promise.all([
        transaction.get(context),
        transaction.get(this.firestore.collection("privacy_acceptances").doc(actor.uid)),
        transaction.get(this.deletionSession(context.id)),
      ]);
      if (login.get("closed") === true) throw endedSession();
      if (hasValidPrivacyAcceptance(acceptance.data())) {
        throw new AuthenticationError("Use your normal session: the current privacy policy is accepted.", 403);
      }
      const now = this.now().getTime();
      const view = (session_id: string, expiresAt: Timestamp): DeletionSessionView => ({ uid: actor.uid, session_id,
        scope: "delete_step_history", expires_at: expiresAt.toDate().toISOString() });
      if (existing.exists) {
        const data = existing.data()!;
        if (!this.isOpenDeletionSession(actor, data, now)) throw endedSession();
        return view(data.session_id, data.expires_at);
      }
      if (now - actor.authTime! * 1000 > recentSignInSeconds * 1000) {
        throw new AuthenticationError("Sign in again before deleting your step history.", 401, undefined,
          "recent-sign-in-required");
      }
      const sessionId = randomBytes(32).toString("base64url");
      const expiresAt = Timestamp.fromMillis(now + deletionSessionSeconds * 1000);
      transaction.create(existing.ref, { session_id: sessionId, uid: actor.uid, auth_time: actor.authTime,
        role_version: actor.roleVersion ?? 0, created_at: Timestamp.fromMillis(now), expires_at: expiresAt });
      this.audit.appendInTransaction(transaction, { actor, action: "session.started", targetType: "account",
        targetId: actor.uid, status: "deletion_only", outcome: "succeeded", correlationId });
      return view(sessionId, expiresAt);
    });
  }

  /** Call only for the client's own step-history deletion; the route still checks ownership. */
  verifyDeletion(actor: AuthenticatedUser, sessionId: string | undefined): Promise<void> {
    assertReady(actor);
    assertDeletionClient(actor);
    const context = this.context(actor);
    return this.firestore.runTransaction(async transaction => {
      await this.assertCurrentReadiness(transaction, actor, false);
      const [login, session] = await Promise.all([
        transaction.get(context), transaction.get(this.deletionSession(context.id)),
      ]);
      const data = session.data();
      if (login.get("closed") === true || !data || data.session_id !== sessionId ||
          !this.isOpenDeletionSession(actor, data, this.now().getTime())) throw endedSession();
    });
  }

  private isOpenDeletionSession(actor: AuthenticatedUser, data: FirebaseFirestore.DocumentData, now: number) {
    return typeof data.session_id === "string" && data.uid === actor.uid && data.auth_time === actor.authTime &&
      data.role_version === (actor.roleVersion ?? 0) &&
      data.expires_at instanceof Timestamp && data.expires_at.toMillis() > now;
  }

  private deletionSession(contextId: string) {
    return this.firestore.collection("platform_deletion_sessions").doc(contextId);
  }

  private async read(transaction: Transaction, actor: AuthenticatedUser, sessionId: string | undefined,
    acceptanceRequired = true) {
    const account = await this.assertCurrentReadiness(transaction, actor, acceptanceRequired);
    const data = (await transaction.get(this.session(sessionId))).data();
    if (data?.uid !== actor.uid || data.auth_time !== actor.authTime ||
      data.revoked_at !== null || !(data.expires_at instanceof Timestamp) ||
      !(data.last_activity_at instanceof Timestamp) || data.expires_at.toMillis() <= this.now().getTime()) {
      throw endedSession();
    }
    if (!this.matchesAuthority(actor, data)) {
      throw new AuthenticationError("Your account permissions changed.", 401, undefined, "session-authority-changed");
    }
    return { account, expires_at: data.expires_at, last_activity_at: data.last_activity_at };
  }

  private async assertCurrentReadiness(transaction: Transaction, actor: AuthenticatedUser, acceptanceRequired = true) {
    assertReady(actor);
    const account = await transaction.get(this.firestore.collection("users").doc(actor.uid));
    const current = accountFrom(actor.uid, account.data());
    if (current.account_status !== "active" || current.role !== actor.role || current.role_revision !== actor.roleRevision) {
      throw new AuthenticationError("Your account permissions changed.", 401, undefined, "session-authority-changed");
    }
    const lock = (await transaction.get(this.firestore.collection("platform_login_state").doc(actor.uid))).data();
    if (lock?.locked_until !== undefined && lock.locked_until !== null) {
      if (!(lock.locked_until instanceof Timestamp)) {
        throw new AuthenticationError("The account login state needs attention.", 503);
      }
      if (lock.locked_until.toMillis() > this.now().getTime()) {
        throw new AuthenticationError("This account is temporarily locked. Try again later.", 403);
      }
    }
    if (actor.role === "client" && acceptanceRequired) {
      const acceptance = (await transaction.get(this.firestore.collection("privacy_acceptances").doc(actor.uid))).data();
      if (!hasValidPrivacyAcceptance(acceptance)) {
        throw new AuthenticationError("Complete the current privacy onboarding before continuing.", 403);
      }
    }
    return account;
  }

  private recordClientActivity(transaction: Transaction, account: DocumentSnapshot, activityAt: Timestamp) {
    if (account.get("role") !== "client") return;
    const previous = account.get("last_activity_at");
    if (previous instanceof Timestamp && previous.toMillis() >= activityAt.toMillis()) return;
    transaction.update(account.ref, { last_activity_at: activityAt });
  }

  private session(id: string | undefined) {
    if (typeof id !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(id)) throw endedSession();
    return this.firestore.collection("platform_sessions").doc(id);
  }

  private matchesAuthority(actor: AuthenticatedUser, data: FirebaseFirestore.DocumentData) {
    return data.role === actor.role && data.role_version === (actor.roleVersion ?? 0) &&
      data.audit_read === (actor.permissions?.auditRead === true) &&
      data.payments_verify === (actor.permissions?.paymentsVerify === true) &&
      (data.plans_review ?? (data.role === "admin")) === (actor.permissions?.plansReview === true);
  }

  private context(actor: AuthenticatedUser) {
    if (!Number.isSafeInteger(actor.authTime) || (actor.authTime ?? 0) < 1) throw endedSession();
    // ponytail: auth_time has second precision; the credential exchange can supply a unique login ID.
    const id = createHash("sha256").update(actor.uid + ":" + actor.authTime).digest("hex");
    return this.firestore.collection("platform_auth_contexts").doc(id);
  }

  private view(actor: AuthenticatedUser, expiresAt: Timestamp): PlatformSessionView {
    return {
      uid: actor.uid, role: actor.role, role_version: actor.roleVersion ?? 0,
      expires_at: expiresAt.toDate().toISOString(), ready: true,
      permissions: {
        audit_read: actor.permissions?.auditRead === true,
        payments_verify: actor.permissions?.paymentsVerify === true,
        plans_review: actor.permissions?.plansReview === true,
      },
    };
  }
}

function assertDeletionClient(actor: AuthenticatedUser) {
  if (actor.role !== "client") throw new AuthenticationError("Only a client can delete their step history.", 403);
}

function assertReady(actor: AuthenticatedUser) {
  if (actor.mustChangePassword === true || actor.emailVerified !== true) {
    throw new AuthenticationError("Complete account verification and the required password change first.", 403);
  }
  if (!Number.isSafeInteger(actor.authTime) || (actor.authTime ?? 0) < 1) throw endedSession();
}

function endedSession() {
  return new AuthenticationError("Your session ended. Sign in again.");
}
