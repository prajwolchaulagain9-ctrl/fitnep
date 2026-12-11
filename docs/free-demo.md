# Zero-budget FitNEP demonstration

No payment gateway, real charge, paid hosting, Firebase billing upgrade, or
Functions deployment is used. The client chooses a package; an admin approves
a simulated payment manually; the client then sees Active dates and days remaining.

## Start the local backend

Use the installed Node, Firebase CLI and Java tools. From the repository root:

```powershell
.\scripts\start-free-demo.ps1
```

Keep this terminal running. It starts local Auth/Firestore emulators and the
shared API at `http://127.0.0.1:3000/`. The server refuses non-local emulator
configuration and always uses `demo-fitnep`. It seeds three fictional packages
and client/admin test accounts with trusted role claims. Normal app data and
the live Spark project are not modified.

The seeded package clients also accept the current privacy policy and share
nutrition records, so the demo client can submit a health intake and the
assigned dietitian can read the intake, records and diet plans. Their intake
itself is not seeded; the client submits it during the demonstration.

Demo state exports to `.dart_tool/free-demo-data` when the server stops and
imports next time. To start with fresh in-memory demonstration data:

```powershell
.\scripts\start-free-demo.ps1 -Reset
```

`-Reset` skips importing the local demo export; it does not delete live data.
The new local state replaces the demo export when the server exits normally.

Use Ctrl+C to stop a demo started in your terminal. If Codex started the current
demo as a hidden background process, stop it and save its state with:

```powershell
.\scripts\stop-free-demo.ps1
```

## Run on the connected Android phone

Connect and unlock the phone, enable USB debugging, and accept the computer's
authorization prompt. In another terminal, forward the demo ports and run
Flutter with the Android device ID:

```powershell
.\scripts\connect-demo-phone.ps1 -Device <adb-serial>
flutter run -d <adb-serial> --dart-define=USE_FIREBASE_EMULATORS=true
```

`adb reverse` mappings are cleared when the USB connection reconnects, the
ADB server restarts or the phone reboots. Re-run the three forwards (or
`scripts/connect-demo-phone.ps1`, which applies all of them) before retesting.
The app uses Firestore on **18080**, not 18088; the Auth emulator is **9099**
and the local API is **3000**.

For an Android emulator, add
`--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2` and use its device ID.
The demo accepts only local host addresses. Debug network settings permit HTTP
to these emulator hosts; release network settings are unchanged.
Automatic Firebase host rewriting is disabled so a physical Android phone keeps
the USB-forwarded `127.0.0.1` address. Android emulators use the explicit
`10.0.2.2` define above.

The emulator build uses a separate named Firebase app and directs Firebase SDKs
and the package API to the laptop. Use **Log in** on the FitNEP welcome screen
with the emulator account credentials below. The laptop must be running and
reachable for the app to load and save emulator records. For connected backend
testing, use the [team backend setup](backend-selection.md).

## Demonstrate US 9

1. Start the phone checker below with an unused demo membership.
2. When prompted, sign in as `demo-client@fitnep.test` and select One Month
   Program. Confirm **Pending** in **My Membership**.
3. Continue the checker to verify the simulated payment with the demo admin
   account through the loopback API.
4. Refresh **My Membership**. The package displays **Active**, start/end dates
   in Nepal time and server-derived days remaining.

The backend enforces roles, token revocation, price snapshots, idempotency and
date overlap. There is no client activation bypass or payment-gateway SDK.
The demo account emails are `demo-client@fitnep.test` and `demo-admin@fitnep.test`;
their emulator-only password is `FitnepDemo123!`.

The original US 9 criterion requires a verified payment, not a gateway. Manual
admin verification satisfies that workflow; the demonstration uses simulated
verification because real money handling is outside the project scope.

## Repeat the phone check

To check the sample meals and plan visibility without a phone, start the demo
backend (no reset needed), wait for **Free FitNEP demo ready**, then run:

```powershell
python -u scripts/check-free-demo.py --api-only
```

Build the USB demo APK once:

```powershell
flutter build apk --debug --target-platform=android-arm64 --dart-define=USE_FIREBASE_EMULATORS=true
```

Start a fresh local demo with `scripts/start-free-demo.ps1 -Reset`, then run:

```powershell
python -u scripts/check-free-demo.py --apk build/app/outputs/flutter-apk/app-debug.apk
```

The checker installs the APK and restores USB port forwarding. Sign in and
select One Month Program on the phone when prompted. The checker verifies the
test payment through the local API with the demo admin account. Refresh
**My Membership** on the phone when prompted. The checker confirms the saved
dates, 30 days remaining, the Rs. 2,000 price snapshot, and a 403 response for
client payment verification. Screenshots are saved to
`.dart_tool/free-demo-check/`. With multiple ADB devices connected, choose one
with `--device <serial>`.

To check the rest of onboarding, enable nutrition-record sharing and save an
intake draft. Confirm the intake remains in progress, then submit it. In **Users
and roles**, assign the client to `demo-dietitian@fitnep.test` and add
`demo-staff@fitnep.test` to the care team. Schedule a consultation as the
dietitian and confirm the plan remains locked. Once the consultation takes
place, record its completion and submit a plan for review. Sign in as the staff
member, open the plan from the notification with **Review this plan**, then
select **Approve and publish** and confirm. No admin step is needed. Refresh the
client dashboard, the dietitian's assigned records, and the admin profile. Check
for six completed stages and the published plan in the client's nutrition
records.

To check the return path, select **Return for changes** on a submitted plan and
enter a note. The dietitian is notified and sees the note while editing, until
the plan is published or returned again with a newer note.

The checker requires an empty demo membership list and stops early if previous
demo selections remain. Stop the current server before starting with `-Reset`;
an existing Active package correctly prevents a second overlapping activation.
Keep the phone unlocked and FitNEP visible during the check.
## Verified on 19 November 2026

The ARM64 demo APK passed the complete USB journey on the Infinix X6817:
Basic selection persisted as Pending, the admin manually approved it, and a
fresh client sign-in displayed Active with start/end dates and 30 days remaining.
The checker confirmed a 30-day saved interval, the Rs. 2,500 snapshot and a 403
response for client approval attempts. The Pending, approved and Active
screenshots are in `.dart_tool/free-demo-check/`.

Validation also passed 77 Flutter tests, 18 backend unit tests, nine package
Auth/Firestore emulator tests, Dart formatting and the Flutter analyzer.
The package tests cover immutable audit records, concurrent approval retries,
ownership, revoked sessions, expiry and atomic rejection of overlapping dates.
Backend checks used the installed Node 24; the declared/CI runtime is Node 22.

The checked artifact is `build/app/outputs/flutter-apk/fitnep-free-demo.apk`
(SHA-256 `a5dfb2863390a01cb6982f5c3af7e1a1553d033a06b63d4fa5bc7957866c51b0`).
This verifies the local assessment/demo workflow. Live shared hosting, the
normal app's US 1 login handoff and real US 68 catalog remain team dependencies.
