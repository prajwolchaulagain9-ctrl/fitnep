"""Verify local demo nutrition data or the journey on a USB-connected Android phone.

Start scripts/start-free-demo.ps1 first. Use -Reset for the phone payment check.
"""
import argparse
import json
import os
import shutil
import subprocess
import urllib.error
import urllib.request
from datetime import datetime, timedelta
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--api-only', action='store_true', help='Check demo meals and onboarding visibility without a phone or APK.')
parser.add_argument('--device', help='ADB serial; optional when exactly one device is ready.')
parser.add_argument('--apk', type=Path, default=Path('build/app/outputs/flutter-apk/app-debug.apk'))
args = parser.parse_args()
api_url = 'http://127.0.0.1:3000'
auth_url = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key'
output = Path('.dart_tool/free-demo-check')


def find_adb():
    if executable := shutil.which('adb'):
        return executable
    sdk_roots = [os.getenv('ANDROID_HOME'), os.getenv('ANDROID_SDK_ROOT')]
    if local_app_data := os.getenv('LOCALAPPDATA'):
        sdk_roots.extend([Path(local_app_data) / 'Android' / 'Sdk', r'D:\Android\Sdk'])
    for root in filter(None, sdk_roots):
        executable = Path(root) / 'platform-tools' / ('adb.exe' if os.name == 'nt' else 'adb')
        if executable.is_file():
            return executable
    raise SystemExit('ADB not found. Add Android SDK platform-tools to PATH or set ANDROID_HOME.')


def select_device(executable, requested):
    result = subprocess.run([executable, 'devices'], check=True, capture_output=True, text=True)
    ready = [line.split()[0] for line in result.stdout.splitlines() if line.endswith('\tdevice')]
    if requested in ready:
        return requested
    if requested is None and len(ready) == 1:
        return ready[0]
    if requested is None and ready:
        raise SystemExit(f'Multiple Android devices are ready. Pass --device with one of: {", ".join(ready)}.')
    raise SystemExit('No matching ADB device is ready. Connect and unlock the phone, then authorize USB debugging.')


def adb(*arguments):
    return subprocess.run([adb_path, '-s', args.device, *arguments], check=True, capture_output=True).stdout


def capture(name):
    (output / f'{name}.png').write_bytes(adb('exec-out', 'screencap', '-p'))


def request(url, body=None, token=None):
    headers = {'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    payload = None if body is None else json.dumps(body).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(url, data=payload, headers=headers), timeout=10) as response:
            return json.load(response)
    except urllib.error.HTTPError:
        raise
    except (urllib.error.URLError, TimeoutError) as error:
        raise SystemExit(
            f'Could not reach the local demo at {url}: {error}.\n'
            r'Run .\scripts\start-free-demo.ps1 in another terminal and wait for "Free FitNEP demo ready".'
        ) from None


def sign_in(role='client'):
    try:
        return request(auth_url, {
            'email': f'demo-{role}@fitnep.test', 'password': 'FitnepDemo123!', 'returnSecureToken': True,
        })['idToken']
    except urllib.error.HTTPError as error:
        raise SystemExit(f'Demo sign-in failed (HTTP {error.code}). Wait for "Free FitNEP demo ready" and retry.') from None


token = sign_in()
nutrition_url = f'{api_url}/clients/demo-client'
meals = request(f'{nutrition_url}/records/nutrition-records', token=token)['data']['records']
plans = request(f'{nutrition_url}/diet-plans', token=token)['data']['plans']
if not {'demo-breakfast', 'demo-lunch'} <= {meal['id'] for meal in meals}:
    raise SystemExit('The sample meals are missing. Restart the local demo backend to seed them.')
steps = request(f'{api_url}/onboarding/me', token=token)['data']['onboarding']['steps']
if (any(plan['status'] == 'published' for plan in plans) !=
        (next(step['state'] for step in steps if step['key'] == 'plan') == 'completed')):
    raise SystemExit('The client plan list and onboarding progress disagree.')
print('Demo API check passed: two sample meals and consistent plan visibility.', flush=True)
if args.api_only:
    raise SystemExit(0)

if request(f'{api_url}/memberships/me', token=token)['data']['memberships']:
    raise SystemExit('Start a fresh demo with scripts/start-free-demo.ps1 -Reset before the phone payment check.')
if not args.apk.is_file():
    raise SystemExit(f'Demo APK not found: {args.apk}. Build it with USE_FIREBASE_EMULATORS=true or supply --apk.')
adb_path = find_adb()
args.device = select_device(adb_path, args.device)
output.mkdir(parents=True, exist_ok=True)
adb('reverse', 'tcp:9099', 'tcp:9099')
adb('reverse', 'tcp:18080', 'tcp:18080')
adb('reverse', 'tcp:3000', 'tcp:3000')
adb('install', '-r', args.apk)
adb('shell', 'am', 'force-stop', 'com.example.fitnep')
adb('shell', 'am', 'start', '-n', 'com.example.fitnep/.MainActivity')
input('Log in on the phone as demo-client@fitnep.test (FitnepDemo123!), select One Month Program, '
      'then open My Membership and confirm it shows Pending. Press Enter when ready. ')
members = request(f'{api_url}/memberships/me', token=token)['data']['memberships']
assert len(members) == 1 and members[0]['status'] == 'pending', 'Expected one Pending membership.'
payment_url = f"{api_url}/admin/memberships/{members[0]['id']}/verify-payment"
capture('pending')
print('Client selection persisted as Pending.', flush=True)
try:
    request(payment_url, {'reference': 'CLIENT-BYPASS'}, token)
    raise AssertionError('Client was allowed to verify a payment.')
except urllib.error.HTTPError as error:
    assert error.code == 403
request(payment_url, {'reference': 'USB-DEMO'}, sign_in('admin'))
print('The local admin account verified the simulated payment through the API.', flush=True)
input('Refresh My Membership on the phone. Confirm it shows Active, dates and days remaining, then press Enter. ')
capture('active')
members = request(f'{api_url}/memberships/me', token=token)['data']['memberships']
assert len(members) == 1 and members[0]['status'] == 'active'
assert members[0]['days_remaining'] == 30
assert members[0]['package']['price_npr'] == 2000
start = datetime.fromisoformat(members[0]['start_at'].replace('Z', '+00:00'))
end = datetime.fromisoformat(members[0]['end_at'].replace('Z', '+00:00'))
assert end - start == timedelta(days=30)
print(f'Persisted payment checks passed. Phone screenshots for review: {output}', flush=True)
