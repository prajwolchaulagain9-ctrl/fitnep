// Runs the whole emulator suite with everything it needs: a fresh build (the
// Functions emulator loads `lib`), all three emulators and the trigger tests.
// The CLI version is the one CI uses; newer major versions need a newer Java.
// The backend may take 60 seconds to load: after the default 10, a busy computer
// runs the tests without any functions, and those that need them fail.
import { spawnSync } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const functionsRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
for (const command of [
  "npm run build",
  'npx --yes firebase-tools@15.32.0 emulators:exec --only auth,functions,firestore --project demo-fitnep --non-interactive "npm run test:emulator"',
]) {
  const { status } = spawnSync(command, {
    cwd: functionsRoot, shell: true, stdio: "inherit",
    env: { ...process.env, FUNCTIONS_DISCOVERY_TIMEOUT: "60", FITNEP_RUN_TRIGGER_TESTS: "true" },
  });
  if (status !== 0) process.exit(status ?? 1);
}
