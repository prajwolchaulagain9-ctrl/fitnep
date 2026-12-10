# FitNEP

Flutter nutrition and fitness app for Android and iOS.

The current live authentication, compact forms, package refresh fixes and local
`flutter run` setup are documented in [auth-flow-fixes](docs/auth-flow-fixes.md).
Development automatically uses a healthy local backend and falls back to Render;
see [team backend selection](docs/backend-selection.md). Confirmed OTP and Google
temporary-password delivery is documented in [signup email fixes](docs/signup-email-fixes.md).
See [the navigation audit](docs/app-navigation-audit.md) for unused UI and all
current entry points. See the [Sprint 2 recheck](docs/sprint2-recheck.md) for the updated client journey, acceptance evidence, and Android debug setup.

## Current implementation

The app now initializes the shared Firebase development project and opens a
FitNEP welcome screen with navigation. Startup has loading and retry states.
Riverpod provides shared Firebase Auth, Firestore and Functions dependencies.

US 2 password recovery now has email requests, reset-link/code verification,
new-password forms, Firebase password-policy checks and local sign-out. Revoked
sessions are also checked on app resume and every 30 seconds in the foreground. The
recovery screens follow the supplied auth screenshots. Email/password login now
uses Firebase Auth with Riverpod state, protected GoRouter routes, remembered-session
policy and logout. Signup now uses the same authentication UI and shared wordmark,
with Firebase account creation and Continue with Google on Signup and Login.
New verified clients complete or skip onboarding before choosing a package.
Checkout uses a temporary QR and a required proof image. The selected package
stays pending until an authorized reviewer verifies the proof. The client can
then choose another package at its full price.
Email signup requires Brevo OTP verification before protected navigation. A local
USB runtime supports device testing while the existing serverless host is
configured. Package selection, membership and privacy preferences are integrated.
The original Figma logo, Inter typography and Android/iOS launch screens are
integrated; see [branding](docs/branding.md).

See [password recovery integration](docs/password-recovery.md) for route names,
Firebase setup, session enforcement and verification.

See [signup and verification setup](docs/signup.md) for Google OAuth configuration,
Brevo server secrets, the optional email OTP flag and hosting requirements.

Dilochan's contribution adds the admin client list/profile/audit screens,
client home, notifications and routes to related diet plans, conversations,
tasks and payments. Admin data uses the authenticated backend and live Firestore.
The shared router starts at welcome, keeps recovery routes public and protects all
feature routes behind Firebase authentication. Package, client and admin routes
also enforce the verified user's allowed role.

The API base URL defaults to the existing `https://fitnep-api.onrender.com/`
backend. Override it only for local development:

```powershell
flutter run -d <android-device-id> --dart-define=API_BASE_URL=http://127.0.0.1:3300/
```

Notifications use `GET /notifications`, `PATCH /notifications/{id}/read` and
`PATCH /notifications/read-all`. Requests read the current shared Firebase ID
token, and the server derives recipient identity from that verified token.
Sign-out clears cached notifications and destination records. Diet-plan,
conversation, task and payment record endpoints remain feature integrations;
the notification backend does not implement those record APIs yet.

The TypeScript notification backend and recovery callable are combined in
`functions/`; both use revocation-aware Admin SDK verification. They are retained
for local emulator testing. See [backend setup](functions/README.md) for API
schemas, custom claims, workflow hooks, indexes and tests. No deployment or
billing change is part of this merge.

## Schedule food in a diet plan

1. Sign in as the assigned dietitian. Open **Assigned clients**, select a client,
   then choose **Open records and diet plans** and **New nutrition plan**.
2. Select **Add food**, choose a food, and enter its **Assigned amount**. Set
   **Plan day** to Day 1–15 and **Meal** to Breakfast, Lunch, Dinner, or Snack.
   Select **Use amount** to add the portion.
3. Tap a portion to change its amount, day, or meal, or use **Replace food**.
   The editor updates calories, protein, carbs, and fat for each meal and day as
   you make changes. It marks portions with missing nutrition and excludes them
   from the totals. If the catalogue entry has since been completed, choose it
   again with **Replace food** to update that food's nutrition in the draft.
   Select **Save plan** to save the draft.

Admins see meal and daily totals in **Review diet plans**. After publication,
clients see the same totals under **View nutrition** and when they open a diet
plan notification. These views use the nutrition saved with that plan version.
Existing portions can stay **Unscheduled** or be assigned a day and meal when
edited. Meal scheduling requires the updated Flutter app and API.

Each newly saved portion keeps the nutrition values and reference size used for
its draft and published version. Later catalogue changes leave saved references
intact. Older plans are still readable and may contain portions without a saved
nutrition reference.

To verify the workflow, assign **50 g of Chiura** to breakfast and **100 g of
Bhat** to lunch on Day 1. The editor should show **309 kcal, 6.34 g protein,
68.35 g carbs, and 1.14 g fat** for the day. Change the Bhat to **150 g** and
check that the daily calories update to **373.5 kcal** before saving. Reopen the
draft and submit it as the dietitian. As the assigned admin, open the client's
profile, select **Review diet plans**, then select **Approve plan** followed by
**Publish plan**. The client sees the plan after publication. The admin review
and the client's published plan should show the same saved totals.

## Workspace and tools

Repository: `D:\fitnep\fitnep`.
Installed SDK: Flutter 3.47.5 / Dart 3.13.4 at `D:\flutter`.
Use a compatible SDK matching `pubspec.yaml`.

```powershell
flutter pub get
flutter devices
flutter run -d <android-device-id>
```

iOS builds and device validation require macOS and Xcode.
Firebase client configuration currently supports Android and iOS.

## Test customer reminder settings

Run the app with the local emulators below. Sign in as a client, open **Profile**
and scroll to **Notification Settings**. Both reminders default to off, and the
meal reminder time defaults to 15 minutes before. Turn on each switch separately,
choose a different meal reminder time, then turn off Meal Reminders and confirm
the weight switch and chosen time stay unchanged. Once saving finishes, fully
close and reopen FitNEP and check that all three choices are still set.

The app stores preferences at `users/{uid}/preferences/notifications`. Deploy
the updated Firestore rules to your Firebase project before testing against live
Firebase; the local emulator loads the rules from this checkout.

### Test Android reminder permissions

On a fresh Android 13+ test install, turn on **Meal Reminders** in **Profile →
Notification Settings**. Read the explanation, tap **Allow notifications**, and
choose **Allow**. The notification permission tile should disappear.

Repeat on a separate fresh test install and choose **Don't allow**. The settings
should warn that meal and weight reminders may be missed. Reopen FitNep and tap
**Open Android notification settings**: the system prompt should not repeat.
Enable FitNep notifications there and check that both reminder channels are
available. Return to FitNep and grant **Allow exact alarms** if it appears. On
Android 12 and older, check notification settings instead of the Android 13
runtime prompt.

### Test Android meal reminders

1. Run the demo API and Android app from this checkout. For a hosted test, deploy
   the updated API that serves `GET /clients/:id/daily-meals?scope=plan` first.
2. As the dietitian, use **Set optional meal time (NPT)** on a meal in the existing
   plan editor. For a quick test, set a Day 1 meal 8–10 minutes ahead in Nepal time,
   then submit, approve and publish the plan before the reminder is due. Untimed
   meals never receive reminders.
3. Sign in as the client and verify the meal and time in **Meals**. In **Profile →
   Notification Settings**, turn on **Meal Reminders**, select **5 minutes before**,
   and follow **Allow notifications** and **Allow exact alarms** if shown.
4. Background FitNEP before the reminder is due. Expect one notification with the
   meal name and scheduled time in the device's timezone. Reopening the app or
   opening Meals refreshes the same queue; turn Meal Reminders off before a second
   meal's reminder is due to verify cancellation.

Android keeps one alarm for the next due reminder and saves the queue and
delivery history across restarts. Within a customer's queue, a meal ID combines
the plan, Nepal date, and meal identifier, not the time, lead, or plan version.
The day-wise plan editor preserves meal identifiers when rows move or are
removed. Older plans without identifiers use their existing meal keys until
saved in that editor.

Publishing a revision or logging a meal updates a server-only field on the
customer's notification preferences document. A connected app refetches the
published plan and reconciles the queue without opening **Meals**. Deploy the
updated API before testing with a new app build.

With the customer app open on Home, edit and republish a plan: move one future
meal to a later time, remove another meal, and clear the time of a third. The
moved meal should alert only at its new time; neither removed time should alert.
Changing the lead time or restarting the app should not add a second reminder.

To regression-test duplicate prevention on an emulator, let a meal reminder
post, advance the emulator clock past the meal, and reopen FitNEP. Set the
clock back to before the reminder and reopen again. The delivered meal should
not be scheduled again. Restore automatic time when finished.

To test logged-meal suppression, publish two timed meals and enable reminders
before either is due. In **Meals**, log the first meal and leave the second
pending. Background the app and check that only the second meal gets a reminder.
You can also log the first meal from another device signed in to the same demo
account to verify that the reminder does not rely on local UI state.

When an alarm fires, FitNEP verifies that Meal Reminders are still enabled in
Firestore and that the alarm matches the saved lead time. It then fetches the
current Meals API statuses for the scheduled Nepal date and checks the published
plan ID, version, meal key and exact meal time. A `logged` meal is removed on
sync or suppressed at delivery, even when a revised plan moves that same meal
to another row on the same date. `skipped` is a separate status. If a check or
Android post fails temporarily, FitNep retries once after about a minute, only
if the meal has not started or the weight due date has not ended. A failed
check never authorizes delivery. If Android has stopped the app
process, new times sync when FitNep opens; a stale alarm is skipped if it fires
in the meantime. Android may delay alarms in Doze and does not deliver while
the app is force-stopped. Check `adb logcat -s FitNepReminders` for native
scheduling or posting errors; Android cannot confirm that the customer read a
notification.

### Test reminder timing and meal snoozes

- Publish a future timed meal and enable its reminders. Sync within one minute
  after its reminder time: expect one immediate reminder, only if the meal has
  not started. Sync more than a minute late: no new reminder for that missed
  time. Past meals and previous plan dates never generate a reminder.
- Change the device timezone before a reminder. The alert still follows the
  plan's Nepal-time schedule; the message shows the meal time in the device's
  local timezone. Changing the clock past a meal or past the Nepal date of a
  due weight reminder must not deliver that missed reminder.
- For a meal at least 15 minutes away, select **Snooze 5 min** or **Snooze 10
  min** from the notification. The original notification is dismissed and
  one follow-up is due before the meal. Only durations that fit before the meal
  are offered. Tapping both actions must not create two follow-ups, and the
  follow-up does not offer another snooze.
- Snooze a meal, then log it, disable Meal Reminders, move/remove the meal, or
  change the lead time before the follow-up. The old snooze must not deliver.
  An unchanged snooze should survive a restart, and neither choosing nor
  cancelling it should change the weight reminder schedule. Notification
  History records the follow-up only if Android actually posts it.

### Test Android weight update reminders

Weight history comes from submitted **Health information** (Health Intake)
versions, not from saved drafts. There was no existing weight update cadence.
FitNEP schedules nothing until the customer both enables **Weight Update
Reminders** and configures a schedule.

1. Run the updated demo API and Android app. For live Firebase, deploy the
   updated API and Firestore rules before testing.
2. In **Profile → Notification Settings → Weight update schedule**, enter your
   own repeat interval in days and choose a first due date and time in Nepal
   time. Turn on **Weight Update Reminders** and grant Android notification and
   exact alarm permissions if prompted.
3. For an uncompleted period, set the first due time a few minutes ahead and
   background the app. Expect one **Weight Update Reminder**. Reopening FitNEP
   must not repeat it for that period.
4. For a different due period, submit your weight through **Profile → Health
   information** before the reminder time. Expect no reminder for that period,
   but another reminder at the next scheduled interval if no weight is submitted
   then. Saving a draft alone must not suppress a reminder.

Each period starts at midnight Nepal time on its due date and runs until the next
period starts. A submitted weight completes only its own period. The backend
keeps that period's completion marker with the customer's notification settings;
it does not copy the weight. Android checks the latest settings and completion
before posting, then advances to the next period even if the app stays closed.
It skips the alert if it cannot verify the account and period online. Android
does not deliver while the app is force-stopped.

To verify independence, enable both reminder types with upcoming reminders, then
turn one switch off and leave the other on. Only the enabled type should notify.

## Local emulator accounts and dietitian assignments

From the repository root, use Node 22, Java 21 or newer, and the Firebase CLI to
start the `demo-fitnep` Auth and Firestore emulators. The demo server seeds the
accounts, activates each package with simulated payment verification, and assigns
one dietitian to each of the three package clients on first setup. Restarting
with the same emulator data preserves saved dietitian assignments.

```bash
npm --prefix functions ci
firebase emulators:exec --only auth,firestore --project demo-fitnep "npm --prefix functions run demo:serve"
```

Keep that terminal open. In a second terminal, run the app on an Android emulator.

```bash
flutter pub get
flutter run --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2
```

For the iOS Simulator, omit `--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2` to
use `127.0.0.1`. For a USB-connected Android phone or the Windows startup script,
see [local demo setup](docs/free-demo.md).

Open **Log in** from the FitNEP welcome screen. If you're already signed in,
FitNEP opens your role's dashboard.

### Seeded client and dietitian pairs

The password for every account in this section is `FitnepDemo123!`. Use these
credentials in the local `demo-fitnep` emulator build.

| Active package | Client login | Assigned dietitian login |
| --- | --- | --- |
| One Month Program | `demo-basic-client@fitnep.test` | `demo-basic-dietitian@fitnep.test` |
| 3 Months Program | `demo-standard-client@fitnep.test` | `demo-standard-dietitian@fitnep.test` |
| 6 Months Program | `demo-premium-client@fitnep.test` | `demo-premium-dietitian@fitnep.test` |

Seeded memberships retain the terms captured when they were created. Open the
catalog or use a fresh emulator dataset to see the current program terms.
Use the demo client and payment review to try Transformation from selection
through goal completion.

1. Select **Log in** and use a client email from the table. On the dashboard,
   open **Membership** to see the active
   package. If you opened **Packages** from the dashboard, use **Back** to return.
2. Log out and sign in as the dietitian in the same row. Open **Assigned clients**
   to see **Demo Basic Client**, **Demo Standard Client**, or **Demo Premium Client**,
   depending on the account you chose.

For new clients, **Do it later** on **Packages** opens the dashboard after
initial onboarding.

### Demo nutrition records and diet plans

Every seeded demo client has two sample meal records and a published diet plan.
On the client dashboard, open **View nutrition** to see the latest plan and
the records under **Nutrition records**. Sign in as the matching package
dietitian to open **Assigned clients**, select the client, then go to **Records
and diet plans → View plan details → Version History** to compare versions 1
and 2. The demo server adds missing samples without replacing saved records or
plans. These samples are never added to the live Firebase project.

### Other demo accounts

- `demo-client@fitnep.test` starts without a package.
- `demo-admin@fitnep.test` can review package payments.
- `demo-staff@fitnep.test` and `demo-dietitian@fitnep.test` are also seeded. The
  generic dietitian starts with no assigned clients.

## Shared Firebase development project

Project ID: `fitnep-88908`.
Console: https://console.firebase.google.com/project/fitnep-88908/overview

| Platform | Identifier | Firebase app ID |
| --- | --- | --- |
| Android | com.example.fitnep | 1:1005066655980:android:439e90e7ff1e252483edc9 |
| iOS Runner | com.example.fitnep | 1:1005066655980:ios:b66d19dd781a157b83edc9 |

Client configuration is in:
- `lib/firebase_options.dart`
- `android/app/google-services.json`
- `ios/Runner/GoogleService-Info.plist`

These files identify the client applications and are versioned for reproducible
team setup. They are not server credentials. Keep private service-account keys,
signing credentials and local secrets out of the mobile app and Git history.

The Android Google Services plugin and iOS Runner plist resource are configured.
Kotlin incremental compilation is disabled to support a Windows workspace and
Pub cache on different drives.
Android builds also limit Gradle workers and compile Kotlin in the Gradle JVM
to keep memory use suitable for development laptops.

For the first full Android build on a memory-constrained Windows machine, the
following runtime settings can reduce native compiler pressure. They apply only
to the current shell/build and are restored afterwards:

```powershell
$previousFitNepJavaOptions = $env:JAVA_TOOL_OPTIONS
try {
  $env:JAVA_TOOL_OPTIONS = "$previousFitNepJavaOptions -XX:ActiveProcessorCount=2 -XX:HeapBaseMinAddress=8G".Trim()
  flutter build apk --debug
} finally {
  $env:JAVA_TOOL_OPTIONS = $previousFitNepJavaOptions
}
```
Firestore databases, authorization rules, Functions deployment and enabled Auth
providers are separate server setup tasks; app registration does not create them.

Invite teammates to the Firebase project through their own Google accounts.
Email/Password, enumeration protection and the development password policy are
enabled. The project will remain on Spark. Password recovery uses Firebase Auth
directly; the locally tested Functions example is optional and is not deployed.
Agree the shared Firestore schema, region and server rules before implementing
package operations.

## Flutter code

- `lib/model/` contains entities, data models, and validation.
- `lib/view/` contains app setup, routes, themes, screens, widgets, and assets.
- `lib/viewmodel/` contains controllers, providers for UI state, and use cases.
- `lib/repo/` contains repositories, services, data sources, and shared Firebase and HTTP clients.

See the [Flutter folder guide](lib/README.md) for where to find and add code.

Read Firebase SDK providers after initialization completes. Override the providers
in feature tests instead of connecting widget tests to the live project.

The recovery callable uses `us-central1`; the notification API and workflow hooks
use `asia-south1`. The shared callable SDK defaults to `us-central1` and can be
configured for a different callable region:

```powershell
flutter run -d <android-device-id> --dart-define=FIREBASE_FUNCTIONS_REGION=<deployed-region>
```

## Checks and cooperation

```powershell
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test --concurrency=1
flutter build apk --debug
git diff --check
```

GitHub Actions runs format, analysis and widget tests for the shared branches.
The widget tests check startup gating, recovery navigation, form validation,
retry, reset completion and keyboard use with larger text on a small display.
Functions unit/emulator tests cover reset-code replay, changed credentials and
revoked-session access. Live Android recovery, mailbox delivery, actual provider
expiry, equivalent public email responses and rejection of old credentials and
multiple session tokens were verified on 18 November 2026. Login, logout, restored
sessions and route protection have widget coverage; iOS checks remain pending.
Protected-data features need authorization and
revocation rules designed for Spark before integration; see the recovery
document for the evidence and its limits.

Use personal work branches and PR into `development`. Include story IDs,
acceptance evidence, tests and any shared Firebase/schema changes in the PR.
Use the agreed release branch and GitHub Releases for tested APK prereleases;
do not commit build output.

For Android distribution, supply the team's upload keystore through the ignored
`android/key.properties` file. Set `storeFile` (absolute or relative to
`android/`), `storePassword`, `keyAlias` and `keyPassword` before running
`flutter build appbundle --release`. Local release builds use the debug key
when this file is absent.

The four-day work plan, Firebase teammate handoff and release-notes template are
maintained separately in `D:\fitnep_plan`.

US 9 package catalog, Pending selection and membership screens are implemented
at `/client/packages`, with protected server operations and verified-payment
activation. Local emulator checks cover ownership, snapshots, revoked sessions
and concurrent date overlap. Manual admin verification is available without a
gateway. The local demo includes test login and catalog data; the normal app's
live catalog and US 1 login handoff remain team integration dependencies.
See [package setup](docs/packages.md).

The zero-budget package demo passed on the connected Android phone, including
manual admin approval, saved Active dates and client approval denial. The final
checks passed 77 Flutter tests, 18 backend unit tests and nine package emulator
tests. See [demo setup and evidence](docs/free-demo.md).

The Prajwol/Dilochan integration passed 70 Flutter tests, 18 backend unit tests,
21 combined Firebase emulator checks, formatting, the analyzer and the Android
debug APK build. Local backend checks used Node 24; the declared runtime and CI
use Node 22. These checks did not deploy Functions or change Spark billing.
