import type { Firestore } from "firebase-admin/firestore";
import { FirestorePrivacyAcceptanceStore, privacyPolicyVersion } from "./privacy_policy_acceptance";

/**
 * Accepts the current privacy policy for one seeded demo client, replacing an
 * older acceptance. Emulator builds of the app skip the privacy step, so without
 * this a demo client saved under an earlier version could read but never save.
 * Only `demo_server.ts`, which refuses to run outside the emulators, may use it.
 * It never changes what the client chose to share.
 */
export async function acceptCurrentPolicyForDemoClient(db: Firestore, uid: string): Promise<void> {
  await new FirestorePrivacyAcceptanceStore(db).recordForClient(uid, {
    age: 21,
    privacy_policy_accepted: true,
    privacy_policy_version: privacyPolicyVersion,
    guardian_consent_confirmed: false,
  });
}
