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
