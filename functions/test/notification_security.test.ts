import assert from "node:assert/strict";
import { it } from "node:test";

import { PrivacyAcceptanceError, privacyPolicyVersion, validatePrivacyAcceptance } from "../src/privacy_policy_acceptance";

// Consent is valid only for the current policy text, and a client under 18 also needs a guardian's
// confirmation.
it("Given a registration request, when policy acceptance is checked, then current wording and guardian confirmation are enforced", () => {
  const form = {
    age: 17,
    privacy_policy_version: privacyPolicyVersion,
    privacy_policy_accepted: true,
  };
  assert.throws(() => validatePrivacyAcceptance({ ...form, privacy_policy_accepted: false }), PrivacyAcceptanceError);
  assert.throws(() => validatePrivacyAcceptance({ ...form, privacy_policy_version: "old" }), PrivacyAcceptanceError);
  assert.throws(() => validatePrivacyAcceptance(form), PrivacyAcceptanceError);
  assert.deepEqual(
    validatePrivacyAcceptance({ ...form, guardian_consent_confirmed: true }),
    { age: 17, guardianConsentConfirmed: true },
  );
  assert.deepEqual(
    validatePrivacyAcceptance({ ...form, age: 18 }),
    { age: 18, guardianConsentConfirmed: false },
  );
});
