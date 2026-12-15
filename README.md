# FitNep

FitNep is a Flutter app for Android and iOS that connects nutrition clients with
their dietitian and care team. Clients can choose a program, complete intake,
view their published meal plan, and track daily meals. The app uses Riverpod and
GoRouter, Firebase Auth and Firestore, and a TypeScript API hosted on Render.
Clients and care-team members can choose light or dark mode. FitNep restores the
saved appearance on startup.

## Current project status

Sprint 4 snapshot as of 10 December 2026.

| Role | Available workflows |
| --- | --- |
| Client | Email and Google sign-in, email verification, password recovery, program selection, payment proof, onboarding progress, health intake, consultation details, My Plan, daily meal tracking, notifications, and privacy preferences |
| Dietitian | Assigned clients, consent-protected intake and records, consultation scheduling and agenda, catalogue-based nutrition plans, 15-day meal plans, meal library, exchange lists, plan submission, and plan version history |
| Admin | User roles and staff accounts, client assignments, package catalogue and history, manual payment verification, and audit logs |
| Staff | Dedicated dashboard, assigned clients and onboarding progress, diet plan review and publication, notifications, and profile. Payment verification and audit access depend on the permissions granted to the staff account. |

### Client journey

1. Sign up, verify the account, and accept the privacy policy. Initial setup
   supports height in centimetres or feet and inches, weight in kilograms, and a
   BMI estimate. **Skip for now** opens the client dashboard.
2. Choose a program and upload payment proof. An authorized admin or staff
   member verifies the payment. The checkout uses manual review.
3. Open **Health intake** from the dashboard or **Profile**. The four-step form
   autosaves the draft and resumes at the same step on the same device. Required
   screening fields are marked with `*` and offer explicit **No** or **None**
   answers where applicable. The alternate contact email is optional. Clients
   can start a draft before payment and submit after verification. Date of birth
   and guardian consent, where applicable, are checked before submission.
4. The assigned dietitian reviews the intake and schedules a consultation.
   The client can open consultation details from **Consultations**.
5. The dietitian submits the plan for review. Assigned staff can return it for
   changes or approve and publish it once payment is verified, health intake is
   submitted, and the consultation is complete.
6. **My Plan** shows the published schedule, portions, version, and publication
   date. A previously loaded plan can be opened offline on the same device.
   The **Meals** card uses Nepal dates and shows the selected day's meals and
   their **Pending**, **Logged**, or **Skipped** status. Clients can browse the
   plan dates and record a status for today's meals.

### Sprint 4 features

- **US34 · View my published diet plan.** The client can open their own published
  plan, see its day-by-day schedule, and reopen a previously loaded plan offline.
- **US35 · See today's meals.** Daily Meals displays foods, portions, and any
  scheduled times. It supports browsing plan dates and saves the client's meal
  statuses by date, plan version, and meal.
- **US37 · Upload a photo of my meal.** The backend accepts private, validated
  photos for scheduled meals when the client enables **Share meal photos**.
  It verifies the published plan, version, Nepal date, and meal key, including
  an original published revision. Reusing the upload ID prevents duplicate
  photos when retrying. Clients can read their own meal photos through the
  protected API, and the assigned care team can read them while sharing is
  enabled. Flutter models and a repository handle uploads, metadata, and
  previews. From **Meals**, clients can take or select a photo for a scheduled
  meal, review it, then tap **Upload photo**. The app saves the photo and upload
  ID in an account-specific queue on the device before sending. It retries
  pending photos when the signed-in app reconnects. **Meals** also lets clients
  retry or remove queued photos. The queue holds up to six photos at a time.
  Open **Uploaded meal photos** from **Meals** to browse the upload history
  and view a protected preview. Dietitians and staff can open an assigned
  client's **Records and diet plans** and choose **Meal photos** under
  **Record category** when the client enables sharing.

### Create and publish a plan

1. As the assigned dietitian, open **Assigned clients**, select a client, and
   choose **Open records and diet plans**.
2. Choose **Create new plan** to use the food catalogue and nutrition editor, or
   **New 15-day plan** to work from the assigned-client and previous-plan view.
   In the catalogue editor, select **Add food**, enter the **Assigned amount**,
   choose a **Plan day** and **Meal**, then select **Use amount**.
3. Tap a portion to change its amount, day, or meal, or select **Replace food**.
   Review the calories, protein, carbs, and fat by meal and day. The editor flags
   portions with missing nutrition and excludes them from the totals. Choose a
   catalogue entry again with **Replace food** to refresh its nutrition in the
   draft. Resolve allergy or dietary restriction warnings before submitting.
4. Select **Save plan**, then submit it. The client's care team needs at least
   one active staff member to receive the submission.
5. As assigned staff, open **New Diet Plan Submitted** and select **Review this
   plan**, or open the client's **Records and diet plans**. Select **Approve and
   publish** or **Return for changes**. The dietitian sees the return note when
   editing. After publication, the client sees the plan in **My Plan**.

Dietitians can reuse portions from their **Meal library** and make substitutions
using **Exchange lists**. Saved portions keep the nutrition values and reference
sizes for their plan version. Older portions can remain **Unscheduled** or be
assigned a day and meal. Staff see the saved totals when reviewing, admins on
the care team can see them under **View diet plans**, and clients can see them
after publication under **View nutrition** or from a diet plan notification.

For a catalogue check, assign **50 g of Chiura** to breakfast and **100 g of
Bhat** to lunch on Day 1. The daily totals should be **309 kcal, 6.34 g protein,
68.35 g carbs, and 1.14 g fat**. Change the Bhat to **150 g** and check that the
total becomes **373.5 kcal**. Save and submit the plan, then check that the staff
review and the client's published plan show the same saved totals.

## Run the app

Use Flutter **3.47.5** and Dart **3.13.4**, matching CI and the project's SDK
constraint. Android requires the Android SDK. iOS builds require macOS and Xcode.
On the Windows workspace, the SDK is at `D:\flutter`. Run these commands from
the repository root.

```powershell
flutter pub get
flutter devices
flutter run -d <device-id>
```

Debug builds check a healthy local API on port `3300` before falling back to
the configured remote API. For an Android emulator using a local API on your
computer, set `LOCAL_API_BASE_URL=http://10.0.2.2:3300/`.

Use this command to test against the configured remote API only.

```bash
flutter run -d <device-id> --dart-define=AUTO_LOCAL_BACKEND=false
```

See the [local and Render backend setup](docs/backend-selection.md) for the local
API start command, Android USB forwarding, and troubleshooting.

### Local demo with seeded accounts

Use Node.js **22**, Java **21** or newer, and the Firebase CLI. In one terminal,
start the isolated Auth and Firestore emulators with the seeded API. The demo
API uses port `3000`.

```bash
npm --prefix functions ci
firebase emulators:exec --only auth,firestore --project demo-fitnep "npm --prefix functions run demo:serve"
```

In a second terminal, run Flutter against the demo API. For the iOS Simulator,
omit `FIREBASE_EMULATOR_HOST` to use the default `127.0.0.1`.

```bash
flutter run -d <device-id> --dart-define=USE_FIREBASE_EMULATORS=true \
  --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2
```

Sign in with the emulator password `FitnepDemo123!`. Each client below starts
with a verified demo membership and is assigned to the dietitian in the same row.
These accounts are seeded only in the local `demo-fitnep` emulator. A normal
debug launch uses the live Firebase project, where they do not exist, and will
report that the email or password is incorrect. Launch with the emulator
defines shown above before signing in.

| Program | Client | Assigned dietitian |
| --- | --- | --- |
| One Month Program | `demo-basic-client@fitnep.test` | `demo-basic-dietitian@fitnep.test` |
| 3 Months Program | `demo-standard-client@fitnep.test` | `demo-standard-dietitian@fitnep.test` |
| 6 Months Program | `demo-premium-client@fitnep.test` | `demo-premium-dietitian@fitnep.test` |

- Use `demo-client@fitnep.test` to try package selection from the start,
  including the goal-based Transformation Program.
- Use `demo-admin@fitnep.test` for payment review and client assignment. Add
  `demo-staff@fitnep.test` to the client's care team to review and publish plans.
  The unassigned dietitian account is `demo-dietitian@fitnep.test`.
- For an end-to-end My Plan or Daily Meals check, complete the client's intake
  and consultation, then publish a plan with meals scheduled for the selected
  date. The demo seeds sample nutrition records and descriptive plan versions.
- For a physical Android phone or the Windows startup script, see the
  [local demo guide](docs/free-demo.md).

## Test customer reminder settings

Run the app with the seeded local demo above. Sign in as a client, open **Profile**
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
   then submit the plan for review. Have the assigned staff reviewer publish it
   before the reminder is due. Untimed meals never receive reminders.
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

## Shared backend and configuration

The shared Firebase project is `fitnep-88908`. The Flutter client uses the
[FitNep Render API](https://fitnep-api.onrender.com/) by default. The Render
configuration tracks `development` and specifies manual deploys. Use
[/healthz](https://fitnep-api.onrender.com/healthz) to compare the deployed
`build_sha` with the Git revision you are testing.
[Firebase console](https://console.firebase.google.com/project/fitnep-88908/overview) ·
[Render setup](docs/hosted-api.md)

Firebase client configuration is checked in for Android and iOS. Keep service
account credentials, Brevo keys and OTP secrets, Cloudinary credentials, and
release signing keys in the appropriate private environment. The API uses
Cloudinary authenticated storage for supported private images when
`CLOUDINARY_URL` is configured.

- [Sign-up and email verification](docs/signup.md)
- [Password recovery](docs/password-recovery.md)
- [Program catalogue and pricing](docs/default-packages.md)
- [API and Firestore developer guide](functions/README.md)

## Project structure

| Path | Purpose |
| --- | --- |
| `lib/model/` | Entities, data models, and validation |
| `lib/view/` | Screens, feature widgets, routes, themes, and assets |
| `lib/viewmodel/` | Riverpod providers, controllers, and UI state |
| `lib/repo/` | Repositories, data sources, and shared API and Firebase clients |
| `lib/widgets/` | Reusable UI components |
| `functions/src/` | Express routes, backend services, and Firebase Functions |
| `firestore.rules`, `firestore.indexes.json` | Firestore permissions and query indexes |
| `test/`, `integration_test/`, `functions/test/` | Flutter and backend tests |

Follow the existing MVVM feature subfolders when adding code.
[Flutter folder guide](lib/README.md)

## Checks and contributions

```bash
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
npm --prefix functions test
npm --prefix functions run build
```

[GitHub Actions](.github/workflows/flutter-ci.yml) runs Flutter format, analysis,
and tests. The backend job also runs the Auth, Functions, Firestore, and package
emulator checks. To run those locally, stop the demo first so the emulators can
use their configured ports.

```bash
FITNEP_RUN_TRIGGER_TESTS=true npx --yes firebase-tools@15.32.0 emulators:exec \
  --only auth,functions,firestore --project demo-fitnep \
  "npm --prefix functions run test:emulator"
npx --yes firebase-tools@15.32.0 emulators:exec \
  --only auth,firestore --project demo-fitnep \
  "npm --prefix functions run test:packages:emulator"
```

Work on your feature branch and open a PR into `development`. Include the
user-story ID, checks run, and any API or Firestore changes teammates need to
know about. Use the team's upload keystore through the ignored
`android/key.properties` file for Android distribution.
