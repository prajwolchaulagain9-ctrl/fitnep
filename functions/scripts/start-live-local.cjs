// Same API and cloud Firestore as Render; development apps discover localhost.
const path = require('node:path');
const fs = require('node:fs');
const { parseEnv } = require('node:util');
const { execFileSync } = require('node:child_process');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore } = require('firebase-admin/firestore');
const { createFitnepDependencies } = require('../lib/api_factory');
const { createNotificationApp } = require('../lib/http_app');
const { mountHostedAuth } = require('../lib/hosted_auth');
const { FirestorePlatformSessionService } = require('../lib/platform_sessions');
const { startWorkflowRecovery } = require('../lib/workflow_delivery');

const workspace = path.resolve(__dirname, '../..');
const project = 'fitnep-88908';
for (const name of ['.env.local', '.secret.local']) {
  const file = path.resolve(__dirname, '..', name);
  if (fs.existsSync(file)) Object.assign(process.env, parseEnv(fs.readFileSync(file, 'utf8')));
}
if (process.env.FIREBASE_AUTH_EMULATOR_HOST || process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('This runner uses live Firebase; remove emulator variables.');
}

// Without Brevo keys, print signup codes in this terminal instead of calling
// the Render server. Add real keys to functions/.secret.local to send email.
const localMail = !process.env.BREVO_API_KEY;
if (localMail) {
  process.env.BREVO_API_KEY ||= 'local-console';
  process.env.BREVO_SENDER_EMAIL ||= 'local@fitnep.test';
  process.env.SIGNUP_OTP_HASH_SECRET ||= 'fitnep-local-dev-otp-secret-at-least-32-chars';
}
const transport = localMail
  ? async (url, options) => {
      if (String(url).startsWith('https://api.brevo.com/')) {
        const body = JSON.parse(options.body);
        console.log(`\nLocal email (not sent): to=${body.to?.[0]?.email} subject=${body.subject}\n${body.textContent}\n`);
        return new Response(JSON.stringify({ messageId: 'local-console' }), { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      return fetch(url, options);
    }
  : fetch;

(async () => {
  const firebase = await require('./local-firebase.cjs')(project);
  const auth = getAuth(firebase);
  const firestore = getFirestore(firebase);
  const dependencies = createFitnepDependencies(auth, firestore);
  const recovery = process.argv.includes('--skip-workflow-recovery') ? undefined
    : startWorkflowRecovery(firestore, auth, () => dependencies.privateRecordsStore.recoverPhotoUploads());
  const buildSha = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: workspace, encoding: 'utf8', windowsHide: true }).trim();
  const app = mountHostedAuth(auth, firestore, dependencies.authVerifier, process.env, transport);
  start(app);

  function start(serverApp) {
    serverApp.use(createNotificationApp({
      ...dependencies,
      recoverCommittedEvents: recovery?.drain,
      platformSessions: new FirestorePlatformSessionService(firestore, dependencies.auditWriter, 900),
      manualVerificationEnabled: false,
      health: { buildSha, checkReady: async () => { await firestore.doc('_runtime/health').get(); } },
    }));
    const server = serverApp.listen(3300, '0.0.0.0', () => {
      console.log('FitNEP live Firebase API: http://127.0.0.1:3300 (also http://10.0.2.2:3300 from the Android emulator)');
      if (localMail) console.log('Email is printed in this terminal. Add Brevo keys to functions/.secret.local to send real email.');
    });
    server.on('error', error => { console.error('Local API could not start:', error.code); process.exitCode = 1; });
  }
})().catch(error => { console.error('Local API startup failed:', error.code || error.message); process.exitCode = 1; });
