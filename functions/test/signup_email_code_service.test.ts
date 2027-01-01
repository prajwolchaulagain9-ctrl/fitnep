import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";
import { HttpsError } from "firebase-functions/v2/https";

import { EmailCodeRecord, EmailCodeStore, EmailIdentity, SignupEmailCodeService } from "../src/signup_email_code_service";

class MemoryStore implements EmailCodeStore {
  records = new Map<string, EmailCodeRecord>();
  async mutate<T>(uid: string, change: (record: EmailCodeRecord | undefined) => {
    record: EmailCodeRecord | undefined;
    value: T;
  }): Promise<T> {
    const result = change(this.records.get(uid));
    if (result.record) this.records.set(uid, result.record);
    return result.value;
  }
}

const identity: EmailIdentity = { uid: "client-a", email: "client@example.com", emailVerified: false };
const errorCode = (code: string) => (error: unknown) => error instanceof HttpsError && error.code === code;

describe("Given a signup email code, when verification is attempted, then expiry, retry and single-use limits apply", () => {
  let store: MemoryStore;
  let service: SignupEmailCodeService;
  let time: number;
  let code: string;
  let verified: string[];
  let deliveryFails: boolean;
  let verificationFails: boolean;
  let deliveries: number;

  beforeEach(() => {
    store = new MemoryStore();
    time = 1_000_000;
    verified = [];
    deliveryFails = false;
    verificationFails = false;
    deliveries = 0;
    service = new SignupEmailCodeService(store, async (email, sentCode) => {
      assert.equal(email, identity.email);
      code = sentCode;
      deliveries++;
      if (deliveryFails) throw new Error("Private provider detail");
    }, async (account) => {
      if (verificationFails) throw new Error("Temporary Admin update failure");
      verified.push(account.uid);
    }, "test-secret-with-at-least-32-characters", () => time);
  });

  // The code proves who owns the address, so a database reader must not find it and nobody can use it twice.
  it("Given a signup request, when a six-digit code is delivered, then only a digest is stored and the code works once", async () => {
    assert.deepEqual(await service.send(identity), { resendAfterSeconds: 60 });
    assert.match(code, /^\d{6}$/);
    const stored = store.records.get(identity.uid)!;
    assert.notEqual(stored.digest, code);
    assert.equal(JSON.stringify(stored).includes(`\"${code}\"`), false);
    assert.deepEqual(await service.verify(identity, code), { verified: true });
    assert.deepEqual(verified, [identity.uid]);
    await assert.rejects(service.verify(identity, code), errorCode("invalid-argument"));
    assert.equal(verified.length, 1);
  });

  // Regression protection: an old e-mail must not verify an account, even with the right code.
  it("Given a signup code, when ten minutes pass, then verification fails", async () => {
    await service.send(identity);
    time += 600_000;
    await assert.rejects(service.verify(identity, code), errorCode("deadline-exceeded"));
    assert.equal(verified.length, 0);
  });

  // Six digits can be guessed with enough tries. Each failure is saved, and after five even the right code is
  // refused.
  it("Given five wrong signup attempts, when the correct code follows, then the failures persist and verification fails", async () => {
    await service.send(identity);
    const wrong = code === "000000" ? "000001" : "000000";
    for (let attempt = 0; attempt < 5; attempt++) {
      await assert.rejects(service.verify(identity, wrong), errorCode("invalid-argument"));
    }
    assert.equal(store.records.get(identity.uid)!.attempts, 5);
    await assert.rejects(service.verify(identity, code), errorCode("resource-exhausted"));
  });
});
