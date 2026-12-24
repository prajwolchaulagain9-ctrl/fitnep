// Build and start the live-Firebase API locally for an Android emulator.
// The app checks this local server first and switches to Render if it is down.
const { spawnSync, spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const workspace = path.resolve(__dirname, '..');
const port = 3300;

function findAdb() {
  const names = process.platform === 'win32' ? ['adb.exe'] : ['adb'];
  const candidates = [];
  for (const directory of (process.env.PATH || '').split(path.delimiter).filter(Boolean)) {
    for (const name of names) candidates.push(path.join(directory, name));
  }
  const roots = [
    process.env.ANDROID_HOME,
    process.env.ANDROID_SDK_ROOT,
    process.env.LOCALAPPDATA && path.join(process.env.LOCALAPPDATA, 'Android', 'Sdk'),
    process.platform === 'win32' && path.join(os.homedir(), 'AppData', 'Local', 'Android', 'Sdk'),
    'D:\\Android\\Sdk',
  ].filter(Boolean);
  for (const root of roots) {
    for (const name of names) candidates.push(path.join(root, 'platform-tools', name));
  }
  return candidates.find(candidate => fs.existsSync(candidate));
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: workspace,
    stdio: 'inherit',
    shell: process.platform === 'win32' && /\.(cmd|bat)$/i.test(command),
    ...options,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`${path.basename(command)} exited with code ${result.status}`);
}

function forwardPort() {
  const adb = findAdb();
  if (!adb) {
    console.log('ADB not found. The emulator can still use http://10.0.2.2:3300.');
    return;
  }
  const listed = spawnSync(adb, ['devices'], { encoding: 'utf8', windowsHide: true });
  const devices = (listed.stdout || '')
    .split(/\r?\n/)
    .map(line => line.split('\t'))
    .filter(parts => parts[1] && parts[1].trim() === 'device')
    .map(parts => parts[0].trim());
  if (devices.length === 0) {
    console.log('No Android device is ready. The emulator can still use http://10.0.2.2:3300.');
    return;
  }
  for (const device of devices) {
    const result = spawnSync(adb, ['-s', device, 'reverse', `tcp:${port}`, `tcp:${port}`], {
      encoding: 'utf8',
      windowsHide: true,
    });
    if (result.status === 0) console.log(`adb reverse tcp:${port} -> tcp:${port} on ${device}`);
    else console.log(`Could not set adb reverse on ${device}. The emulator can still use http://10.0.2.2:${port}.`);
  }
}

if (!process.argv.includes('--skip-build')) {
  console.log('Building the backend...');
  run(process.platform === 'win32' ? 'npm.cmd' : 'npm', ['--prefix', 'functions', 'run', 'build']);
  console.log('Backend build finished.');
}

forwardPort();

console.log('Starting the local backend on port ' + port + ' (Ctrl+C to stop)...');
const server = spawn(
  process.execPath,
  [path.join(workspace, 'functions', 'scripts', 'start-live-local.cjs'), ...process.argv.slice(2)],
  { cwd: workspace, stdio: 'inherit' },
);
server.on('error', error => {
  console.error('Could not start the local backend:', error.message);
  process.exitCode = 1;
});
server.on('exit', code => {
  process.exitCode = code || 0;
});
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => server.kill(signal));
}
