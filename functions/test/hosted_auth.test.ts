import assert from "node:assert/strict";
import { it } from "node:test";
import request from "supertest";
import { Auth } from "firebase-admin/auth";
import { Firestore } from "firebase-admin/firestore";
import { mountHostedAuth } from "../src/hosted_auth";
import { AuthenticationError } from "../src/auth";

const auth = {} as Auth; const firestore = {} as Firestore;
const verifier = { verifyIdToken: async () => { throw new AuthenticationError("No test identity."); } };
const environment = { FIREBASE_WEB_API_KEY: "synthetic-public-project-key" };

// The answer must not tell a stranger whether an address has an account. A broken e-mail set-up is still
// reported, or nobody would notice it.
it("Given hosted recovery, when an address is submitted, then account existence stays private and configuration errors surface", async () => {
  for (const failure of ["EMAIL_NOT_FOUND", "USER_DISABLED"]) {
    const app = mountHostedAuth(auth, firestore, verifier, environment,
      async () => new Response(JSON.stringify({ error: { message: failure } }), { status: 400 }));
    const response = await request(app).post("/auth/recovery/request").send({ email: "synthetic@fitnep.test" }).expect(200);
    assert.deepEqual(response.body.data, { requested: true });
  }
  const app = mountHostedAuth(auth, firestore, verifier, environment,
    async () => new Response("{}", { status: 403 }));
  await request(app).post("/auth/recovery/request").send({ email: "synthetic@fitnep.test" }).expect(503);
});
// Reset codes must not appear in answers, and callers cannot choose a role or another person's account.
it("Given expired reset codes or unsupported payloads, when recovery runs, then requests fail without upstream details", async () => {
  const app = mountHostedAuth(auth, firestore, verifier, environment,
    async () => new Response(JSON.stringify({ error: { message: "EXPIRED_OOB_CODE" } }), { status: 400 }));
  const response = await request(app).post("/auth/recovery/verify").send({ code: "expired-synthetic-code" }).expect(404);
  assert(!JSON.stringify(response.body).includes("expired-synthetic-code"));
  await request(app).post("/auth/recovery/request").send({ email: "a@fitnep.test", role: "admin" }).expect(400);
  await request(app).post("/auth/signup/otp/send").send({ uid: "someone-else" }).expect(401);
});
