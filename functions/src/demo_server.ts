import { randomUUID } from "node:crypto";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { DocumentData, getFirestore, Timestamp } from "firebase-admin/firestore";
import { createFitnepDependencies } from "./api_factory";
import { ClientAssignmentAlreadyExistsError } from "./client_assignment_service";
import type { AuthenticatedUser, UserRole } from "./domain";
import { enrollmentPrograms } from "./enrollment_programs";
import { createNotificationApp } from "./http_app";
import { saveOnboarding } from "./client_measurement_setup";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "./privacy_policy_acceptance";
import { FirestorePrivacyPreferencesRepository } from "./firestore_privacy_preferences_repository";
import { parseRecord } from "./private_records";
import { startWorkflowRecovery } from "./workflow_delivery";

// This runner is deliberately emulator-only: it cannot seed a live project.
for (const name of ["FIREBASE_AUTH_EMULATOR_HOST", "FIRESTORE_EMULATOR_HOST"]) {
  if (!/^(127\.0\.0\.1|localhost):\d+$/.test(process.env[name] ?? "")) {
    throw new Error(`${name} must point to a local emulator.`);
  }
}
const firebase = initializeApp({ projectId: "demo-fitnep" });
const auth = getAuth(firebase);
const db = getFirestore(firebase);

const dependencies = createFitnepDependencies(auth, db);

async function seedAccount(uid: string, role: UserRole, displayName: string): Promise<AuthenticatedUser> {
  try {
    await auth.getUser(uid);
  } catch (error) {
    if ((error as { code?: string }).code !== "auth/user-not-found") throw error;
    await auth.createUser({
      uid,
      email: `${uid}@fitnep.test`,
      password: "FitnepDemo123!",
      displayName,
    });
  }
  await auth.setCustomUserClaims(uid, { role });
  const identity = await auth.updateUser(uid, { emailVerified: true });
  const account = await dependencies.accounts.provision(identity);
  if (account.role !== role || account.account_status !== "active") {
    throw new Error(`Demo account ${uid} must be an active ${role}.`);
  }
  return { uid, role, displayName: account.full_name, emailVerified: true, roleRevision: account.role_revision };
}

async function seedNutrition(clientId: string, dietitian: AuthenticatedUser, shareWithDietitian = false) {
  const planId = `${clientId}-sample-plan`;
  const planPath = `diet_plans/${planId}`;
  const now = Timestamp.now();
  const yesterday = Timestamp.fromMillis(now.toMillis() - 86_400_000);
  const first = {
    title: "Demo: One-day meal plan",
    description: "Breakfast: Oats and banana.\nLunch: Rice, lentils and greens.\nDinner: Vegetable soup and toast.",
    dietitian_name: dietitian.displayName ?? "Demo Dietitian", foods: [], status: "published", version: 1,
  };
  const latest = {
    ...first,
    description: "Breakfast: Oats, banana and yogurt.\nLunch: Rice, lentils and greens.\nDinner: Vegetable soup and toast.",
    version: 2,
  };
  const scope = { plan_id: planId, client_id: clientId, dietitian_id: dietitian.uid,
    saved_by_id: dietitian.uid, saved_by_name: first.dietitian_name };
  const recordPath = `client_records/${clientId}/nutrition-records`;
  const documents: Record<string, DocumentData> = {
    [planPath]: {
      ...latest, client_id: clientId, assigned_by_id: dietitian.uid, assigned_by_role: "dietitian",
      revision: 2, published: latest, created_at: yesterday, updated_at: now, published_at: now,
    },
    [`${planPath}/versions/1`]: { ...first, ...scope, created_at: yesterday },
    [`${planPath}/versions/2`]: { ...latest, ...scope, created_at: now },
    [`${recordPath}/demo-breakfast`]: {
      ...parseRecord("nutrition-records", { food_name: "Demo: Oats and banana", calories: 320 }), recorded_at: yesterday,
    },
    [`${recordPath}/demo-lunch`]: {
      ...parseRecord("nutrition-records", { food_name: "Demo: Rice, lentils and greens", calories: 480 }), recorded_at: now,
    },
  };
  if (shareWithDietitian) {
    documents[`privacy_acceptances/${clientId}`] = {
      policy_version: privacyPolicyVersion, accepted_at: now, age_at_acceptance: 30, guardian_consent_confirmed: false,
    };
    documents[`privacy_preferences/${clientId}`] = { share_nutrition_records: true, updated_at: now };
  }
  const references = Object.keys(documents).map(path => db.doc(path));
  await db.runTransaction(async transaction => {
    for (const snapshot of await transaction.getAll(...references)) {
      if (!snapshot.exists) transaction.create(snapshot.ref, documents[snapshot.ref.path]!);
    }
  });
}

/**
 * A real client accepts the privacy policy during registration and then
 * chooses what to share. The seeded clients need the same records, otherwise
 * the consent gate hides their intake, plans and consultations from the demo
 * dietitian and the app cannot save an intake at all.
 */
async function seedClientConsent(uid: string): Promise<void> {
  await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
    age: 21,
    privacy_policy_accepted: true,
    privacy_policy_version: privacyPolicyVersion,
    guardian_consent_confirmed: false,
  });
  await new FirestorePrivacyPreferencesRepository(db).updateSharing(uid, {
    shareNutritionRecords: true,
    shareMealAdherence: true,
    shareMealPhotos: true,
  });
}
async function main() {
  const admin = await seedAccount("demo-admin", "admin", "Demo Admin");
  const demoClient = await seedAccount("demo-client", "client", "Demo Client");
  await seedClientConsent("demo-client");
  await seedAccount("demo-staff", "staff", "Demo Staff");
  const demoDietitian = await seedAccount("demo-dietitian", "dietitian", "Demo Dietitian");
  await seedNutrition(demoClient.uid, demoDietitian, true);

  for (const [id, { name, durationMonths, price, features }] of Object.entries(enrollmentPrograms)) {
    await db.collection("package_catalog").doc(id).set({
      name, duration_days: durationMonths === null ? null : durationMonths * 30,
      duration_months: durationMonths, price_npr: price, features, active: true,
    });
    await db.collection("packages").doc(id).set({
      name, duration_months: durationMonths, price, feature_description: features.join("\n"), is_active: true,
      created_at: Timestamp.now(), created_by: "demo-admin", created_by_name: "Demo Admin",
      request_id: `demo-catalog-${id}`,
    });

    // Use the demo client's verified checkout to exercise goal completion.
    if (durationMonths === null) continue;
    const client = await seedAccount(`demo-${id}-client`, "client", `Demo ${name} Client`);
    const dietitian = await seedAccount(`demo-${id}-dietitian`, "dietitian", `Demo ${name} Dietitian`);
    await saveOnboarding(db, client, { status: "skipped" });
    const membership = await dependencies.packageService.select(
      client.uid, id, `demo-membership-${id}`, client,
    );
    await dependencies.packageService.verifyManually(admin, membership.id, `DEMO-${id.toUpperCase()}`);
    try {
      await dependencies.clientAssignmentService.assign(
        admin, client.uid, dietitian.uid, randomUUID(), { onlyIfMissing: true },
      );
    } catch (error) {
      if (!(error instanceof ClientAssignmentAlreadyExistsError)) throw error;
    }
    await seedNutrition(client.uid, dietitian, true);
  }
  const recovery = startWorkflowRecovery(db, auth);
  const api = createNotificationApp({
    ...dependencies, manualVerificationEnabled: true, recoverCommittedEvents: recovery.drain,
    health: {
      buildSha: "0".repeat(40),
      checkReady: async () => { await db.doc("_runtime/health").get(); },
    },
  });
  const server = api.listen(3000, "127.0.0.1", () => {
    console.log("Free FitNEP demo ready at http://127.0.0.1:3000. No real money is processed.");
  });
  const close = () => {
    recovery.stop();
    server.close(() => { void deleteApp(firebase).finally(() => process.exit(0)); });
  };
  process.once("SIGINT", close);
  process.once("SIGTERM", close);
}
void main().catch(error => { console.error("Could not start the local demo", error); process.exitCode = 1; });
