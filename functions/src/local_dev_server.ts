import { deleteApp, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";

import { createFitnepDependencies } from "./api_factory";
import { FirestorePlatformSessionService } from "./platform_sessions";
import { startWorkflowRecovery } from "./workflow_delivery";
import { createNotificationApp } from "./http_app";

/**
 * Local development backend.
 *
 * Runs the same Express API (`createNotificationApp`) that the Render backend
 * serves, but connects Firebase Admin to the local Auth and Firestore
 * emulators instead of production Firebase. No demo accounts are seeded and no
 * fake data is written — use your own test accounts through the app.
 *
 * Required environment variables (set before starting):
 *   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099
 *   FIRESTORE_EMULATOR_HOST=127.0.0.1:18080
 * Optional:
 *   FIREBASE_PROJECT_ID        (default: fitnep-88908)
 *   PORT                       (default: 3000)
 *   FITNEP_BUILD_SHA           (default: forty zeros)
 *   SESSION_IDLE_TIMEOUT_SECONDS (default: 900)
 *
 * The Firebase Admin SDK auto-detects FIREBASE_AUTH_EMULATOR_HOST and
 * FIRESTORE_EMULATOR_HOST and routes Auth/Firestore calls to the local
 * emulators instead of production Firebase.
 */
function start() {
  const projectId = process.env.FIREBASE_PROJECT_ID ?? "fitnep-88908";
  const port = Number(process.env.PORT ?? "3000");
  const idleTimeoutSeconds = Number(
    process.env.SESSION_IDLE_TIMEOUT_SECONDS ?? "900",
  );

  const firebase = initializeApp({ projectId });
  const auth = getAuth(firebase);
  const db = getFirestore(firebase);
  const dependencies = createFitnepDependencies(auth, db);
  const recovery = startWorkflowRecovery(
    db,
    auth,
    () => dependencies.privateRecordsStore.recoverPhotoUploads(),
  );

  const api = createNotificationApp({
    ...dependencies,
    recoverCommittedEvents: recovery.drain,
    platformSessions: new FirestorePlatformSessionService(
      db,
      dependencies.auditWriter,
      idleTimeoutSeconds,
    ),
    manualVerificationEnabled: false,
    health: {
      buildSha: process.env.FITNEP_BUILD_SHA ?? "0".repeat(40),
      checkReady: async () => {
        await db.doc("_runtime/health").get();
      },
    },
  });

  // Bind to all interfaces so the Android emulator (10.0.2.2) can reach it.
  const server = api.listen(port, "0.0.0.0", () => {
    console.log(
      `FitNEP local API listening on http://0.0.0.0:${port} (project: ${projectId})`,
    );
  });

  const close = () => {
    recovery.stop();
    server.close(() => {
      void deleteApp(firebase).finally(() => process.exit(0));
    });
  };
  process.once("SIGINT", close);
  process.once("SIGTERM", close);
}

try {
  start();
} catch (error) {
  console.error("Could not start the local API", error);
  process.exitCode = 1;
}
