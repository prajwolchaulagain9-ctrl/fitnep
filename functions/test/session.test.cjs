const test = require('node:test');
const assert = require('node:assert/strict');
const { requireValidSession } = require('../src/session.cjs');

const request = {
  auth: { uid: 'client' },
  rawRequest: { headers: { authorization: 'Bearer old-id-token' } },
};

// Protected functions must refuse a token that Firebase no longer accepts, whatever the reason.
test('both old sessions, disabled accounts and expired tokens are denied', async () => {
  for (const code of ['auth/id-token-revoked', 'auth/user-disabled', 'auth/id-token-expired']) {
    for (const token of ['session-one', 'session-two']) {
      await assert.rejects(requireValidSession({
        ...request, rawRequest: { headers: { authorization: `Bearer ${token}` } },
      }, {
        verifyIdToken: async () => { throw Object.assign(new Error(), { code }); },
      }), { code: 'unauthenticated' });
    }
  }
});

// A temporary password only allows choosing a new one.
test('a temporary-password session cannot use protected callables', async () => {
  await assert.rejects(requireValidSession(request, {
    verifyIdToken: async () => ({ uid: 'client', mustChangePassword: true }),
  }), { code: 'failed-precondition' });
});
