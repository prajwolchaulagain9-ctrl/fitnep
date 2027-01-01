# FitNep

FitNep is a Flutter app for Android and iOS that connects nutrition clients with
their dietitian and care team. Clients choose a program, complete intake,
attend a consultation, and receive a meal plan they can follow day by day.
The app uses Riverpod and GoRouter, Firebase Auth and Firestore, and a
TypeScript API hosted on Render. FitNep restores the user's light or dark
appearance setting on startup.

## GitHub releases

[Flutter checks](.github/workflows/flutter-ci.yml) calls the
[delivery workflow](.github/workflows/release.yml) after both Flutter and
recovery-functions checks pass. Only pushes to these branches publish an APK
and its SHA256SUMS file on GitHub Releases.

| Branch | Delivery | Signing |
| --- | --- | --- |
| development | Prerelease | Temporary runner debug key in release mode |
| main | Published release | Required android-release environment secrets |

Preview builds use the same app ID as production. Different signing keys can
require uninstalling the previous build, which clears local data. Google
sign-in requires a registered signing fingerprint and may fail on previews.

Use `version: X.Y.Z+N` in `pubspec.yaml` and increase N for each production
build. Release tags include the version, channel, build number, run ID and
attempt. Pull requests, manual checks and pushes to prajwol only run CI.

### Production signing

Before pushing to `main`, create the `android-release` GitHub Actions environment.
Restrict it to the `main` branch and configure approval where available.
Add these environment secrets, each containing the base64 encoding of the
entire file.

| Secret | File |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The app's private release keystore |
| `ANDROID_KEY_PROPERTIES_BASE64` | Java properties file with LF line endings and the four entries below |

```properties
storeFile=release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

Keep both files private. Missing signing secrets or a failed build block
publication. The previous RELEASE_ANDROID variable is no longer required.

If a release reports an incorrect keystore password, ask the signing key
owner to verify the original pair locally with Java 17 or newer.

```sh
java scripts/CheckAndroidSigning.java /path/to/release.jks /path/to/key.properties
```

The first path selects the keystore, just as CI overrides `storeFile`.
Use Java properties syntax without surrounding quotes. Escape literal
backslashes as `\\` and avoid unintended trailing spaces in passwords.
After verification, update both Base64 secrets together under Settings →
Environments → android-release. Environment secrets override repository
secrets of the same name. Keep the original signing key for app updates.

## Current app flow

The app covers onboarding, consultations, meal planning and publication,
daily meal tracking, progress records, Support Chat, and meal photo feedback.

### Client journey

1. Sign up or sign in with email or Google. Complete email verification when
   prompted and accept the privacy policy. Initial setup supports height in
   centimetres or feet and inches, weight in kilograms, and a BMI estimate.
   **Skip for now** opens **Home**.
2. Open **Packages**, choose a program, and submit payment proof. An admin or
   staff member with payment permission verifies it manually. **Membership**
   shows the program status and payment history.
3. Open **Health intake** from **Home** when prompted or use **Profile → Health
   information**. The four-step form autosaves the draft and resumes at the same
   step on the same device. Required fields use `*` and offer **No** or **None**
   where applicable. An alternate contact email is optional. Clients can start
   a draft before payment and submit after verification. The app checks date of
   birth and guardian consent where applicable before submission.
4. The assigned dietitian reviews the intake and schedules a consultation.
   Open **Consultation** to see upcoming and past appointments and their details.
5. Follow the payment, intake, consultation, and publication steps on the Home
   progress card. The card hides when all onboarding steps are complete.
   Upcoming consultations remain visible on Home, and past appointments appear
   in **Consultation**. The meal plan appears when staff publish it.
6. Open **My Plan**, choose **Meals** inside the published plan card, and select
   a **Plan day**. The card shows the plan version, publication date, portions,
   and calories, protein, carbs, and fat for the day and each meal.
   Partial totals show how many portions were excluded. Plans without usable
   nutrition values show **Nutrition totals unavailable**. The newest cached
   plan can be reopened offline on the same device.
7. Use the separate **Meals** shortcut at the top of **My Plan** to browse
   plan dates in Nepal time. The publication date is Day 1 for newly published
   plans. Record today's meals as **Logged** or **Skipped**. Meals awaiting a
   status show **Pending**.

**Home** shows BMI and weight from the latest submitted measurements, with
initial setup as a fallback. **Quick access → Progress** opens BMI, check-ins,
and weight history. The first BMI check-in is due 15 days after the first
verified meal plan publication. A new check-in opens every 15 days on the
Nepal calendar. When it is due, select **Record check-in** on **Home** or
**Progress**, enter your current weight, and select **Save check-in**. Clients
under 18 also enter their height. Adults use their saved height. **Progress**
shows the saved check-in, measurement history, and the next due date. The
optional weight reminder has its own schedule.

**Explore** opens the client stories page. **Wellness Essentials** shows a
coming-soon screen, and **Workout Routine** is locked. Sleep and steps remain
disconnected. Use the Home bell for notifications and the avatar for
**Profile**, where clients can edit health information, privacy preferences,
and reminder settings.

### Admin workspace

- Use **Clients** to view client accounts, assigned dietitians, onboarding
  status, and payment history. In **Users and roles**, use **Assign care team**
  on the client account to choose their dietitian and staff reviewers.
- Use **Payments** to verify submitted payment proofs or reject them with a
  reason. Use **Package management** and **Package history** to maintain the
  program catalogue, including goal-based programs.
- Use **Staff accounts** and **Users and roles** to manage accounts, roles, and
  staff permissions. Staff access to the payment or plan review queue can be
  granted here. Admins can open **Audit logs** and view plans for clients they
  are assigned to.

### Dietitian workspace

The dietitian dashboard shows assigned clients, clients awaiting plan review,
today's consultations, and plans to prepare or revise. Use **Clients** to open
an assignment and **Agenda** to manage consultations.

1. Open the assigned client and use **Open full intake form** to review submitted
   information when sharing is enabled. Schedule the consultation and mark it
   complete after it takes place.
2. Select **Open records and diet plans**. **Create New Plan** opens the
   catalogue editor. **Previous Plans** lets you review assigned clients,
   previous plans, intake, and weight history before opening the same editor.
3. With **Day-wise meals**, use the day roller to switch days, **+** to add
   days in batches, and **Copy day** to reuse meals. Select a meal, choose
   **Add food**, enter the **Assigned amount**, and tap **Use amount**. With
   **Flat food list**, choose the day and meal in the amount dialog.
4. Review the calories, protein, carbs, and fat by meal and day. The editor
   identifies portions with missing nutrition and excludes them from the
   totals. **Replace food** refreshes a catalogue item's nutrition in the draft.
   Address allergy and dietary restriction warnings before submitting.
5. Select **Save plan**, then **Submit for review**. The client needs
   **Share nutrition records** enabled and an active staff reviewer on their care
   team.
   Use the plan history to review prior versions. If staff return a plan,
   review the note, make the changes, and resubmit.

The **Meal library** provides reusable meals, and the exchange lists
under **Food Alternatives** provide alternatives in the day-wise editor. Dietitians also
approve there which foods clients may swap. Clients use **Swap food** in **Meals** to
replace one food on one day; the published plan does not change. Published plans keep the saved nutrition
values and reference sizes for their version. Unscheduled portions appear
separately from scheduled totals. Free-text meals remain readable and show
nutrition totals as unavailable.

### Staff review and publication

1. Find the submitted plan in the **New Diet Plan Submitted** notification,
   in the client's **Records and diet plans**, or under **Plan reviews** when
   queue access is enabled.
2. Review the saved meals, portions, and warnings. **Return for changes**
   sends a note to the assigned dietitian. **Approve and publish** makes the
   plan available in **My Plan** after payment is verified, intake is submitted,
   and the consultation is complete.

Staff can follow their assigned clients' onboarding progress from **Clients**.
Payment verification and audit-log access depend on the staff account's
permissions.

### Support Chat

The client's support conversation opens after the first diet plan is
published. Enable **Share Support Chat** in **Privacy preferences** to send
messages. Staff use the **Chat** inbox to see assigned conversations, latest
messages, and unread counts. Chat supports replies, sent and seen indicators,
protected image and PDF attachments, voice messages, and retrying queued sends
after reconnecting. Quick replies fill the composer so clients and staff can
edit the text before sending. Staff can use **Escalate concern** to refer a
written summary to the assigned dietitian, who handles it under the dietitian
escalation workspace.

### Meal photos and feedback

1. As the client, enable **Profile → Privacy preferences → Share meal photos**,
   then open **My Plan → Meals** using the shortcut at the top. On a scheduled
   meal, take or select a photo, preview it, and tap **Upload photo**. The app
   retries queued uploads on reconnect using the same upload ID. Uploaded
   photos stay available under **Uploaded meal photos**.
2. As assigned staff, open **Home → Meal photos**. Filter the oldest-first
   queue by client, Nepal upload date, or review status. Select **View photo**
   to open the protected preview. Staff can also open the same preview from
   the client's records or from the photo message in Support Chat.
3. Choose **On track** or **Needs improvement**, write a short comment, and
   select **Send feedback**. The photo moves from **Pending** to **Reviewed**
   once the server confirms the submission. Returning to the queue refreshes
   the active filters.
4. As the client, open the **Meal photo feedback** notification to see the
   original photo and its feedback, or refresh **Meals** and check the feedback
   beside the matching meal. Both show the rating, comment, author, and review
   time. Clients keep access to their own feedback if they turn sharing off.
5. Staff photo access requires an active assignment and the client's **Share
   meal photos** preference. If a concern needs professional judgment, select
   **Open Support Chat to escalate** and use **Escalate concern** there.
   Dietitians receive the written escalation and have no access to routine meal
   photos.

### Check published nutrition totals and BMI

1. In **Create New Plan**, add **50 g of Chiura** to breakfast and **100 g of
   Bhat** to lunch on Day 1. The meal totals should be **180 kcal** and **129
   kcal**. The daily total should be **309 kcal, 6.34 g protein, 68.35 g carbs,
   and 1.14 g fat**.
2. Save and submit the plan, then approve and publish it as assigned staff.
   Sign in as the client, open **My Plan → published plan card → Meals**, and
   select **Day 1**. Compare the daily and meal totals with the saved plan.
3. If the plan contains another day, switch to it with **Plan day** and check
   that the meals and totals match that day.
4. Open **Progress**. Check that the BMI uses the latest submitted height
   and weight. With a first publication at least 15 days ago and a check-in
   due, select **Record check-in** and enter weight. Check that the pop-up also
   asks clients under 18 for height. Select **Save check-in**, then verify
   **Recorded**, the updated measurement history, and the next check-in date.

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

### Run Flutter checks before pushing

Run the same dependency, formatting, analysis, and test checks as GitHub Actions
from the repository root. On Windows, use Git Bash.

```bash
bash scripts/check-flutter.sh
```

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
- For an end-to-end check, complete the client's intake and consultation, then
  publish a catalogue-based plan to check nutrition totals in **My Plan**.
  To check meal tracking, use the separate **Meals** shortcut and choose a date
  covered by the published plan. The demo seeds sample nutrition records and
  descriptive plan versions.
- For a physical Android phone or the Windows startup script, see the
  [local demo guide](docs/free-demo.md).

## Test measurements and progress photos (US42)

The client opens **Home → Progress → Update measurements**, edits height and
weight in the existing intake form, then submits it. Submitted versions appear
in dated measurement history. Height and weight remain the supported measurements.

For photos, turn on **Profile → Privacy preferences → Share progress photos**.
Open **Progress → Add progress photo**, select the camera or gallery, review
the preview, then tap **Upload photo**. **View photo history** lists saved photos
with the newest first. Tap a date to open a protected, zoomable preview.

The assigned dietitian opens **Clients → client → Records and diet plans**.
Select **Measurement history** to see dated height and weight, or **Progress
photos → View photo history**. Measurement reads require **Share nutrition
records**. Photo reads require **Share progress photos**. Other clients,
unassigned dietitians, staff and admins cannot read this progress history.

Turn progress photo sharing off as the client. Further uploads are blocked.
The client retains access to saved photos. The dietitian loses access, including
an open preview after the next access check (on app resume or within 30 seconds
while the app is active). These photos use a separate consent from routine meal photos.

For live testing, deploy the updated API to Render and rebuild or fully restart
Flutter with this checkout. The local demo uses the API in the local checkout.
No Firebase document migration is required.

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

Weight history uses submitted versions of **Health information**. FitNep
schedules weight reminders after the client enables **Weight Update Reminders**
and sets a schedule.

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
| `lib/admin/`, `lib/client/`, `lib/dietitian/`, `lib/staff/` | What belongs to one role |
| `lib/<feature>/` | Features several roles use, such as `nutrition/` and `support_chat/` |
| `lib/shared/`, `lib/routes/` | Shared widgets, theme and API client; app routes |
| `assets/` | Images, icons, and fonts |
| `functions/src/` | Express routes, backend services, and Firebase Functions |
| `firestore.rules`, `firestore.indexes.json` | Firestore permissions and query indexes |
| `test/<feature>/`, `integration_test/`, `functions/test/` | Flutter and backend tests |

Put new code and its tests in the folder of their feature.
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
