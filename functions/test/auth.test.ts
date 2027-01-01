import assert from "node:assert/strict";
import { it } from "node:test";
import { DecodedIdToken, UserRecord } from "firebase-admin/auth";
import { FirebaseAuthVerifier } from "../src/auth";
import { Account } from "../src/account_service";
import { PermissionDeniedError } from "../src/authorization_policy";
import { UserRole } from "../src/domain";

function verifier(role: UserRole, tokenClaims: Record<string, unknown> = {},
  current: Record<string, unknown> = {}, revision = 1) {
  return new FirebaseAuthVerifier({
    auth: {
      verifyIdToken: async (token, checkRevoked) => {
        assert.equal(token, "signed-token"); assert.equal(checkRevoked, true);
        return { uid: "client-a", auth_time: 1700000000, email_verified: true, ...tokenClaims } as DecodedIdToken;
      },
      getUser: async () => ({ uid: "client-a", disabled: current.disabled === true,
        emailVerified: true, email: "a@fitnep.test", customClaims: current }) as UserRecord,
    },
    current: async () => {
      if (current.invalid) throw new PermissionDeniedError("Invalid current account.");
      return { id: "client-a", role, role_revision: revision, account_status: "active" } as Account;
    },
  });
}
// A token lives on after a role change. The role therefore comes from the stored account, never from the
// token.
it("Given a canonical account, when token claims conflict, then only the single account role applies", async () => {
  for (const role of ["client", "staff", "dietitian", "admin"] as UserRole[]) {
    const user = await verifier(role, { role: "owner" }).verifyIdToken("signed-token");
    assert.equal(user.role, role); assert.equal(user.roleRevision, 1);
  }
});
