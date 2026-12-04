"""Verify local demo nutrition data or the journey on a USB-connected Android phone.

Start scripts/start-free-demo.ps1 first. Use -Reset for the phone payment check.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--api-only', action='store_true', help='Check the demo plan and meals without a phone or APK.')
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


def nodes():
    try:
        result = adb('shell', 'uiautomator', 'dump', '/sdcard/fitnep-free-demo.xml').decode(errors='replace')
        # UiAutomator sometimes returns exit 0 without producing a fresh dump.
        if 'dumped to:' not in result:
            return []
        return list(ET.fromstring(adb('shell', 'cat', '/sdcard/fitnep-free-demo.xml')).iter('node'))
    except (subprocess.CalledProcessError, ET.ParseError):
        return []


def find(label, scroll=False):
    for attempt in range(20):
        for node in nodes():
            if node.get('package') != 'com.example.fitnep' or node.get('enabled') != 'true':
                continue
            values = (node.get('text', ''), node.get('content-desc', ''))
            if any(label == value or label in value.splitlines() for value in values):
                bounds = list(map(int, re.findall(r'\d+', node.get('bounds', ''))))
                if len(bounds) == 4 and bounds[3] > bounds[1]:
                    return bounds
        if scroll and attempt < 5:
            adb('shell', 'input', 'swipe', '360', '1350', '360', '450', '350')
        time.sleep(0.3)
    (output / 'failure.png').write_bytes(adb('exec-out', 'screencap', '-p'))
    raise AssertionError(f'App label not found: {label}')


def tap(label, scroll=False):
    x1, y1, x2, y2 = find(label, scroll)
    adb('shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))
    print(f'Tapped: {label}', flush=True)
    time.sleep(0.5)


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


def sign_in():
    try:
        return request(auth_url, {
            'email': 'demo-client@fitnep.test', 'password': 'FitnepDemo123!', 'returnSecureToken': True,
        })['idToken']
    except urllib.error.HTTPError as error:
        raise SystemExit(f'Demo sign-in failed (HTTP {error.code}). Wait for "Free FitNEP demo ready" and retry.') from None


token = sign_in()
nutrition_url = f'{api_url}/clients/demo-client'
meals = request(f'{nutrition_url}/records/nutrition-records', token=token)['data']['records']
plans = request(f'{nutrition_url}/diet-plans', token=token)['data']['plans']
if not {'demo-breakfast', 'demo-lunch'} <= {meal['id'] for meal in meals} or not any(
    plan['id'] == 'demo-client-sample-plan' and plan['status'] == 'published' and plan['version'] >= 2
    for plan in plans
):
    raise SystemExit('Demo meals or the published plan are missing. Restart the local demo backend to seed them.')
print('Demo API check passed: two sample meals and a published diet plan are visible.', flush=True)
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
adb('reverse', 'tcp:3000', 'tcp:3000')
adb('install', '-r', args.apk)
adb('shell', 'am', 'force-stop', 'com.example.fitnep')
adb('shell', 'am', 'start', '-n', 'com.example.fitnep/.MainActivity')
tap('Continue as demo client')
tap('Choose One Month Program', scroll=True)
tap('Confirm selection')
find('Pending')
capture('pending')
print('Client selection persisted as Pending.', flush=True)
tap('Back')
tap('Continue as demo admin')
tap('Review payment', scroll=True)
find('This approves a test payment. No money is charged.')
tap('Verify and activate')
find('No packages are awaiting verification.')
capture('approved')
print('Admin manually verified and activated the package.', flush=True)
tap('Back')
tap('Continue as demo client')
find('Active')
find('days remaining')
capture('active')
token = sign_in()
members = request(f'{api_url}/memberships/me', token=token)['data']['memberships']
assert len(members) == 1 and members[0]['status'] == 'active'
assert members[0]['days_remaining'] == 30
assert members[0]['package']['price_npr'] == 2000
start = datetime.fromisoformat(members[0]['start_at'].replace('Z', '+00:00'))
end = datetime.fromisoformat(members[0]['end_at'].replace('Z', '+00:00'))
assert end - start == timedelta(days=30)
try:
    request(f"{api_url}/admin/memberships/{members[0]['id']}/verify-payment", {'reference': 'CLIENT-BYPASS'}, token)
    raise AssertionError('Client was allowed to verify a payment.')
except urllib.error.HTTPError as error:
    assert error.code == 403
print(f'Phone UI and persisted API state passed. Screenshots: {output}', flush=True)
