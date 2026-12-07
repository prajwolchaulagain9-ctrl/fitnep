import { requirePermission } from "./authorization_policy";
import { createHash, randomUUID } from "node:crypto";
import { DocumentData, Firestore, Timestamp, Transaction } from "firebase-admin/firestore";
import { AuthenticatedUser } from "./domain";
import { FirestoreAuditWriter } from "./audit";

const day = 86_400_000;

export class PackageError extends Error {
  constructor(readonly statusCode: number, message: string) { super(message); }
}

export interface PackageRecord {
  id: string;
  name: string;
  duration_days: number | null;
  price_npr: number;
  features: string[];
  duration_months?: number | null;
}

export interface MembershipRecord {
  id: string;
  client_id: string;
  package: PackageRecord;
  status: "pending" | "active";
  created_at: string;
  start_at?: string;
  end_at?: string;
  payment_id?: string;
  checkout_token?: string;
  checkout_payment_id?: string;
  checkout_revision?: number;
}

export type EffectiveMembershipStatus =
  | "active"
  | "pending"
  | "scheduled"
  | "expired"
  | "inactive"
  | "none";

export function hasVerifiedPackage(status: EffectiveMembershipStatus | "unavailable"): boolean {
  return status === "active" || status === "scheduled" || status === "expired";
}

// Every selection/activation touches the same client guard. Firestore retries
// conflicting transactions, including concurrent activations of different IDs.
export class FirestorePackageService {
  constructor(private readonly db: Firestore, private readonly now = () => new Date()) {}

  async catalog(): Promise<PackageRecord[]> {
    const snapshot = await this.db.collection("package_catalog").where("active", "==", true).get();
    return snapshot.docs.map(doc => parsePackage(doc.id, doc.data())).sort((a, b) => a.price_npr - b.price_npr);
  }

  private async membershipRecords(uid: string, transaction?: Transaction) {
    const query = this.db.collection("package_memberships").where("client_id", "==", uid);
    const snapshot = transaction ? await transaction.get(query) : await query.get();
    return snapshot.docs.map(doc => doc.data() as MembershipRecord);
  }

  async memberships(uid: string, transaction?: Transaction) {
    return (await this.membershipRecords(uid, transaction)).map(member => this.toApi(member))
      .sort((a, b) => b.created_at.localeCompare(a.created_at));
  }

  async membershipsWithLegacy(uid: string) {
    const [current, legacy] = await Promise.all([
      this.memberships(uid),
      this.db.collection("customer_purchases").doc(uid).collection("purchases").get(),
    ]);
    const historical = legacy.docs.flatMap(doc => {
      if (doc.get("is_active") === false) return [];
      const start = doc.get("purchased_at");
      const end = doc.get("expires_at");
      const packageId = doc.get("package_id");
      const name = doc.get("package_name");
      const price = doc.get("price_paid");
      const months = doc.get("duration_months");
      const features = doc.get("feature_description");
      if (!(start instanceof Timestamp) || !(end instanceof Timestamp) || end.toMillis() <= start.toMillis() ||
          typeof packageId !== "string" || typeof name !== "string" || typeof price !== "number" ||
          !Number.isSafeInteger(months) || months < 1 || typeof features !== "string") return [];
      return [this.toApi({
        id: doc.id, client_id: uid, status: "active", created_at: start.toDate().toISOString(),
        start_at: start.toDate().toISOString(), end_at: end.toDate().toISOString(),
        package: { id: packageId, name, price_npr: price, duration_days: Math.ceil((end.toMillis() - start.toMillis()) / day),
          duration_months: months, features: [features] },
      })];
    });
    return [...current, ...historical].sort((a, b) => b.created_at.localeCompare(a.created_at));
  }

  /** Effective status including retained legacy purchases. */
  async assignmentStatus(uid: string, transaction?: Transaction, includePastPayment = false): Promise<EffectiveMembershipStatus> {
    let malformed = false;
    const memberships = (await this.membershipRecords(uid, transaction)).flatMap(member => {
      try {
        return [this.toApi(member)];
      } catch (error) {
        if (!includePastPayment || !(error instanceof PackageError) || error.statusCode !== 503) throw error;
        malformed = true;
        return [];
      }
    });
    if (memberships.some(member => member.status === "active")) return "active";

    const query = this.db.collection("customer_purchases").doc(uid).collection("purchases");
    const historical = transaction ? await transaction.get(query) : await query.get();
    let historicalStatus: EffectiveMembershipStatus = "none";
    for (const document of historical.docs) {
      if (document.get("is_active") === false) {
        if (historicalStatus === "none") historicalStatus = "inactive";
        continue;
      }
      const startsAt = document.get("purchased_at");
      const endsAt = document.get("expires_at");
      if (!(startsAt instanceof Timestamp) || !(endsAt instanceof Timestamp) ||
          endsAt.toMillis() <= startsAt.toMillis()) {
        if (includePastPayment) {
          malformed = true;
          continue;
        }
        throw new PackageError(503, "An existing membership needs attention.");
      }
      const now = this.now().getTime();
      if (startsAt.toMillis() <= now && now < endsAt.toMillis()) return "active";
      if (now < startsAt.toMillis()) historicalStatus = "scheduled";
      else if (historicalStatus === "none" || historicalStatus === "inactive") historicalStatus = "expired";
    }

    if (memberships.some(member => member.status === "scheduled")) return "scheduled";
    if (includePastPayment) {
      if (historicalStatus === "scheduled") return "scheduled";
      if (historicalStatus === "expired" || memberships.some(member => member.status === "expired")) return "expired";
    }
    if (memberships.some(member => member.status === "pending")) return "pending";
    if (memberships.some(member => member.status === "expired")) return "expired";
    if (malformed) throw new PackageError(503, "An existing membership needs attention.");
    return historicalStatus;
  }

  async membershipStatusForDisplay(
    uid: string, transaction?: Transaction, includePastPayment = false,
  ): Promise<EffectiveMembershipStatus | "unavailable"> {
    try {
      return await this.assignmentStatus(uid, transaction, includePastPayment);
    } catch (error) {
      if (error instanceof PackageError && error.statusCode === 503) return "unavailable";
      throw error;
    }
  }

  async pendingMemberships() {
    const snapshot = await this.db.collection("package_memberships").where("status", "==", "pending").get();
    return snapshot.docs.map(doc => this.toApi(doc.data() as MembershipRecord))
      .sort((a, b) => a.created_at.localeCompare(b.created_at));
  }

  async verifyManually(actor: AuthenticatedUser, membershipId: string, reference: string) {
    requirePermission(actor.role, "manage_business_settings");
    if (!/^[a-f0-9]{64}$/.test(membershipId) || reference.trim().length < 3 || reference.length > 200) {
      throw new PackageError(400, "A valid membership and verification reference are required.");
    }
    return this.activate(`manual_${membershipId}`, { membershipId, adminId: actor.uid, reference: reference.trim() });
  }

  async select(uid: string, packageId: string, requestId: string, auditActor?: AuthenticatedUser, correlationId = randomUUID()) {
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(packageId) || !/^[A-Za-z0-9_-]{16,128}$/.test(requestId)) {
      throw new PackageError(400, "A valid package and request ID are required.");
    }
    const id = createHash("sha256").update(`${uid}:${requestId}`).digest("hex");
    const membershipRef = this.db.collection("package_memberships").doc(id);
    const catalogRef = this.db.collection("package_catalog").doc(packageId);
    const managedCatalogRef = this.db.collection("packages").doc(packageId);
    const guardRef = this.db.collection("package_membership_guards").doc(uid);
    const retryRef = guardRef.collection("requests").doc(id);
    const record = await this.db.runTransaction(async tx => {
      const [existing, catalog, managedCatalog, guard, retry] = await Promise.all([
        tx.get(membershipRef), tx.get(catalogRef), tx.get(managedCatalogRef), tx.get(guardRef), tx.get(retryRef),
      ]);
      if (existing.exists) {
        const member = existing.data() as MembershipRecord;
        if (member.client_id !== uid || member.package.id !== packageId) {
          throw new PackageError(409, "This request ID was already used for another selection.");
        }
        return member;
      }
      if (retry.exists) {
        const member = (await tx.get(this.db.collection("package_memberships").doc(retry.get("membership_id")))).data() as MembershipRecord | undefined;
        if (!member || member.client_id !== uid || member.package.id !== packageId) {
          throw new PackageError(409, "This request ID was already used for another selection.");
        }
        return member;
      }
      const pendingId = guard.get("pending_id") as string | undefined;
      if (pendingId) {
        const pending = await tx.get(this.db.collection("package_memberships").doc(pendingId));
        if (pending.exists && pending.get("status") === "pending") {
          const member = pending.data() as MembershipRecord;
          if (member.package.id === packageId) {
            tx.create(retryRef, { membership_id: member.id });
            return member;
          }
          throw new PackageError(409, "You already have a package awaiting payment verification.");
        }
      }
      const active = await tx.get(this.db.collection("package_memberships")
        .where("client_id", "==", uid).where("status", "==", "active"));
      if (active.docs.some(doc => doc.get("package.duration_months") === null && doc.get("end_at") === undefined)) {
        throw new PackageError(409, "Complete your current goal-based program before choosing another package.");
      }
      const selectedCatalog = managedCatalog.exists ? managedCatalog : catalog;
      if (!selectedCatalog.exists || selectedCatalog.get(managedCatalog.exists ? "is_active" : "active") !== true) {
        throw new PackageError(409, "This package is no longer available. Refresh the catalog.");
      }
      const item = managedCatalog.exists
        ? parseManagedPackage(managedCatalog.id, managedCatalog.data()!)
        : parsePackage(catalog.id, catalog.data()!);
      const member: MembershipRecord = { id, client_id: uid, package: item, status: "pending",
        checkout_token: randomUUID(), created_at: this.now().toISOString() };
      tx.create(membershipRef, member);
      tx.set(guardRef, { pending_id: id, updated_at: member.created_at }, { merge: true });
      new FirestoreAuditWriter(this.db).appendInTransaction(tx, {
        actor: auditActor ?? { uid, role: "client" }, action: "membership.selected", targetType: "membership", targetId: id,
        clientId: uid, status: "pending", outcome: "succeeded", correlationId, operationId: requestId,
      });
      return member;
    });
    return this.toApi(record);
  }

  // Called exclusively by trusted payment processing, never by a mobile route.
  async activateVerifiedPayment(paymentId: string) {
    return this.activate(paymentId);
  }

  private async activate(paymentId: string, manual?: { membershipId: string; adminId: string; reference: string }) {
    const paymentRef = this.db.collection("payments").doc(paymentId);
    return this.db.runTransaction(async tx => {
      const payment = await tx.get(paymentRef);
      let data = payment.data();
      const membershipId = manual?.membershipId ?? data?.membership_id;
      if (typeof membershipId !== "string" || !/^[a-f0-9]{64}$/.test(membershipId)) {
        throw new PackageError(400, "Payment must reference a package membership.");
      }
      const membershipRef = this.db.collection("package_memberships").doc(membershipId);
      const snapshot = await tx.get(membershipRef);
      if (!snapshot.exists) throw new PackageError(404, "Membership not found.");
      const member = snapshot.data() as MembershipRecord;
      if (manual) {
        if (data && (data.method !== "manual" || data.membership_id !== membershipId || data.verification_reference !== manual.reference)) {
          throw new PackageError(409, "This membership already has a different manual verification record.");
        }
        data ??= {
          membership_id: membershipId, recipient_id: member.client_id,
          amount_npr: member.package.price_npr, currency: "NPR", status: "confirmed", verified: true,
          method: "manual", verified_by: manual.adminId, verification_reference: manual.reference,
          verified_at: this.now().toISOString(),
        };
      }
      const activated = await this.activateInTransaction(tx, member, paymentId, data);
      if (manual && !payment.exists) tx.create(paymentRef, data!);
      return activated;
    });
  }

  // Checkout calls this in the same transaction as the recorded review decision.
  async activateInTransaction(tx: Transaction, member: MembershipRecord, paymentId: string,
    data: DocumentData | undefined, queueAfterPaid = false) {
    parsePackage(member.package.id, member.package as unknown as Record<string, unknown>);
    if (!data || data.verified !== true || !["paid", "confirmed", "succeeded", "verified"].includes(data.status)) {
      throw new PackageError(409, "Payment has not been verified.");
    }
    if (data.recipient_id !== member.client_id || data.amount_npr !== member.package.price_npr || data.currency !== "NPR") {
      throw new PackageError(409, "Payment does not match the selected package.");
    }
    if (member.status === "active" && member.payment_id === paymentId) return this.toApi(member);
    if (member.status !== "pending") throw new PackageError(409, "Membership is already activated.");
    const guardRef = this.db.collection("package_membership_guards").doc(member.client_id);
    const [guard, active, historical] = await Promise.all([
      tx.get(guardRef),
      tx.get(this.db.collection("package_memberships").where("client_id", "==", member.client_id).where("status", "==", "active")),
      tx.get(this.db.collection("customer_purchases").doc(member.client_id).collection("purchases")),
    ]);
    if (queueAfterPaid && guard.get("pending_id") !== member.id) {
      throw new PackageError(409, "This payment no longer matches the current checkout.");
    }
    const now = this.now();
    const inputStart = data.membership_start_at === undefined ? now : new Date(data.membership_start_at);
    if (!Number.isFinite(inputStart.getTime()) || inputStart < now) {
      throw new PackageError(400, "The membership start must be a valid current or future date.");
    }
    const intervals = active.docs.map(doc => membershipInterval(doc.data() as MembershipRecord));
    if (intervals.some(interval => interval.end === Infinity)) {
      throw new PackageError(409, "Complete the current goal-based program before activating another package.");
    }
    for (const doc of historical.docs) {
      if (doc.get("is_active") === false) continue;
      const otherStart = doc.get("purchased_at");
      const otherEnd = doc.get("expires_at");
      if (!(otherStart instanceof Timestamp) || !(otherEnd instanceof Timestamp) || otherEnd.toMillis() <= otherStart.toMillis()) {
        throw new PackageError(503, "An existing membership needs attention before activation.");
      }
      intervals.push({ start: otherStart.toMillis(), end: otherEnd.toMillis() });
    }
    const start = new Date(queueAfterPaid
      ? intervals.reduce((latest, interval) => Math.max(latest, interval.end), inputStart.getTime())
      : inputStart.getTime());
    const end = member.package.duration_months === null ? null
      : member.package.duration_months === undefined
        ? new Date(start.getTime() + member.package.duration_days! * day)
        : addCalendarMonths(start, member.package.duration_months);
    if (intervals.some(interval => start.getTime() < interval.end && interval.start < (end?.getTime() ?? Infinity))) {
      throw new PackageError(409, "An active package already covers these dates.");
    }
    const activated: MembershipRecord = { ...member, status: "active", start_at: start.toISOString(),
      ...(end ? { end_at: end.toISOString() } : {}), payment_id: paymentId };
    tx.set(this.db.collection("package_memberships").doc(member.id), activated);
    tx.set(guardRef, { pending_id: guard.get("pending_id") === member.id ? null : (guard.get("pending_id") ?? null), updated_at: now.toISOString() }, { merge: true });
    return this.toApi(activated);
  }

  goalStatus(member: MembershipRecord) {
    if (member.package.duration_months !== null) throw new PackageError(409, "This is not a goal-based program.");
    return this.toApi(member).status;
  }

  completeGoalInTransaction(tx: Transaction, actor: AuthenticatedUser, member: MembershipRecord, correlationId: string) {
    requirePermission(actor.role, "manage_business_settings");
    const status = this.goalStatus(member);
    if (status === "expired") return this.toApi(member);
    if (status !== "active") throw new PackageError(409, "Only a started program can be completed.");
    const endedAt = this.now().toISOString();
    tx.update(this.db.doc(`package_memberships/${member.id}`), { end_at: endedAt });
    tx.set(this.db.doc(`package_membership_guards/${member.client_id}`), { updated_at: endedAt }, { merge: true });
    new FirestoreAuditWriter(this.db).appendInTransaction(tx, {
      actor, action: "membership.goal_completed", targetType: "membership", targetId: member.id,
      clientId: member.client_id, status: "goal_completed", outcome: "succeeded", correlationId,
    });
    return this.toApi({ ...member, end_at: endedAt });
  }

  private toApi(member: MembershipRecord) {
    const { checkout_token: _token, checkout_payment_id: _payment, checkout_revision: _revision, ...summary } = member;
    if (typeof member.created_at !== "string" || !Number.isFinite(Date.parse(member.created_at))) {
      throw new PackageError(503, "An existing membership needs attention.");
    }
    if (member.status === "pending") {
      return { ...summary, status: "pending" as const, days_remaining: 0 };
    }
    if (member.status !== "active" || typeof member.package?.id !== "string") {
      throw new PackageError(503, "An existing membership needs attention.");
    }
    parsePackage(member.package.id, member.package as unknown as Record<string, unknown>);
    const { start, end } = membershipInterval(member);
    const now = this.now().getTime();
    const status = now >= end ? "expired" : now < start ? "scheduled" : "active";
    const daysRemaining = end === Infinity ? null : status === "active" ? Math.ceil((end - now) / day)
      : status === "scheduled" ? Math.ceil((end - start) / day) : 0;
    return { ...summary, status, days_remaining: daysRemaining };
  }
}

function membershipInterval(member: MembershipRecord) {
  const start = Date.parse(member.start_at ?? "");
  const goalBased = member.package?.duration_months === null;
  const end = goalBased && member.end_at === undefined ? Infinity : Date.parse(member.end_at ?? "");
  if (!Number.isFinite(start) || Number.isNaN(end) || end < start || (!goalBased && end === start)) {
    throw new PackageError(503, "An existing membership needs attention.");
  }
  return { start, end };
}

function parsePackage(id: string, data: Record<string, unknown>): PackageRecord {
  const goalBased = data.duration_months === null;
  if (typeof data.name !== "string" || !data.name.trim() || data.name.length > 100 ||
      (goalBased ? data.duration_days !== null
        : !Number.isSafeInteger(data.duration_days) || Number(data.duration_days) < 1 || Number(data.duration_days) > 3650) ||
      typeof data.price_npr !== "number" || !Number.isFinite(data.price_npr) || data.price_npr <= 0 || data.price_npr > 1_000_000_000 ||
      !Array.isArray(data.features) || data.features.length === 0 || data.features.length > 100 ||
      !data.features.every(feature => typeof feature === "string" && feature.trim().length > 0 && feature.length <= 1000) ||
      (!goalBased && data.duration_months !== undefined && (!Number.isInteger(data.duration_months) || Number(data.duration_months) < 1 || Number(data.duration_months) > 120))) {
    throw new PackageError(503, "The package catalog needs attention. Please try again later.");
  }
  return { id, name: data.name.trim(), duration_days: goalBased ? null : Number(data.duration_days), price_npr: data.price_npr, features: data.features as string[], ...(data.duration_months === undefined ? {} : { duration_months: goalBased ? null : Number(data.duration_months) }) };
}

function parseManagedPackage(id: string, data: Record<string, unknown>): PackageRecord {
  return parsePackage(id, {
    name: data.name,
    duration_days: data.duration_months === null ? null : Number(data.duration_months) * 30,
    duration_months: data.duration_months,
    price_npr: data.price,
    features: typeof data.feature_description === "string" ? data.feature_description.split("\n").map(line => line.trim()).filter(Boolean) : [],
  });
}

export function addCalendarMonths(date: Date, months: number): Date {
  const targetMonth = date.getUTCMonth() + months;
  const targetYear = date.getUTCFullYear() + Math.floor(targetMonth / 12);
  const normalizedMonth = ((targetMonth % 12) + 12) % 12;
  const lastDay = new Date(Date.UTC(targetYear, normalizedMonth + 1, 0)).getUTCDate();
  return new Date(Date.UTC(
    targetYear, normalizedMonth, Math.min(date.getUTCDate(), lastDay),
    date.getUTCHours(), date.getUTCMinutes(), date.getUTCSeconds(), date.getUTCMilliseconds(),
  ));
}
