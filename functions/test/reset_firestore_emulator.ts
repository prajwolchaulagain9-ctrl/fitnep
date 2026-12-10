import assert from "node:assert/strict";

/**
 * Clears the Firestore emulator between tests. A workflow trigger from the
 * previous test can still hold a lock, which makes the emulator refuse the
 * reset with 409 and keep the old records, so that one answer is retried.
 */
export async function resetFirestoreEmulator(host: string, project = "demo-fitnep") {
  let reset: Response;
  let attempts = 0;
  do {
    reset = await fetch(`http://${host}/emulator/v1/projects/${project}/databases/(default)/documents`,
      { method: "DELETE" });
  } while (reset.status === 409 && ++attempts < 5);
  assert(reset.ok, `Firestore emulator reset failed with status ${reset.status}`);
}
