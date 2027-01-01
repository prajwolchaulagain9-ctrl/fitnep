# FitNEP development log

Newest entries first.

## 2027-01-01 — Merge of `development`: allergy and dietary checks for food swaps

`origin/development` (`65ac7f6e`) merged into `integrate-development-dec31`. 11 conflicts.

- **New:** the server screens food alternatives against the client's saved allergies and dietary
  restrictions, and the app explains why there is nothing to offer or why a swap was refused.
  Rules and response codes: `functions/README.md`.
- **Moved:** the new Flutter files are in `lib/client/widgets/` and `lib/nutrition/models/`.
  Nothing returned to the old folders.
- **`exchange_lists.test.ts` stays deleted.** Its six new groups of screening cases are now in
  `food_swap_serving.test.ts`. A seventh, for paneer, became a row in one of them.
- **Kept:** our test that foods from the old catalogue send no ID, and the background step
  saving, which this merge does not touch.

| Suite | Before | After | Result |
|---|---|---|---|
| Flutter (`test/`) | 174 | 187 | passed |
| Backend, no emulator | 28 | 34 | passed |
| Backend emulator | 129 | 129 | passed |
| Package emulator | 3 | 3 | passed |
| Integration (`integration_test/`) | 11 | 13 | not run on a device |

- The two new integration tests repeat Flutter ones.
- **Open:** testing on a phone, and deploying the backend before the app.

## 2027-01-01 — Background step saving, from `origin/dilochan`

Ported by hand from `origin/dilochan` (`43d8ef82`) into the feature folders; no merge. How it
works and its limits: `docs/PROJECT_CONTEXT.md` (Background step saving).

- **Kept:** the Android worker and its 15-minute schedule, the separate background permission,
  retries, the status on Health Data, and the last reading staying visible when a refresh fails.
- **Changed:** the worker uses the app's own upload with whole Nepal days. The original wrote to
  Firestore directly, which the security rules refuse, used the phone's time zone, added up
  records, depended on sharing and retried without a limit.
- **Left out:** the "Last synced" text, retry buttons on the Daily Activity cards, the native
  Firebase libraries and manual WorkManager start-up.
- **Fixed in review:** a late permission check could turn the schedule on again after a
  disconnection, and Health Data could say "on" without "Remember me" or after a failure.
- **New dependency:** `androidx.work:work-runtime:2.9.0`. No server change.

| Check | Result |
|---|---|
| Flutter (`test/`) | 164 before, 174 now; all passed |
| Analysis and formatting | clean |
| Release APK, built in a separate copy | built; contains the worker and its Dart entry point |
| Backend tests | not run, no backend code changed |

- **Open:** testing on a phone, and the Play Console declaration for reading health data in the
  background.

## 2027-01-01 — Merge of `development`: food alternatives and swaps

`origin/development` (`0a96ceb2`) merged into `integrate-development-dec31`. 27 conflicts.

- **New:** food alternative approvals with history, and client food swaps (US51). See
  `docs/PROJECT_CONTEXT.md`.
- **Moved:** `development` still used the old folders. Its new code is now in `lib/nutrition/`
  and `lib/client/`, and its tests in `test/nutrition/`, `test/client/`, `test/dietitian/` and
  `test/shared/`.
- **Health data:** our Health Connect rules stay. Daily Activity takes the simpler layout from
  `development`. Its debug logs were left out because they printed health readings.
- **Also from `development`:** new splash images, Skip on the welcome page opens sign-in,
  archived custom foods cannot be added to exchange lists, and changes to the release workflow.

| Suite | Before | After | Result |
|---|---|---|---|
| Flutter (`test/`) | 112 | 163 | passed |
| Backend, no emulator | 25 | 28 | passed |
| Backend emulator | 87 | 128 | passed |
| Package emulator | 3 | 3 | passed |
| Integration (`integration_test/`) | 10 | 11 | not run |
| **Distinct tests** | **235** | **330** | 322 run, all passed |

- Three integration tests repeat Flutter ones, so "distinct" counts them once.
- Flutter analysis, formatting, type check and backend build are clean. A release APK was
  built, without the release signing key.
- **Open:** testing on a phone, the integration tests, and deployment.

## 2026-12-31 — Test suite cut to 235 tests

Team leader's decision: keep about 200 meaningful tests. Only tests, test scripts and
documentation changed; no app or server code.

| Suite | Before | After |
|---|---|---|
| Flutter (`test/`) | 1,818 | 112 |
| Backend, no emulator | 348 | 25 |
| Backend emulator | 389 | 87 |
| Package emulator | 13 | 3 |
| Integration (`integration_test/`) | 11 | 10 |
| **Distinct tests** | **2,567** | **235** |

- "Distinct" counts a test once when two commands run it. Two integration tests repeat
  Flutter ones. One integration test needs the live Firebase project and was not run.
- **Kept first:** sign-in, sessions, password recovery, roles, payments, privacy and sharing,
  plan publishing, Support Chat access and deletion, shifts and attendance, reminders, and all
  19 staff-weight tests. Security rules are mostly tested on the emulators, against the real
  server code and Firestore rules.
- **Merged:** 13 design rules and their exception checks are one test, and so are the 12
  shared allergy cases.
- **Less covered now:** Flutter line coverage fell from 88% to under half. Most narrow-screen,
  dark mode, loading and error states, exact light colours, the older plan editors, plan
  comparison, exchange lists, badges and calculations at edge values have few or no tests.
  Check these by hand when they change.
- **Final audit:** the first cut left 222 tests. 13 came back because nothing else tested their rule:
  meal-photo privacy, chat retries, follow-up access, progress-photo consent, blocked results when
  the audit log fails, staff deactivation, overlapping shifts, client flags, unsafe uploads (two),
  expired signup codes, unverified emails and a failed meal save.
- `test:emulator:all` always gives the backend 60 seconds to load. The two tests that were
  skipped with triggers on are gone, and so is `test:meal-adherence:emulator`.

## 2026-12-31 — Simple feature folders instead of MVVM

Team leader's decision, requested by the owner. No behaviour change; US49 was not started.

- **Why:** MVVM split every feature over four top-level folders and added rules the team does not
  need. No other formal architecture replaces it.
- **Folders:** `lib/model`, `lib/repo`, `lib/viewmodel`, `lib/view` and `lib/widgets` are gone. Code
  is in one folder per role (`admin`, `client`, `dietitian`, `staff`) or feature (`nutrition`,
  `packages`, `support_chat` and others), plus `shared` and `routes`. The mixed `authorization`
  folder was divided over the features it served. Pictures and fonts moved from `lib/view/assets/`
  to `assets/`. Entries below use the old paths. Guide: `lib/README.md`.
- **Removed:** nine pass-through "use case" classes in eight files; their controllers now call the
  repository directly. Useful repositories, services, models and Riverpod providers stay.
- **Earlier audit of the same day:** its MVVM layer rules and `architecture_test.dart` are gone. Its
  small shared files (weight validation, route session, theme button, temporary-password request)
  stay, because several places or tests use them.
- **Tests:** in `test/<feature>/`, without layer subfolders. The two architecture tests were removed;
  no other test was removed or weakened. The 11 behaviour tests of the audit stay: payments,
  temporary password, account access and care team, consultations, plan review and client
  deactivation. The design check now covers screens and widgets in every feature folder.
- **Results:** Flutter 1,818 passed (1,820 before; 1,807 before the audit); line coverage 88.2%, as
  before. Backend unit 348 passed. Analysis, formatting, type check, backend build and app asset
  bundle are clean. The emulator suites were not run again: in the backend only comments and one
  file path in a unit test changed.

**Still open:** not tried on a phone. Unused code such as the staff weight screens, and the largest
screens, are separate tasks.

## 2026-12-31 — Support Chat: "Delete for me" on meal photos

Requested by the owner. Since 2026-12-27, "Delete for me" on a meal photo hid it from everyone.

- **Cause:** a stored photo message had to have exactly the photo fields, plus an optional read
  receipt. "Delete for me" adds `hidden_for`, so the whole message counted as damaged.
- **Fix (server only):** `toSupportChatPhotoMessage` also accepts `hidden_for` and the first
  version's `hidden_by_sender`, each only with a valid value. Any other field still makes the
  message invalid. `visibleSupportChatMessage` decides who it is hidden from, as for text and
  attachments. The app needed no change.
- **Photos hidden earlier** are visible to the others again and stay hidden from whoever hid them.
  No stored data is changed.
- **Tests:** three new backend tests and one app test, and the attachment test also covers staff.
  Flutter 1,807 passed; backend unit 348 passed; `test:emulator` 387 passed and 2 skipped (both
  passed in a separate run without triggers); packages 13 passed. Analysis, formatting, type check
  and build are clean.

**Still open:** not tested on a phone or deployed.

## 2026-12-31 — Support Chat: no deletion for everyone

Owner decision of 2026-12-24, confirmed 2026-12-28. The chat update of 2026-12-27 had brought
"Delete for everyone" back.

- **Server:** the message route refuses the `delete` action for every role, before reading or
  writing anything: 400 for clients and staff, 403 for dietitians and admins. No message changes
  and no deletion is audited.
- **App:** the option, its confirmation and its request are gone.
- **Unchanged:** "Delete for me", editing for five minutes, clear, archive, mute, routes, Firestore
  rules and stored data. Messages deleted for everyone earlier stay hidden, and their audit
  entries can still be read.
- **Tests:** three new backend tests (refusal for every role without an emulator; attachments and
  meal photos; messages deleted since 2026-12-27 stay hidden), three updated. Flutter 1,806 passed;
  backend unit 347 passed; `test:emulator` 385 passed and 2 skipped (both passed in a separate
  run without triggers); packages 13 passed. Analysis, formatting, type check and build are clean.

**Still open:**

- "Delete for me" on a meal-photo message hid it from everyone. Fixed the same day; see the entry
  above.
- Not tested on a phone or deployed. Deploy the backend before the app.

## 2026-12-30 — US47: demo clients could not save step data

Found by the owner while testing on a physical phone: saving a step goal and saving steps both
showed "You do not have permission to access this feature."

- **Cause:** both saves need the current privacy policy (version 3). The phone used
  `demo-basic-client`, which had accepted version 2. A demo restart renewed only `demo-client`,
  and emulator builds skip the privacy step, so the client was never asked. Roles, permissions
  and Firestore rules were correct and are unchanged.
- **Fix:** the demo server now renews the acceptance of all four built-in clients at startup
  (`functions/src/demo_consent.ts`). It leaves their sharing choices alone. The server's checks
  and the app are unchanged. Restart the demo to apply it.
- **Tests:** two new regression tests, for the step goal and the step history. Step goal 6 of 6,
  step history 25 of 25, security 26 of 26, roles 150 of 150 and backend unit tests 411 of 411
  passed. A demo server on separate ports refused both saves before the restart and accepted them
  after it, for all three affected clients.

**Still open:** repeating the test on the phone after a demo restart. A client registered in an
emulator build still cannot save step data.

## 2026-12-30 — US47: full validation before commit

Requested by the owner. Checks all of US47 (step goal, step history, Health Connect and partial
permissions) as merged with `development`. No source code or test was changed. Everything ran on
an exact copy of the working files, with its own emulator ports; the demo emulator was not used.

| Check | Result |
| --- | --- |
| Backend type check and build | Passed |
| Backend unit tests | 411 of 411 passed |
| Emulator suite, with the Firestore triggers | 519 passed, 0 failed, 2 skipped |
| Roles suite, without the triggers | 150 of 150 passed |
| Package emulator suite | 13 of 13 passed |
| `dart format` on `lib`, `test` and `integration_test` | 725 files, no changes needed |
| `flutter analyze` | No issues |
| Full Flutter suite, in two halves | 1,943 of 1,943 passed |
| Debug APK | Built |

- The 2 skipped tests are in the roles suite and skip by design while the triggers run. Both
  passed in the run without them. Some tests are in more than one suite, so the numbers must not
  be added up.
- The emulator suite included the Firestore trigger suites and `auth-emulator.test.cjs`, which
  the earlier US47 entries list as not run.
- The older failures named in the earlier US47 entries no longer occur.

**Still open:** testing on a physical phone, a release build, and running the `integration_test`
files (they were only formatted and analysed). Real permission screens and real step data are
therefore unproven. Not deployed.

## 2026-12-30 — US47: partial Health Connect permissions

Requested by the owner. Changes only the app's Dart code: no change to the backend, the
Android code, or the privacy and upload rules.

Root causes:

- The app kept only "partially granted", not which data was allowed. The screens guessed, and
  Home still offered "Connect" to a client who was already connected.
- Pressing "Request Permission" twice could lose the permission just given.
- An error during a later request ended a working connection.
- A disconnection in the running app also stopped readings for the next client on the phone.
- After Android's answer the client landed on the explanation page again.
- "Try again" on Health Data did not check a failed connection again.
- The Steps Counter could briefly show old steps after the steps permission was removed.

Fixes and affected areas:

- **State** (`health_connect_service.dart`, `client_health_data.dart`,
  `health_data_sync_controller.dart`): `healthPermissionsProvider` holds exactly what is
  allowed, and a change of it reads the days again. One request at a time, a failed request
  keeps a working connection, and disconnecting is remembered per account.
- **Home, Steps Counter, Health Data and Daily Activity:** name what is not allowed and keep
  the allowed readings. Home and Health Data check a failed connection again.
- **Permission pages:** "Review permissions" lists all four permissions, asks for the missing
  ones and links to Health Connect settings. The explanation page closes after the answer.
- **Shared wording and actions:** `lib/view/client/widgets/health_permissions.dart`.

| Check | Result |
| --- | --- |
| Full Flutter suite, in two halves | 1,943 of 1,943 passed (32 new) |
| `flutter analyze` | No issues |
| `dart format` on `lib` and `test` | Clean |

The backend tests and the Android build were not run again for this change, because neither
changed. Both ran later that day; see the validation entry above.

**Still open: testing on a physical phone.** Android's real permission screen (also after
refusals), the settings button on different Android versions, and removing and restoring
permissions with real readings have not been checked.

## 2026-12-29 — US47: Health Connect integration

Requested by the owner after `development` was merged into `barsha` (`c28b136`). State and
limitations: `docs/PROJECT_CONTEXT.md` (US47). The merge had brought only formatting changes
to the Health Connect code; the Android side was still a placeholder. No change to the
backend, Firestore rules, package name, Firebase configuration, signing or version.

- **Android:** read-only permissions for steps and exercise, daily totals from Health
  Connect's own aggregation, links to its settings and to the store, and its privacy link to
  FitNep's Privacy Policy. New libraries: `androidx.health.connect:connect-client` 1.1.0 and
  `kotlinx-coroutines-android` 1.10.2. The lowest Android version stays 7.
- **Connection:** kept per account on the phone, so disconnecting survives a restart and
  another client must connect for themself.
- **Reading:** Nepal days, today and the 29 before it. Missing steps are no longer shown as 0.
- **Saving:** whole-day step totals to the existing `PUT /clients/:id/activity-days`,
  whatever the client shares. No activity minutes and no mock data.
- **Screens:** clearer wording on Health Data, the permission pages, Step history and the
  deletion page; a settings link, "Get Health Connect" and a message when saving failed.

Automated tests, on separate emulators where needed:

| Check | Result |
| --- | --- |
| Backend unit tests | 406 of 406 passed |
| Emulator: step history | 24 of 24 passed |
| Emulator: security, sessions, step goal, meal adherence, engagement | 69 of 69 passed |
| Emulator: roles and permissions | 150 of 150 passed |
| Sign-in, privacy and hosted API | 28 of 28 passed |
| App upload code against the real backend code | 5 passes in a row, temporary script |
| Full app suite, **before the final fix** | 1,757 passed, 11 failed, 1 file did not compile |
| Step goal and Health Connect tests, **after the final fix** | 51 of 51 passed |

- The file that did not compile was `step_goal_test.dart`: today's steps can now be missing.
  It was corrected, and one condition in `step_upload.dart` was simplified without changing
  what it does. **The full app suite was not repeated after that.**
- 8 of the 11 failures are known Home and Progress layout tests. The other 3 also fail on the
  committed merge without US47: two design rules broken by `food_alternatives.dart`, and
  "older structured meals without a clock time" in `client_records_page_test.dart`.
- The upload script's first complete attempt was refused at sign-in (401), most likely
  because a leftover test run used the same ports.
- Dart analysis and formatting: clean. `flutter pub get` did not change the lock file.
- A debug APK was built.
- **Not verified:** nothing was run on a physical phone or an Android emulator, so real
  permission screens and real step data are unproven.
- **Not run:** a release build, `flutter clean`, `flutter run`, the Firestore trigger suites,
  `auth-emulator.test.cjs`, and the emulator suites of other features (such as staff shifts,
  meal library and plan templates).
- Not deployed.

## 2026-12-29 — US47 Unit 2B: step history, privacy and deletion in the app

Owner-approved. State, release warnings and limitations: `docs/PROJECT_CONTEXT.md` (US47).
App only: no backend or Firestore rule change, and the Unit 1 step goal is unchanged.

- **2B-A:** step-history model, repository and provider on `GET` and `DELETE
  /clients/:id/activity-days`.
- **2B-B:** Step history page, one Nepal week at a time, opened from a new card on Health
  Data. Missing days say "Not recorded"; a saved zero says "0 steps".
- **2B-C:** the page and Privacy preferences explain activity sharing. The records page no
  longer offers admins "Device activity". Policy version and wording unchanged.
- **2B-D:** permanent deletion with a tick and a separate button. Clients who have not
  accepted version 3 can delete from the privacy step through the deletion-only session, with
  its own HTTP client; no normal session is started, stored or needed. An old sign-in or
  ended session asks them to sign in again.
- **2B-E:** regression tests, below.

Not included: a care-team history screen. Health Connect reading and uploads followed the same
day (entry above).

Tests:

- Full app suite: 1,743 passed, 14 failed. The same 14 Home, Progress and health overview
  tests failed on a copy of the code from before Unit 2B, so they are pre-existing.
- App integration tests against the real backend code passed on separate local emulators:
  normal and restricted deletion, repeated deletion and an outdated policy. They were run
  once with a temporary script that is not in the repository.
- Dart analysis and formatting of the changed app code: clean.
- **Not run:** the backend suites, the Firestore trigger suites, `auth-emulator.test.cjs`
  and tests on a phone.
- Not deployed.

## 2026-12-29 — US47: deletion-only session (backend)

Owner-approved. Rules: `docs/rbac.md` (Daily step history); contract for the app:
`functions/README.md`.

- `POST /sessions/step-history-deletion` lets a signed-in client who has not accepted the
  current policy delete their own step history, and nothing else. It lasts 5 minutes, one per
  sign-in, and is never renewed. It needs a sign-in from the last 15 minutes.
- It has its own header and collection, so the normal session check cannot accept it. Normal
  sessions and policy enforcement are unchanged. One new deny rule in `firestore.rules`.
- No app screen in this entry; Unit 2B, above, added it.

Tests:

- Eight new emulator tests; all 24 in that file pass, including deletion and simultaneous
  uploads.
- Regression: backend unit list 405 passed; session, security, step goal, water and meal
  adherence emulator suites 69 passed; RBAC emulator suite 150 passed; auth, privacy and API
  suites 110 passed (some overlap with the unit list). TypeScript type check clean.
- Not run: the other emulator suites, the Firestore trigger suites, `auth-emulator.test.cjs`
  and the app tests (no app file changed). Not deployed.

## 2026-12-29 — US47: delete step history without the new policy

Owner-approved. Rules: `docs/rbac.md` (Daily step history).

- The hosted session check no longer asks for the current privacy policy on
  `DELETE /clients/:id/activity-days`, and only there (`platform_sessions.ts`,
  `http_app.ts`). Every other check stays; `GET` and `PUT` still need the policy.
- Limit at that point: it worked only while a hosted session was open. The entry above
  removes it.

Tests:

- Four new hosted emulator tests; all 16 in that file pass, including deletion and
  simultaneous uploads.
- Regression: backend unit list 405 passed; session, security, step goal, water and meal
  adherence emulator suites 69 passed; RBAC emulator suite 150 passed; auth, privacy and API
  suites 110 passed (some overlap with the unit list). TypeScript type check clean.
- Not run: the other emulator suites, the Firestore trigger suites, `auth-emulator.test.cjs`
  and the app tests (no app file changed).

## 2026-12-29 — US47 Unit 2A: daily step history (backend)

Owner-approved. Rules: `docs/rbac.md` (Daily step history); remaining limitations:
`docs/PROJECT_CONTEXT.md` (US47).

- `GET`, `PUT` and `DELETE /clients/:id/activity-days` (`functions/src/activity_days.ts`):
  one total per Nepal day in `client_activity_days/{clientId}/days/{YYYY-MM-DD}`, stored
  whatever the client shares, read by the assigned dietitian and staff only while it is
  shared, never by admins.
- Repeats, older readings, corrections and several installations never inflate a day.
  Collisions give a retry-safe 503.
- Permanent deletion raises a `generation` in the parent document, so it applies to all
  readers at once and old uploads cannot restore deleted days.
- The old `activity-data` upload answers 410. Its records stay readable, but no longer by
  admins.
- Privacy policy version 3 in the backend and the app (wording and version only).
- Unit 1 code is unchanged. One line of its emulator test now expects 410 instead of 403
  from the old upload.

**Release warnings (policy version 3):**

Kept up to date in `docs/PROJECT_CONTEXT.md` (US47). Version 3 needs the Unit 2B app.

Tests:

- Backend unit list: 405 passed. TypeScript type check clean.
- Main emulator suites, on separate ports: 397 passed, 12 of them new.
- Auth, privacy and API suites with emulators: 110 passed; some are also in the unit list.
- App tests related to the policy: 267 passed. Dart analysis and formatting of the changed
  app code clean.
- **Not run:** the Firestore trigger suites and `auth-emulator.test.cjs`, which need the
  Functions emulator, and the full app suite. The 14 known Home failures and hangs were not
  rechecked. This is not a project-wide verification.
- These emulator tests ran without hosted sessions; the entry above adds them.
- Not deployed and not tested on a phone.

## 2026-12-29 — US47 Unit 1: daily step goal

Owner-approved. Rules: `docs/rbac.md` (Daily step goal); state and known
limitation: `docs/PROJECT_CONTEXT.md` (US47).

- Backend: `GET` and `PUT /clients/:id/step-goal` (`functions/src/step_goals.ts`),
  client only, with a revision check, one history entry per changed Nepal day and an
  audit event without the number. Firestore rules deny direct access.
- App: `StepGoalCard` on Health Data. Without step data there is no percentage.
- Also changed on that page: "today" is the Nepal date; plain error messages; an empty
  state instead of "Could not load" when the phone is not connected; the value and its
  source badge wrap at 320 px.
- Not part of this unit: real Health Connect reading, built later the same day.

Tests:

- Backend: 393 passed (387 plus 6 session tests). Emulator suites on separate ports:
  step goals and water 24 passed, security and RBAC 176 passed. The other emulator
  suites were not run.
- Flutter: 21 new tests passed; analysis clean. Full suite: 1,698 passed, 14 did not
  pass. The same 14 also fail on the unchanged commit `f6f7825`: 12 fail and 2 hang, all
  on the client Home, whose Health Data card overflows at 320 px with 2x text.
- The format check fails for seven older files that this work did not touch.
- Not tested on a phone.

## 2026-12-26 — Dietitian profiles

Owner-approved upgrade of the existing "Our dietitians" page. App only: no
backend or Firestore change, and the Home entry is unchanged.

- Listing: one card per dietitian with photo, name, designation, current
  hospital role (if any), highest qualification, short introduction and View
  Profile.
- New public page `/dietitians/:id`: about, expertise, qualifications,
  experience, and training and achievements. An unknown address shows "Profile
  not found".
- Content comes from the supplied CVs, the owner's brief and Dt. Pratik Ojha's
  hospital profile. Left out: contact details, addresses, referees, school
  results, client counts and community awards.
- Photos are cropped in the app; the files are unchanged. The crop of Dt. Pratik
  Ojha's photo hides a "Dr." coat badge and an image-editor mark.

Tests:

- Flutter: analysis and formatting clean. Full suite in two shards: 1,504 passed,
  0 failed. New tests cover photo loading, the right content for each dietitian,
  back navigation, both themes, and 320 px width at 2× text.
- Physical device: tested successfully by the owner on an Android phone (profiles,
  photos, navigation and layouts).

## 2026-12-26 — Client engagement and Water Tracker

Owner-approved. Rules: `docs/rbac.md` (Water, goals and badges); state:
`docs/PROJECT_CONTEXT.md`.

- Backend: water by server Nepal date with request IDs, undo and history; water
  target by the assigned dietitian (new dietitian-only permission
  `manage_client_water_targets`); goals, streak and badges in
  `client_engagement`, saved with the meal or water that changed them. Firestore
  rules deny direct access. Meals recorded before a same-day republish still
  count (`mealStatusesAcrossVersions`).
- App: Home shows badges, goals and streak under the health cards; redesigned
  Water Tracker; "Recorded before plan update" on Meals; water target on the
  dietitian's client page.
- Undoing water can reverse only badges that water can cause, on the day they were
  earned. A review found that Meal Champion could also be reversed when the plan
  grew that day; this is fixed and tested.

Tests:

- Backend unit tests: 384 passed. Emulator suites, one process per file: all
  passed except `workflow_trigger_emulator`, which waited too long for one
  notification while two emulator sets ran together; alone it passed (2 of 2). The
  RBAC suite without triggers: 148 passed.
- Running all emulator suites in one process ran out of memory (2 GB heap) after
  many failures. Run them one file at a time.
- Flutter: analysis and formatting clean. Full suite in two shards: 1,481 passed,
  0 failed.
- Fixed the sign-out test "Given an unremembered session" in
  `authentication_flow_test.dart`, which passed only after an earlier test in the
  file. Root cause: test isolation; each test now initializes its own fake
  `SharedPreferences`. Results: alone, passed; whole file, 6 of 6; the file in two
  shards, 3 of 3 and 3 of 3; three shuffled orders, all passed. Production
  authentication code was not changed.
- Not done: phone test and deployment (backend and rules before the app).

## 2026-12-26 — Dark mode phase 2: surfaces and components

Six small refinements after a read-only audit, each with its own commit. All
apply to dark mode only: `light_theme_lock_test.dart` still passes, and the light
mode images compared before and after each task were identical. The palette of
phase 1 stays; the only additions are the two approved values `#363D3A` (card
border) and `#5FB584` (filled buttons). Layouts, routes, permissions and behaviour
are unchanged. Analysis and formatting were clean after every task.

**1. Nutrition panels** (`5b728b2`)

- The meal nutrition summary (`DietPlanNutritionSummary`) uses the featured
  surface instead of the card colour, in My Plan, the plan views, the meal library
  and the plan editors. The green daily summary is unchanged.
- Tests: new `nutrition_panel_surface_test.dart`. The 723 related tests passed;
  the full suite was not run for this task.

**2. Menus, selected rows and the sheet handle** (`ebe8ca0`)

- Changed in the theme: dropdown menus are `#262B29`, selected rows (training
  place, current dietitian) sage green instead of blue, and the handle of a bottom
  sheet `#7C8682`. The pull-to-refresh circle follows the dropdown colour.
- Tests: new `menu_and_selection_colors_test.dart` and the helpers in
  `test/support/theme_colors.dart`; `client_assignment_test.dart` and
  `light_theme_lock_test.dart` extended. Full suite: 1,430 passed.

**3. Support Chat contrast** (`c06ee4e`)

- Quick replies have primary text, files and quotes in the person's own bubble the
  background colour `#141615`, and the voice play button is sage green instead of
  purple. Other people's messages and the reply preview are unchanged.
- Tests: new `support_chat_dark_contrast_test.dart`, which also plays, pauses and
  fails a recording with a simulated audio player. Full suite: 1,435 passed.

**4. Card borders** (`9695e03`)

- Cards have the slightly clearer border `#363D3A`: every `FitCard`, the follow-up
  panel and the filled meal cards of the plan editor (empty ones keep their
  stronger outline). Chips, dividers, tracks, snack bars, header panels, the
  training options and the chat borders keep `#2F3533`. Files and quotes in the
  person's own chat bubble are separate: they have the `#141615` background of
  task 3.
- Tests: new `card_border_test.dart`. Full suite: 1,442 of 1,443 passed. The one
  failure, in `theme_and_signin_boundary_test.dart`, still expected the old border.
  It now expects the approved one, and that file and the other theme tests passed
  when run again. The full suite was not repeated.

**5. Filled buttons** (`a7e5f56`)

- Filled and floating buttons, the main button of the follow-up form and the chat
  send and record button are the calmer `#5FB584` with `#10261A` text. Text, icons,
  charts, progress and counts keep the accent `#6FCF97`.
- Tests: new `filled_button_color_test.dart`; `dark_theme_test.dart` updated. Full
  suite: 1,448 of 1,449 passed. The one failure, in `client_support_chat_test.dart`,
  still expected the old send button. It now expects the approved colour, and the
  chat and button tests passed when run again. The full suite was not repeated.

**6. Active membership** (`12aeb54`)

- `MembershipCard` uses the featured surface for the active membership, on My
  membership and the packages page. Pending, scheduled and expired cards, the
  badges and the layout are unchanged.
- Tests: new `membership_card_surface_test.dart`. Full suite: all 1,455 passed.

Still open:

- No phone test of phase 2 has been reported.
- The area around a photo in the person's own chat bubble is still `#262B29`.
- `friendlyErrorMessage` does not recognise a `ProviderException`, so its technical
  text can be shown. Seen only in a test set-up without Firebase.

## 2026-12-25 — Dark mode phase 1: shared palette

- Dark mode uses the approved "Neutral Charcoal & Soft Sage" palette, set centrally
  in `app_theme.dart` for all four roles. Blue, purple, amber, red and green keep
  their meanings.
- In dark mode, chosen chips and periods, the selected tab and follow-up buttons
  are sage green; snack bars and `FitPanelTile` use raised charcoal surfaces.
- The dark launch background is `#141615` on Android, iOS and the web.
- Light mode is unchanged. Values that both modes shared are now separate, and
  `light_theme_lock_test.dart` locks the light colours.
- No screen was redesigned. Panels that use the card colour inside a card, such as
  the nutrition summary, still blend in; that is phase 2.
- Not tested on a phone.

## 2026-12-25 — "Your work" with an activity ring

- "Your work" on the dietitian Home is now a compact card: a ring divided between
  intake reviews, consultations, follow-ups and diet plans sent for review, their
  total in the centre, the four counts in a 2 × 2 grid, and "Still open" apart.
- Display only: same task summary request, counts, Nepal days and months. No goal,
  score or percentage. Without activity the ring is empty and shows 0.
- "Still open" has a warning tint only while something waits. It is the current
  figure, so it does not change with the period.
- New chart shades in light mode (`fitToneChartColor`); `FitTileGrid` can take a
  smaller two-column width.
- Not tested on a phone.

## 2026-12-25 — Floating capsule bottom navigation

- The bottom bar of all four roles is now a floating capsule. The selected tab is
  a green pill with a white icon and label; the others show only their icon.
- The tapped tab expands while the previous one contracts (320 ms,
  `Curves.easeInOutCubic`, icon 1.07×). This replaces the sliding pill below and
  keeps its handover between pages. A new tap continues from what is shown.
- Dark mode uses the same green and white instead of the grey-green pill. The
  unread count has its own colours on the pill and does not grow with text size.
- Labels stay available to screen readers. With reduced motion the change is
  immediate.
- Tabs, order, routes, permissions and pages are unchanged.
- Not tested on a phone.

## 2026-12-25 — Animated bottom navigation

- In the bottom bar of all four roles, the green pill now slides to the tapped tab
  and its icon grows slightly while the previous one shrinks back (300 ms,
  `FitTabBar`). Rapid taps continue from where the pill is.
- Tabs, routes, permissions, icons, labels, colours and sizes are unchanged. No
  animation with reduced motion.
- Not tested on a phone.

## 2026-12-25 — US57: Dietitian Dashboard

- The dietitian Home starts with the most urgent work: pending intake reviews,
  open support concerns, follow-ups, then plans and today's consultations.
- New list of intakes waiting for review, longest waiting first, and new counts
  of finished work for today and this month.
- Dietitians see when a client's direct reply to an open escalation is unread.
  The Support Chat access rules and Firestore rules are unchanged.
- "Pending clients" is now "Waiting for staff", and "Staff support history" moved
  to Tools. An all-clear message shows only when everything loaded and nothing is
  open.
- Fixed: the consultation agenda left out part of a large caseload, and the
  overdue follow-up count included work given to others.
- Owner decisions: one private unread marker on the conversation; new indexes in
  the file only (three were needed); waiting time, never "overdue", for concerns.
- Deployment order: indexes, backend, app. Nothing has been deployed.
- Tests: 1374 Flutter, 374 backend unit, 475 emulator and 4 trigger tests pass.
  An earlier full Flutter run had 2 failures in `role_authorization_test.dart`,
  whose set-up had no fake for the support concerns Home now loads.
- Not tested on a phone or on the live server.

## 2026-12-24 — `barsha` and `development` brought together

- Merged US56 and the Support Chat privacy work with the dietitian conversation
  history and the US39 meal photo reviews.
- "Staff support history" now lists only open escalations and loads nothing
  about other assigned clients. Its read-only page and search use only what the
  server allows the dietitian. Escalation events show roles, never account IDs,
  and only the dietitian's app asks for them.
- The first opening of a concern is recorded and announced to the client once,
  from whichever page or route it happens.
- Support Chat messages cannot be deleted any more. The server route is removed,
  so older app versions are refused (404) too. Messages deleted earlier stay
  hidden.
- Not tested on a phone or on the live server.

## 2026-12-24 — Support Chat: dietitian access, and consent again

- The team decided that dietitians may see escalated Support Chat content. The
  app had told clients the opposite ("Your dietitian and FitNep admins do not
  read your chat"). Consent wording version 2 names who sees what.
- Sharing stays off by default. Clients who agreed to the earlier wording are
  asked again in Privacy preferences and in the chat. Until they agree, their
  dietitian sees nothing and staff cannot escalate; support staff access, which
  the earlier wording covered, continues.
- Staff write a reason and may select up to 20 client text messages. The
  dietitian sees only the reason, those messages, the client's direct replies to
  them and their own messages. The client is notified of every escalation and
  can read the reason.
- Resolving ends the dietitian's access. Withdrawing consent or changing the
  dietitian closes an open escalation in the same transaction; a closed
  escalation never reopens. Admins stay refused.
- Escalating, resolving and closing are in the audit log (identifiers only).
- Deploy the backend before the app. Rules, failure handling and limitations:
  `docs/rbac.md`, "Support Chat escalation to the dietitian".
- Tests: 366 backend unit, 453 emulator, 4 trigger and 1352 Flutter tests pass.
  Not tested on a phone or on the live server.

## 2026-12-23 — US56 Phase 1: final testing completed

- Tasks 3A and 3B are approved. US56 Phase 1 is ready for commit review.
- Final test run: 353 backend unit tests, 418 emulator tests and 25 temporary
  end-to-end checks of the app's data code against the real API pass, all on
  separate emulators. 1261 Flutter tests pass and the same 14 fail as on commit
  `f794df3` (without the two files known to hang).
- The owner tested on an Android phone and approved: scheduling, staff
  visibility, check-in, check-out and admin review; shift reassignment and
  cancellation; overlap protection; client and dietitian access.
- Not tested: the live server. Not built: recording who covers 6:00–7:00 AM.
- No code changed in this step.

## 2026-12-23 — US56 Phase 1, Task 3B: admin attendance screens

- New `/admin/staff-attendance` (admin only, card on the admin Home). Needs
  review lists missing checkouts and undecided extra time from any date. All
  attendance shows a week with filters for staff member and status. Exceptions
  lists, adds and revokes work approved without a shift.
- A record's page shows the exact times, the decisions with the admin's name,
  the reason the staff member sees and the internal note under separate labels,
  and the complete history. From there an admin enters a verified finish time or
  closes the checkout without one, corrects that later, and approves or rejects
  the whole extra time. Each decision asks for confirmation.
- The server decides what is possible. After a lost answer the history is read
  again, and only the admin's own matching change counts as saved.
- Admin data has its own models, repository and controllers; the staff ones read
  no admin field. The recorded times and chips are shared
  (`AttendanceFigures`, `AttendanceChips`), as is the staff dropdown of the
  shift form (`StaffMemberField`). No backend, permission or rule change.

Verification: `flutter analyze` is clean; 1261 Flutter tests pass (22 new) and the
same 14 fail as on commit `f794df3` (without the two files known to hang). 353
backend unit tests and the 28 shift and attendance emulator tests pass. The new
repository passed against the real API code on separate emulators. Not tested on
a phone; the local demo was not touched.

## 2026-12-22 — US56 Phase 1, Task 3B: staff attendance screens

- Shifts tab: a My attendance card above the team schedule with today's own
  shift or approved exception (or the next one), one Check in or Check out
  button, arrival, exact hours, extra-time status and the reasons written for
  the staff member. Checking out asks first.
- New `/staff/attendance`: the person's own week, read-only.
- Staff Home "Today's shift" shows the person's own shift and its state.
- The server decides what is possible. Success is shown only once it confirmed
  it, in its answer or in the attendance read again after a lost answer. Nothing
  is sent again by itself. Only staff-visible fields are read from an answer.
- `TeamScheduleView` takes an optional `header`; the admin schedule is unchanged.
  No backend, permission or Firestore rule change.

Verification: `flutter analyze` is clean; 1239 Flutter tests pass (24 new) and
the same 14 fail as on commit `f794df3` (without the two files known to hang).
The new repository passed against the real API code on separate emulators. Not
tested on a phone; the local demo was not touched.

## 2026-12-22 — US56 Phase 1, Task 3B: attendance backend stage

- Admins now send `staff_reason` (shown to the staff member) and an optional
  `internal_note` (admins only) when they resolve a checkout, decide extra
  hours or approve an exception. The old `reason` request field is refused.
- Reasons saved before this stay admin-only: they are read as an internal note
  and never sent to staff. Nothing stored is rewritten.
- Staff also get the date of a decision, and the reason for their own exception.
  They never get internal notes or the deciding admin.
- The admin's name is saved with each decision and shown in admin answers.
- New read-only `GET /admin/staff-attendance/:id/history`, behind the existing
  `review_staff_attendance`. No permission, rule or calculation changed.

Verification: type checks and 353 backend unit tests pass (1 new). The emulator
suite passes on separate ports, 418 tests in three runs, with 5 new attendance
tests. No Flutter code, phone or local demo was part of this stage.

## 2026-12-22 — US56 Phase 1, Task 3A: staff attendance backend

- New `functions/src/staff_attendance.ts`: staff check in and out of their own
  shift or approved exception by the server's clock; arrival early, on time
  (through 10 minutes) or late; one open attendance per person; self check-out
  until four hours after the end, then a missing checkout an admin settles with
  a verified finish time or "could not be verified". Early time and extra time
  are kept apart; every second of extra time waits for an admin decision on the
  whole amount, and a correction resets it. History per record; audit events
  without reasons.
- New permissions `record_own_attendance` (staff) and `review_staff_attendance`
  (admin), in the server policy, the route table and the Flutter mirror.
- Shift schedule changes (approved decisions): a second shift on the same
  date needs `confirm_second_shift`, shifts never overlap each other or an
  exception (`staff_schedule_guards.ts`, per-person lock), and a shift cannot
  be edited or cancelled once someone checked in. The admin shift form asks for
  the confirmation and treats `attendance-started` like a started shift. Two
  lines of an existing shift emulator test now send that confirmation.
- No Firestore rule change: the catch-all denial covers the new collections,
  which a test checks. No Task 3B screens.

Verification: 352 backend unit tests pass (14 new); the full emulator suite
with triggers 411 pass and 2 skip (11 new attendance tests), and the separate
RBAC emulator suite 121 pass, all on separate emulator ports. `flutter analyze`
is clean; 1215 Flutter tests pass (3 new) and the same 14 fail as on `f794df3`.
Not tested on a phone or against the local demo.

## 2026-12-21 — US56 Phase 1: admin shift management screen

- Admins open "Staff shifts" from the admin Home to add, edit and cancel shifts.
  Started shifts show no actions, and the schedule is read again after every
  change.
- The staff and admin screens share `TeamScheduleView`, `TeamScheduleDay` and
  one schedule reader. The staff screen looks and behaves as before.
- No backend, Firestore rule or permission change. `/admin/staff-shifts` maps
  to the existing `manage_staff_shifts`.

Verification: 1212 Flutter tests pass, 31 of them new, and `flutter analyze` is
clean. The same 14 tests fail as on commit `f794df3`. The admin repository was
also run against the real backend on a separate emulator (add, repeat,
duplicate, finished, edit, outdated and cancelled shifts, and staff refused).
Backend tests were not run again because no backend file changed. Not tested on
a phone.

## 2026-12-21 — US56 Phase 1, Task 2A.2: staff weekly schedule screen

- The Shifts tab shows who works when, one week at a time: seven days, names,
  one's own shifts, today, the night shift still running after midnight and
  the 6:00–7:00 AM gap. It replaces the "not set up yet" page.
- `DayStepper` takes tooltips for weeks; `formats.dart` has `formatTime` and
  `formatDateRange`. No backend, permission or navigation change.

Verification: `flutter analyze` is clean and 1181 Flutter tests pass, 21 of them
new. The same 14 tests fail as on commit `f794df3`. Backend tests were not run
again because no backend file changed. Not tested on a phone or against a
running backend.

## 2026-12-21 — US56 Phase 1, Task 2A.1: staff read-only schedule (backend)

- `GET /staff/shifts` shows staff the names and times of the scheduled team and
  no client or account details. Rules: `docs/rbac.md` (Staff shift schedule).
- No permission, Firestore rule, screen or admin route changed.

Verification: 338 backend tests, the 13 shift emulator tests, the RBAC
emulator suite (121) and the full emulator suite (399 passed, 2 skipped by
design) pass. Flutter was not run again because no Dart file changed.

## 2026-12-21 — US56 Phase 1, Task 1: staff shift schedule (backend)

- Admins can create, list, edit and remove staff shifts through the API. Rules
  and routes: `docs/rbac.md` (Staff shift schedule).
- New permission `manage_staff_shifts`, admin only, in the backend and Flutter
  permission maps. No Firestore rule changed: apps already cannot reach the new
  collections, and an emulator test confirms it.
- No screen changed. Schedule screens, attendance, late, missing checkout and
  extra hours are later tasks.

Verification: 338 backend tests, the 8 shift emulator tests and the emulator
suites pass. `flutter analyze` is clean. In the Flutter suite 14 tests fail;
the same 14 fail on commit `f794df3` without this work.

## 2026-12-20 — Avatar menu and back arrow

- The avatar menu on every Home offers only Profile. Sign out stays as the
  separate button beside it; the sign-out logic is unchanged.
- The last three left-side "Back" buttons (About, Our dietitians, and the
  shared sign-in, registration and password recovery layout) are now the same
  arrow as in the app bars, at the top right.
- Tests cover the menu, the arrow's place beside the other icons at 320–412 px
  with large text, and returning to Home. Not tested on a phone.

## 2026-12-20 — One design system for the whole app

Guide: `docs/DESIGN_SYSTEM.md`. Summary in `docs/PROJECT_CONTEXT.md`
("One design system").

Completed:

- Layout tokens (`app_tokens.dart`) and shared components for pages, app bars,
  cards, notices, forms, states, dialogs, sheets and messages.
- All client, staff, dietitian, admin, sign-in and set-up screens use them.
- The four role Homes and bottom bars share one implementation.
- Removed duplicates and screens that nothing opened: the old role Home and
  side menu, the "under development" page, the first health form, old
  enrolment, journey, focus and plan cards, and second versions of the empty
  state, loading, status badge and package chip.
- The test for the first health form was removed together with that form, which
  the app never opened. The current intake editor has its own tests.
- Labels changed: "Logout" is "Sign out" on the access page, "Partly Followed"
  is "Partly followed", and dates and amounts have one format.
- New tests: `design_system_test.dart` and more in `fitnep_ui_test.dart`.

Verification: `flutter analyze` and the format check are clean and 1163
Flutter tests pass. `saved_plan_startup_test.dart` and
`authentication_flow_test.dart`, which have hung in full runs, were run on
their own and pass (16 tests). Main
screens of every role were checked as rendered images from the tests at phone
size. Backend tests were not repeated because no backend file changed. Not
tested on a phone.

## 2026-12-19 — Development sync and allergy Fixes 1–3

Details in `docs/PROJECT_CONTEXT.md` (Development sync and allergy fixes).

Completed:

- Sync (2026-12-18): `barsha` fast-forwarded from `27045ad` to `77fb75c`
  and the uncommitted work re-applied. Conflicts were resolved by combining
  both sides. Development's written-acknowledgement workflow replaced the
  outright refusal of allergy conflicts in day-wise plans, and its Previous
  Plans page and dashboard Sign out icon were kept. Manual foods and
  preparation notes are checked through the same workflow.
- Two notification-recipient emulator tests failed after the sync because the
  compiled `functions/lib` was older than the source. `npm --prefix functions
  run build` fixed them; no code or test changed.
- Fix 1: the builder and `DietPlanEditor` use the server's conflict IDs for
  Nepali and romanised allergy names, so those conflicts can be acknowledged.
  Backend matching rules unchanged; one fixture is shared by both test suites.
- Fix 2: Previous Plans → Continue to editor starts a new draft for the
  selected client in the Diet Plan Builder, with that client's intake checks.
- Fix 3: the builder uses current catalogue tags, by exact food ID, and shows
  a notice when it cannot confirm them. Corrected after review: current tags
  now also replace saved ones, as on the server; saved tags are the fallback
  for foods the catalogue no longer lists. The editor for older flat plans
  (`DietPlanEditor`) follows the same order and shows a failed catalogue load
  with Try again.
- Fix 4: documentation only.
- Fix 5: in the builder, one written reason covers every use of the same food
  ID with the same conflict, as the server already did. No backend change.
- Fix 7: the same in the editor for older flat plans, including foods added
  back after their last use was removed, which now need a new reason.
- Fix 8 (backend, `planFoodReasons`): reasons sent with the foods are the
  complete set, so omitted ones are dropped. The revised-plan emulator test
  expected them to be restored and was updated with the owner's approval.
- Fix 9 (app): the same removal rule in the editor for the earliest plans,
  which now blocks saving until a re-added food has a new reason.
- Acknowledgement consolidation (app): one set of reason rules for the day-wise
  and flat editors (`PlanFoodReasons`), applied only to confirmed checks and
  never during a build; reasons end with their conflict; pickers bring no
  copied reasons; the dialog no longer claims to cover unconfirmed uses; the
  earliest editor stays open when a save is refused. No backend change.
- Tests after the consolidation: `flutter analyze` clean; 1144
  Flutter tests pass (two known hanging files excluded); 333 backend unit
  tests; emulator suite 388 pass, 2 skipped by design, on isolated ports. Some
  `dietitian_workspace_test.dart` tests use "now + 30 minutes" and fail
  between 23:30 and midnight Nepal time; they pass otherwise.

Known limitations:

- The stored 15-day plan editor still matches English allergy names only.
- Accepted reasons in day-wise plans are visible to staff only on the Plan
  reviews page.

Remaining (not started, each needs approval):

- The limitations above.

## 2026-12-18 — Diet Plan Builder, account menu and back navigation (uncommitted)

Details in `docs/PROJECT_CONTEXT.md` (Diet Plan Builder, account menu and
back navigation).

- One Diet Plan Builder for new plans (blank or from a shared template;
  15 days by default, also 7, 30 or custom; meal categories; duplicate day;
  copy meals; replace a meal). Existing plans keep their editors. Removed
  the 15-day creation page and its providers (recoverable from Git).
- Shared plan templates: new backend (`plan_templates.ts`, permission
  `manage_plan_templates`) with owner-only edit and delete enforced on the
  server; template list and details screens.
- Account menu on the avatar (Profile, Sign out); Profile always shows
  Sign out. This fixes Sign out disappearing once the profile loaded.
- Top-right back button on deeper pages, never on tabs.
- Tests: 871 Flutter pass, 310 backend unit, 345 emulator (2 skipped by
  design) and 113 RBAC emulator. Nine existing tests were updated to the
  new behaviour without weakening their checks.

## 2026-12-18 — US41 progress charts, Tasks 1–7 (completed)

Details in `docs/PROJECT_CONTEXT.md` (US41 progress charts).

- Client weight chart on `/client/wellness`: 7 days, 30 days and All time;
  latest valid weight per Nepal day from submitted intakes; setup weight
  excluded; at least two dates for a trend. `TrendLineChart` gained date
  spacing, a value axis and touch values.
- New `GET /clients/:id/meal-adherence` (counts only, up to 90 days,
  audited, `no-store`). Today counts only due or recorded meals and reports
  `upcoming` separately; admins are refused it and weight history.
- Client "Meal plan adherence" section and a read-only staff/dietitian
  "Progress" section on the client records page.
- Tests: new model, chart, page, section and backend tests; three RBAC
  emulator tests. Results: `flutter analyze` clean; 838 Flutter tests pass
  (two known hanging files excluded); backend 301 unit, 113 RBAC emulator
  and 110 other emulator tests pass. Tested by the owner on an Android
  phone. Task 7: documentation only.

## 2026-12-16 — Photo upload 500 under contention

Details in `docs/PROJECT_CONTEXT.md` (Staff S1 audit).

- Cause, traced at double load: `collectRecord` let Firestore's `ABORTED`
  through as a 500. It is now 503, as for texts and Cloudinary photos. Retry
  counts, sequences and access checks are unchanged.
- Tests: one new deterministic test (fails without the fix); the concurrent
  test now also resends everything and checks for lost messages and order.
- Results: double load 8/8 (2 of 3 failed before); normal test 10/10 with
  triggers; trigger suite twice, 337 pass and 2 skipped each; RBAC 110/110;
  other emulator files 110/110; `npm test` 294 pass.

## 2026-12-16 — Staff S1 audit and client Support Chat

Details in `docs/PROJECT_CONTEXT.md` (Staff S1 audit).

- Clients now have a real Support Chat screen, shared with staff
  (`SupportChatThreadView`), with the owner-approved wording. The staff
  notice that clients could not read replies is gone.
- Fixed: overlapping chat requests, chat and photo lists left on screen when
  staff return to the app without access, message length counting, meal photo
  order, and the client's name on the staff photo page.
- Backend code unchanged; one emulator authorization test added.
- Results: `flutter analyze` clean; 761 Flutter tests pass in all files but
  two. Run one by one, `authentication_flow_test` has 1 failure and 1
  timeout, and `saved_plan_startup_test` has 5 timeouts, as on `5610028`.
  Backend: 294 unit tests and 109 RBAC emulator tests pass, plus 110 in other
  emulator files. Trigger suite: 335 pass, 2 skipped, 1 failed: "keeps
  sequences unique and gapless when photos and texts arrive together" got a
  500 for a photo; it then passed 6 of 6 repeats alone. Probably the known
  photo contention problem (500 instead of 503), still open. Not yet tested on
  a device.

## 2026-12-16 — S1: staff dashboard redesign

Details in `docs/PROJECT_CONTEXT.md` (Staff S1). Frontend only.

- Staff tabs are now Home, Clients, Plans, Chat, Shifts; bell and avatar
  top bar; payment links removed from the staff workspace.
- New Plans, Chat (read and reply on the existing Support Chat API), Meal
  photos and Shifts pages. Home figures and Shifts show "not available
  yet" because the backend has no source for them.
- Tests: staff workspace tests rewritten for the new navigation, new
  `staff_chat_test.dart`, two other tests updated. Results: `flutter analyze`
  clean; 738 tests pass in all files but two. `authentication_flow_test`
  (2 tests) and `saved_plan_startup_test` (client tests that hang) fail the
  same way on the unchanged commit `5610028`. `dart format` is clean for all
  changed files; five older files on `5610028` still fail it. Not yet
  tested on a device.

## 2026-12-13 — D2a: dietitian Home redesign (`c776d92`)

Details in `docs/PROJECT_CONTEXT.md` (Dietitian D2).

- One compact statistics card with Today's consultations and This week,
  from the existing agenda; Clients and Agenda quick actions; Today's
  agenda kept; Tools section with Meal library and Exchange lists. The
  Assigned clients, Consultation agenda and Notifications shortcut rows
  were removed (tabs, quick actions and the bell still reach them).
- Agenda loading and error states use `FitLoadingState` and
  `FitErrorState` with Try again. No new requests; Home still never loads
  `clients/assigned`. No Plans, Chat or invented counts.
- Tests: new D2a group (real figures only, section order, every action's
  destination, agenda error and retry, loading state, no consultations
  today with the next one, 320 px at 1x and 2x text in light and dark);
  two D1 tests updated for the removed rows. `flutter test` 720/720,
  `flutter analyze` no issues, `dart format` clean, `git diff --check`
  clean. The owner tested and approved the screen on a phone.

## 2026-12-13 — D2b backend: dietitian dashboard summary endpoint (`1b6d741`)

Details in `docs/PROJECT_CONTEXT.md` (Dietitian D2).

- `GET /dietitian/dashboard-summary` returns only `assigned_clients` and
  `plans_awaiting_review`. Assigned clients follow `getCurrentAssignment`
  (no stale or inactive assignments, no inactive accounts); awaiting
  review counts clients who share nutrition records and whose latest plan
  is `submitted` (legacy `approved` excluded).
- Dietitian only (route permission and a role check in the service),
  active-account check, one aggregate `dashboard.summary_viewed` audit
  event per request, `Cache-Control: no-store`, no client personal or
  health information in the response or the audit event.
- Approved frontend design (next task): one horizontally scrollable row of
  Assigned clients, Awaiting review (both open Clients) and Today's
  consultations (opens Agenda, from the existing agenda data). New
  messages is deferred: dietitians have no authorised message-count
  source.
- Tests: backend unit tests 294/294; dashboard summary emulator tests 5/5;
  full emulator suite 334 passed, 0 failed, 2 skipped by design; RBAC
  suite 108/108. No tests were weakened. A pre-existing meal-photo
  contention issue (500 instead of 503) was found and left for owner
  approval.

## 2026-12-13 — Phase C Step 1: Support Chat consent (`7af4744`)

Client consent in Privacy preferences; details in `docs/PROJECT_CONTEXT.md`
(Phase C Step 1 summary). Six files: the model, repository, page, the
approved wording (`lib/model/shared/support_chat_text.dart`) and two test
files.

- `share_support_chat`, off by default, saved on its own (only that field
  is sent; other preferences unchanged). Turning it on is direct; turning it
  off needs confirmation, and Keep on (or dismissing the dialog) changes
  nothing. The wording says assigned support staff can read and reply when
  it is on, that the dietitian and admins do not read the chat, that meal
  photos need Share meal photos too, and that withdrawal stops new messages
  and removes staff access while the history stays readable.
- The work was paused for the dashboard redesign with five failing page
  tests; all five were test problems (rows of the lazily built list not
  scrolled into view; a dismissed dialog counted as open), fixed in the
  test file only, without weakening assertions.
- Not included: chat screens, sending, meal-photo upload in chat, the
  persistent emergency notice (wording approved for the chat screen).
- Tests: repository tests (default off, saving only this field, equality);
  page tests 8/8 (enable, withdrawal confirmation, Keep on, dismissal,
  retention wording, light and dark, 320 px at 2x text). Working tree
  before the dashboard tasks: `flutter analyze` no issues, `flutter test`
  695/695, `dart format` 0 of 416 changed, `git diff --check` clean. The
  owner reports the staged diff check passed before the commit.

## 2026-12-13 — Client Home health overview; Meals moves to My Plan (`abf3aa0`)

- Home shows four cards in a two-column grid (one column with large text):
  BMI and Weight from the existing setup measurements (unchanged source;
  "—" and "Not recorded yet" without them), Sleep Tracking and Steps
  Counter showing only "—" and "Not connected". For every registered
  client, paid or not. No device integration, permissions, Health
  Connect/HealthKit or backend changes; no invented readings.
- Removed from Home: "Your plan today" (Nutrition card) and the Meals card.
  My Plan gained a Meals link (`client_plan_meals_link`) to the existing
  Meals screen and route. Plan access, payment restrictions and
  published-plan visibility unchanged.
- Tests: new client tests (four cards with real values, no digits in
  Sleep/Steps, unpaid client without measurements, Home sections kept,
  My Plan Meals link, 320 px at 1x and 2x text in light and dark); two
  Meals-page tests now open the Meals route directly; the role test
  reaches My Plan through its tab. Working tree: `flutter analyze` no
  issues, `flutter test` 711/711, `dart format` 0 of 418 changed,
  `git diff --check` clean. The owner tested and approved the client
  dashboard on a phone.

## 2026-12-13 — Client Support Chat tab placeholder (`74675ac`, `fc3fe7c`)

- Client tabs: Home, My Plan, Support Chat, Consultation. Support Chat
  opens a UI-only placeholder ("Support Chat is coming soon. You will be
  able to message your FitNep care team here. Messaging is not available
  yet."): no messages, typing box, sending, photo upload or API calls.
  Explore is no longer a tab; its Home Quick Access card opens it.
- `fc3fe7c`: follow-up update of the client workspace layout test's
  expected tab labels (Explore → Support Chat), committed separately.
- Tests: tab list, placeholder with no chat controls, other tabs from the
  placeholder, Explore from Quick Access with no tab selected, 320 px at
  2x text in light and dark. Working tree: `flutter test` 704/704,
  `flutter analyze` no issues. The owner confirmed on a phone that Support
  Chat appears in the client navigation.

## 2026-12-13 — Dietitian D1: top bar and navigation (`9c48ab7`)

First task of the dashboard redesign (owner-approved order D1, D2, S1, A1;
D3 backend items deferred).

- New shared `RoleDashboardAppBar`: wordmark and "Dietitian dashboard",
  notifications bell with unread count, initials avatar opening Profile.
- Dietitian tabs: Home, Clients, Agenda, Profile; Notifications opens from
  the bell (route unchanged, no tab selected). Side menu and sign-out icon
  removed from the dietitian Home after checking that every former menu
  destination stays reachable; Appearance and confirmed sign-out are in
  Profile.
- Tests: five new D1 tests (tabs, no side menu or sign-out icon, bell badge
  and route, avatar to Profile with Appearance and sign-out confirmation,
  destination check), the 320 px / 2x text check now covering the bell and
  avatar in light and dark; the shared bar test expects four dietitian
  tabs. Working tree: `flutter analyze` no issues, `flutter test`
  700/700, `dart format` 0 of 417 changed, `git diff --check` clean. Not
  yet recorded as tested on a phone.

## 2026-12-12 — Phase B5: meal photos in Support Chat

Four steps, each reviewed and approved by the owner. Backend only; details in
`docs/PROJECT_CONTEXT.md` (B5 summary).

- Step 1, photo message model (`functions/src/support_chat_messages.ts`):
  `type: "meal_photo"` messages with the photo record ID, content type,
  meal identity (or null) and photo time; no text, fingerprint or image
  bytes; deterministic ID per photo record; `type` added to every API
  message; `toSupportChatTimelineMessage` reads both types.
- Step 2, writing: `SupportChatPhotoMessageWriter`, called from
  `collectRecord` and `finishPhotoUpload` (also used by upload recovery) in
  `firestore_private_records_store.ts`, so the photo record and its message
  commit together. Locked conversations get no message and no backfill; the
  B3 fallback creates the conversation when a valid publication exists.
  Conversation counters and last-client time updated, one
  `chat.message_sent` event; the text rate limit does not apply.
- Step 3, history: text and photo messages in order; the client sees all;
  staff see photo messages only with Share meal photos on, otherwise none
  and no metadata. Pages are filled by scanning older messages in batches of
  50, so hidden or damaged messages never end or empty a page.
- Step 3 privacy fix (owner-approved): staff with Share meal photos off get
  state values computed without photo messages (a server-side count of
  photo messages subtracted from `message_count`; last-message times from
  the newest non-photo messages). Public messages (history and send) no
  longer include `sequence`; `before`/`next_before` are now the ID of the
  oldest returned message, looked up in that client's conversation (a
  changed, damaged or foreign cursor is 400). API contract change for
  Phase C: no numeric cursor, no `sequence`, keep the server's order.
- Step 4, review, documentation and full regression. The review found one
  inconsistency: a valid text message stored without `type` counted as
  visible in the staff state but was left out of history.
- Legacy-message fix (2026-12-13, owner decision): `toSupportChatMessage`
  accepts a document with no `type` field as `type: "text"` only with the
  full text structure, a 64-hex fingerprint and no meal-photo fields;
  `type: null`, other values and malformed documents stay invalid. The
  staff state's last-message times now use the same converter as history,
  so invalid documents no longer set them. Photo filtering, the count
  query, cursors and paging rules are unchanged. New unit test (legacy and
  malformed cases) and emulator test (history, paging, cursors and staff
  state with legacy and malformed documents).
- No notifications, inbox, unread counts, read receipts, missing-meal
  detection, `meal_type` choice, Firestore rule changes, backfill or app
  screens. CLAUDE.md's Support Chat section now covers B1–B5.
- Tests (2026-12-13, after the legacy-message fix; test emulator ports
  9098/18090/5001, never the demo emulator): backend unit 290/290; `build`
  and `typecheck` clean; `test:emulator` 325 passed, 0 failed, 2 skipped
  (the two trigger-dependent role-access tests, which passed in the
  role-access run); `test:rbac:emulator` 108/108; `test:packages:emulator`
  13/13;
  `dart format` 0 of 415 files changed; `flutter analyze` no issues;
  `flutter test` 686/686; `git diff --check` clean.

## 2026-12-12 — Phase B4: Support Chat conversation and text-message API

Six steps, each reviewed and approved by the owner. Backend only; details in
`docs/PROJECT_CONTEXT.md` (B4 summary).

- Step 1, permission and errors: role permission `use_support_chat` for
  client and staff (Flutter mirror in `role_permissions.dart`); endpoint
  policies for the three routes; `SupportChatError` with stable codes
  (`support-chat-locked`, `request-conflict`, `rate-limited`,
  `support-chat-busy`, `unavailable`) and `Retry-After`; 403
  `support-chat-sharing-required` for a client sending without consent;
  `runSupportChatTransaction` (5 attempts, contention → 503, never 429).
- Step 2, validation and model (`functions/src/support_chat_messages.ts`):
  exact body keys, 1–2,000 code points after CRLF→LF and trimming, no
  C0/C1 controls except newline and tab, no bidi overrides or isolates, no
  lone surrogates; `request_id` `[A-Za-z0-9_-]{16,128}`; deterministic
  message ID and text fingerprint; `toSupportChatMessage`.
- Step 3, sending: `POST /support-chat/:clientId/messages`, one transaction
  (B3 `authorize`, message, conversation; all reads before writes),
  `transaction.create` only, sender details from the signed-in account,
  201 new / 200 identical retry / 409 conflict; conversation
  `message_count` and last-message times; one `chat.message_sent` event
  with no content. B3 `conversation()` split into `prepareConversation`
  (reads) and `createConversation` (writes) without behaviour change.
- Step 4, rate limit: 30 new messages per sender per 61 s, timed by the
  Firestore read time of `support_chat_rate_limits/{senderUid}` (verified
  on the SDK and test emulator first), atomic with the send; identical
  retries use no slot; 429 with `Retry-After`.
- Step 5, reads: `GET /support-chat/:clientId` (locked or unlocked state
  with `message_count`) and `GET /support-chat/:clientId/messages`
  (`before`/`limit` ≤ 50 by `sequence`, oldest first, `next_before`), each
  successful read audited as `chat.read` in the same transaction; malformed
  records left out.
- Step 6, documentation and full regression. During it I found that my
  emulator runs in Steps 1–5 built their file list from the
  `test:emulator` script and missed `test/auth-emulator.test.cjs`; the
  Step 6 run used the project scripts unchanged and includes it.
- No app screens, notifications, unread counts, read receipts, staff inbox
  or Firestore rule changes. CLAUDE.md gained a Support Chat backend
  section.
- Tests (2026-12-12, test emulator ports 9098/18090/5001, never the demo
  emulator): backend unit 284/284; `test:emulator` 313 passed, 0 failed,
  2 skipped (the two trigger-dependent role-access tests, which passed in
  the role-access run); `test:rbac:emulator` 96/96;
  `test:packages:emulator` 13/13; `dart format` 0 of 415 files changed;
  `flutter analyze` no issues; `flutter test` 686/686.

## 2026-12-11 — Phase B3: Support Chat foundation

- New `SupportChatService` (`functions/src/support_chat.ts`): locked state
  without writes until the first valid published plan, then one
  `conversations/{clientId}` document (`kind: "support_chat"`) with
  `unlocked_at` and `unlocked_plan_id`, created once with a
  `chat.conversation_created` audit event, and never locked again.
- Owner corrections: the unlock is recorded by plan publication itself
  (`prepareSupportChatUnlock` in both publish paths of `writeDietPlan`,
  same transaction, after the unchanged publication gate) and resolved by
  one shared `firstValidPublication` (also used by the request-time
  fallback): the earliest publication that current rules accept or that
  history proves valid (immutable publication records from 2026-11-25,
  consultation, intake history, package proof including owner-approved
  `payment.verified` audit events), with its exact stored Timestamp. New
  plan field `first_published_at`, set once. Never overwritten; concurrent
  publications keep one unlock and one audit event.
- Final corrections after review: retained legacy `customer_purchases`
  count as package evidence (assignmentStatus terms, `purchased_at`);
  exact Timestamp comparisons in history (ISO strings only before T's
  millisecond); parallel per-plan and per-membership reads, history read
  only when it could change the result.
- Field projections on the plan, version and intake history reads (only
  the fields the resolver uses; no plan content or intake answers), with a
  test of the projected fields. Filters, rules and results unchanged.
- Access on every request: client (own conversation; reads without
  Support Chat consent, sends only with it) and active staff on the current
  care team with consent on; dietitians and admins refused.
- Legacy conversation and message routes refuse Support Chat documents.
- Audit actions `chat.*` and target types `support_chat`,
  `support_chat_inbox` registered.
- No HTTP route, messages, notifications, inbox or app change (B4–B7, C).
- Tests (after the correction): backend unit 258/258; emulator suite
  287 passed, 0 failed, 2 skipped (test ports 9098/18090/5001, never the
  demo emulator); role-access emulator 79/79. No app files changed.

## 2026-12-11 — Phase B2: meal photos for assigned staff only

- Routine meal photos (list, record and preview) are now readable only by
  the client and active staff on the current care team; the dietitian and
  admins (even on the team) get 403. Other record categories unchanged.
- Rule: `staffOnlyHealthCategories` → `assertCanRead(..., staffOnly)`, used
  by all record reads and the post-download recheck. Uploads unchanged and
  still independent of Support Chat consent.
- App: Meal photos hidden from the records page category list for
  dietitians and admins.
- Tests: unit (staff/client allowed, dietitian/admin refused for list and
  record, removal and inactive assignment, other categories unchanged),
  emulator (dietitian and an admin on the team refused for list, record and
  preview; removed staff refused; Day 2 access test updated), Flutter
  (category hidden for dietitian and admin, staff flow kept).
  Results: backend unit 257/257; emulator suite 281 passed, 0 failed,
  2 skipped (test ports 9098/18090/5001, never the demo emulator);
  role-access emulator 76/76; Flutter 686/686, analyze and format clean.

## 2026-12-11 — Phase B1: Support Chat consent and consent audit

- Owner approved the Phase B plan (B1–B8, one task and one owner commit at a
  time) and its decisions (`docs/PROJECT_CONTEXT.md`, "Phase B").
- New `share_support_chat` privacy choice, off by default, independent of
  Share meal photos and Share nutrition records.
- Privacy changes are now audited (`privacy.updated`, one event per changed
  choice, same transaction, no extra data); unchanged submissions write
  nothing.
- `support-chat` health-read category added for later tasks.
- Tests: defaults for new and existing clients, independence of the three
  choices, audit only on real changes, atomic save and audit, and meal-photo
  uploads with Support Chat consent off. Emulator runs used separate ports
  (Auth 9098, Firestore 18090), never the demo emulator.

## 2026-12-11 — UI/UX Phase A: Explore card and stories page

- After phone testing, the owner approved a revised A–F plan (Support Chat,
  success stories, Home metrics; `docs/PROJECT_CONTEXT.md`, "Revised
  plan"). Phase A only; no backend change, bottom bar unchanged.
- The Nutrition Quick Access card became Explore ("Client stories and
  results"), which switches to the Explore tab. Wellness Essentials,
  Workout Routine and Progress are unchanged.
- The carousel is now on Home only, and the Home "Quick access" header lost
  its Explore link.
- `ClientExplorePage` is the success-stories page with an empty state:
  "No success stories yet. Success stories from FitNep clients will appear
  here once clients choose to share them." No sample content.
- Owner clarifications (plan only, nothing built): the final tabs are
  Home, My Plan, Chat, Consultation, with "Chat" as the label and the
  change made in Phase C; Phase F's four Home metric cards (BMI, Current
  weight, Sleep, Steps) show for every client regardless of payment,
  membership, consultation, plan or onboarding, with empty, Connect or
  unavailable states instead of hidden cards or invented values.
- Tests: Home shows the four cards with Explore where Nutrition was; the
  Explore card opens the empty state; Explore has no carousel; Explore at
  320 px with 2x text in light and dark.

## 2026-12-11 — UI/UX Phase 1: client dashboard and navigation

- Owner reviewed an audit of the UI/UX overview document and set 13
  decisions and an eight-phase order (`docs/PROJECT_CONTEXT.md`, "UI/UX
  overview"). Phase 1 only; no backend change.
- Client tabs are Home, My Plan, Explore, Consultation. Notifications and
  Profile open from the bell and a new initials avatar at the top right of
  Home and keep the bar with no tab selected. The client side menu and the
  Home privacy and sign-out icons were removed; Profile keeps them.
- New Explore page (`/client/explore`) and a Home "Quick access" section;
  only working categories show (Progress today).
- Found while testing: Profile showed no sign-out when it could not load, so
  it now shows the existing sign-out icon until the profile loads.
- Not built: plan-length and weight-change tiles (they would add two
  requests to every Home load).
- Tests updated for the new tabs, top bar and sign-out path; new tests for
  the bell, avatar, Explore, hidden categories and 320 px / 2x text in light
  and dark. Not yet tested on a phone.
- Owner-requested corrections: Profile keeps the App group (Appearance and
  information pages) when the profile cannot load; the Training image card
  left Home; the updates card now lists Diet plans, Consultations, Intake
  requests and Payments instead of Messages and Tasks.
- Second correction: all four Quick Access cards always show, in one
  horizontal carousel shared by Home and Explore. Wellness Essentials opens
  a "coming soon" page, Workout Routine a locked page (no approval workflow
  exists; documented as future backend work), Nutrition the existing
  records page and Progress the existing BMI and weight page.

## 2026-12-10 — Staff-led approve-and-publish workflow (Phases 1–4)

- Owner decision: assigned staff decide on a submitted plan in one step,
  either approving and publishing it or returning it with a note. This replaces
  the separate approval and admin publishing in the two entries below. Rules
  and limitations: `docs/PROJECT_CONTEXT.md`.
- Phase 1, backend: staff publish submitted plans (and plans approved earlier);
  `approve` and admin publishing removed; submission refused without an active
  staff reviewer; both `plan.approved` and `plan.published` audited.
- Phase 2, feedback and notifications: the correction note is kept until
  publication or a newer note and shown in all three editors; day-wise
  submissions now notify staff; admins get no review notices; dietitians are
  told when a plan is returned, without the note's text. The emulator reset
  helper is shared by three suites (`functions/test/reset_firestore_emulator.ts`).
- Phase 3, app: "Approve and publish", "Return for changes" and "Review this
  plan" for staff; admin plan actions removed and wording updated. One
  owner-approved backend addition: `client_id` in `GET /diet-plans/:id` for
  assigned staff.
- Phase 4: staff now see the food warnings accepted in 15-day plans. The app
  had a fixed role list from when admins reviewed plans; the backend and the
  acknowledgement rules are unchanged. Documentation updated, including
  outdated staff plan access in `docs/rbac.md`.
- One emulator run hung, most likely because the laptop entered standby. It was
  stopped and passed when rerun with the laptop awake.
- Results: analyze clean; Flutter 623/623; backend unit 253/253; permissions
  suite 66/66; full emulator suite 267 passed, 1 skipped (it passes in the
  permissions suite). Not yet tested on a device. Not committed.

## 2026-12-10 — Staff review of submitted plans

_Superseded the same day: staff now approve and publish in one step._

- Found on the owner's Android phone: staff could see a submitted plan but
  not open, approve or return it. Both the backend and the app allowed only
  admins to review.
- Owner decision: only assigned staff approve or return plans (a reason is
  required to return); admins no longer review and only publish approved
  plans; dietitians only submit. This replaces the admin approval recorded
  under US32. Publishing rules are unchanged.
- Backend: `return` and `approve` now require the staff role. App: staff get
  "View plan details", "Return for changes" and "Approve plan"; admins keep
  only "Publish plan". Care-team dialog text, `README.md` and
  `docs/free-demo.md` corrected to match.
- Tests: 2 new emulator tests (one per plan format) and 6 new Flutter tests.
  Existing tests that approved as an admin now approve as assigned staff.
- Fixed an unreliable reset in `rbac_emulator.test.ts`: the Firestore
  emulator can refuse it (409) while a trigger is still running, which left
  old plans behind. It now retries and must succeed.
- Results: analyze clean; Flutter 605/605; backend unit 253/253; emulator
  259 passed, 1 pre-existing skip. Not yet retested on a device. Not
  committed.

## 2026-12-10 — US32: publish an approved plan to the client

_Admin-only publishing and the separate approval were later replaced (see the
top entry). The confirmation and Day 1 rule remain._

- Owner decisions: publishing stays admin-only and separate from approval;
  the publication date is Day 1 (no manual start date); clients see all
  their published plans. The existing backend already met these rules, so
  no backend code changed (see `docs/PROJECT_CONTEXT.md`).
- Phase 1A, regression tests only: 11 emulator tests in
  `functions/test/rbac_emulator.test.ts` (catalogue and day-wise plans:
  allowed statuses, roles, visibility, version replacement and history,
  start date, several published plans) and 4 Flutter tests in
  `client_records_page_test.dart`. They exposed no defects.
- Phase 1B, publish confirmation in `client_records_page.dart`: shows the
  plan name and version and explains that the client will see the plan and
  today becomes Day 1. Cancel sends nothing; Publish sends one request, and
  repeated presses cannot open a second dialog or send another request.
- Phase 1B tests: 5 new (content, cancel, one request, 320 px / 2× text in
  light and dark). Three existing publish tests, two of them from Phase 1A,
  now also press Publish in the dialog; no assertion was weakened.
- Results: analyze clean; Flutter 599/599; backend unit 253/253; emulator
  257 passed, 1 pre-existing skip (backend suites run in Phase 1A). Not yet
  tested by the owner on a device. Not committed.

## 2026-12-09 — US21 Phases 1–5 committed

- The owner reviewed and committed US21 on `barsha` on top of the
  development integration HEAD `03c8a69`:
  - `0350e84` Implement US21 meal library and exchange lists backend
    (Phases 1 and 4, 14 files).
  - `c865185` Implement US21 Flutter meal library and exchange lists
    (Phases 2, 3 and 5, 29 files).
- Four stashes are kept; `stash@{0}` (the US21 backup made before the
  development sync) must be preserved.
- Docs: repository state and phase status updated; one Windows-1252 en dash
  in `docs/PROJECT_CONTEXT.md` (byte `0x96`) re-encoded as UTF-8.

## 2026-12-09 — US21 integrated with development (`03c8a69`)

- The owner pulled `origin/development` into `barsha` and re-applied the
  US21 Phases 1–5 work from `stash@{0}` (kept). One conflict:
  `functions/package.json` test lists. Resolved by keeping development's
  lists and adding `meal_library.test.js`, `exchange_lists.test.js`,
  `meal_library_emulator.test.js` and `exchange_lists_emulator.test.js`.
  Development had renamed `day34_recovery_emulator.test.ts` to
  `client_care_workflow_emulator.test.ts` (identical content), so the
  scripts use the new name only.
- Every other US21 change applied unchanged (checked file by file against
  the stash); no development change was reverted. Backend typecheck clean;
  no US21 file referred to a file development renamed.
- Tests: backend unit 253/253; Flutter 590 passed; `flutter analyze`
  clean; format 376 files, 0 changed; `git diff --check` clean; emulator
  suite on scratch ports 246 passed, 0 failed, 1 pre-existing skip (after
  rebuilding `functions/lib`; see `docs/PROJECT_CONTEXT.md` verification).

## 2026-12-09 — US21 Phase 5: exchange-list screens and manual swap

- Owner approved the Phase 5 plan with decisions F1–F8, then Option 1 for
  the picker: an optional `hideNutrition` setting on the shared US20 food
  picker (default false).
- Change record (uncommitted at the time; committed in `c865185`):
  - New: `lib/model/nutrition/exchange_list.dart`,
    `lib/repo/nutrition/exchange_list_repository.dart`,
    `lib/viewmodel/nutrition/exchange_lists.dart`,
    `lib/view/nutrition/pages/exchange_lists_page.dart`,
    `exchange_list_details_page.dart`, `exchange_list_form_page.dart`,
    `lib/view/nutrition/widgets/exchange_substitution.dart`, tests
    `test/features/nutrition/exchange_lists_test.dart`,
    `plan_exchange_swap_test.dart`,
    `view/widgets/food_catalogue_picker_test.dart`.
  - Changed: `food_catalogue_picker.dart` (`hideNutrition`),
    `diet_plan_days_editor.dart` (`onSwapFood`, swap button, Undo),
    `diet_plan_editor.dart` (passes the swap), `app_routes.dart`,
    `app_router.dart`, `role_permissions.dart` (route line),
    `dietitian_home_page.dart` (shortcut), `app_constants.dart`,
    `status_badges.dart`, docs, `CLAUDE.md`.
- Found by the tests and fixed: the swap food list overflowed at 320 px and
  2× text (moved to the row subtitle); an Undo button could outlive a text
  edit, so a stale Undo now refuses with a message instead of acting.
- No backend, client-screen, plan payload, validation, allergy, saving or
  approval change. Fictional data only.
- Tests: `flutter analyze` clean; `flutter test` 562 passed; format 365
  files, 0 changed; `git diff --check` clean; backend unit 252/252.

## 2026-12-09 — US21 Phase 4: backend exchange lists

- Owner approved the Phase 4 plan and decisions E1–E8 (see
  `docs/PROJECT_CONTEXT.md`). Backend only; no screens.
- Change record (uncommitted at the time; committed in `0350e84`):
  - New: `functions/src/exchange_lists.ts`,
    `functions/test/exchange_lists.test.ts`,
    `functions/test/exchange_lists_emulator.test.ts`.
  - Changed: `functions/src/rbac_http.ts` (five routes),
    `functions/src/endpoint_access.ts`, `functions/src/authorization_policy.ts`
    (`manage_exchange_lists`), `functions/src/audit.ts` (four actions, target
    type `exchange_list`), `functions/src/http_app.ts` (`ExchangeListError`
    → 404), `functions/src/meal_library.ts` (export keywords only),
    `firestore.rules`, `functions/package.json` (test lists),
    `functions/test/rbac_policy.test.ts`,
    `lib/model/authorization/role_permissions.dart` (one permission), docs
    and `CLAUDE.md`.
- No US20 plan, workflow, client-screen, food-catalogue or custom-food code
  changed; no equivalence, ratio or substitution logic exists.
- Tests: backend unit 252/252; emulator 245 passed, 0 failed, 1
  pre-existing skip (scratch ports 19099/28080/5011; the demo emulator on
  9099/18080 was not touched); `flutter analyze` clean; `flutter test` 534
  passed; format clean. Fictional data only.

## 2026-12-08 — US21 Phase 3: saved meals in the day-wise plan editor

- Owner approved Phase 3: insert saved meals into, and save meals from, the
  day-wise plan editor; no exchange lists, US32 or Chat UI.
- Change record (uncommitted at the time; committed in `c865185`):
  - New: `lib/view/nutrition/widgets/saved_meal_picker.dart`,
    `lib/view/nutrition/widgets/plan_meal_library_actions.dart`,
    `test/features/nutrition/plan_meal_library_test.dart`.
  - Changed: `lib/model/nutrition/library_meal.dart` (`toPlanMeal`,
    `hasSameContent`, `LibraryMealDraft.fromPlanMeal`,
    `LibraryMealType.fromMealName`, `LibraryMealUnitConflict`),
    `lib/view/nutrition/widgets/diet_plan_days_editor.dart` (two optional
    actions and a status line), `lib/view/nutrition/widgets/diet_plan_editor.dart`
    (passes them for day-wise plans with `manage_meal_library`),
    `lib/view/nutrition/pages/library_meal_form_page.dart` (`initialDraft`),
    docs and `CLAUDE.md`.
- Unchanged: plan payload, validation, allergy checks, versioning, saving,
  approval, client screens and the backend.
- Tests: 16 new (copy fidelity and independence, plan-detail alignment,
  unit conflict, library draft holds meal content only, duplicate matching,
  insert with search/type filter, editing the copy leaves the library meal
  unchanged, empty-meal replacement, save from editor with payload keys,
  duplicate warning, full library and network errors, empty library, legacy
  flat plans and flat-list mode show no actions, 320 px at 2× light/dark).
  `flutter analyze` clean; `flutter test` 534 passed; format clean (355
  files); backend unit 238/238. Fictional data only.

## 2026-12-08 — US21 Phase 2: Flutter meal-library screens

- Owner approved Phase 2: dietitian-only library screens on the Phase 1
  endpoints; no insertion, exchange lists, US32 or Chat UI.
- Change record (uncommitted at the time; committed in `c865185`):
  - New: `lib/model/nutrition/library_meal.dart`,
    `lib/repo/nutrition/meal_library_repository.dart`,
    `lib/viewmodel/nutrition/meal_library.dart`,
    `lib/view/nutrition/pages/meal_library_page.dart`,
    `lib/view/nutrition/pages/library_meal_details_page.dart`,
    `lib/view/nutrition/pages/library_meal_form_page.dart`,
    `test/features/nutrition/meal_library_test.dart`.
  - Changed: `lib/constants/app_constants.dart` (endpoints),
    `lib/view/routes/app_routes.dart`, `lib/view/routes/app_router.dart`
    (gated route), `lib/model/authorization/role_permissions.dart`
    (`permissionForRoute`), `lib/view/shared/status_badges.dart`
    (`libraryMealStatusTone`), `lib/view/dietitian/pages/dietitian_home_page.dart`
    (shortcut), docs and `CLAUDE.md`.
- Fix found by the tests: the form first used a lazy `ListView`, so a
  scrolled-off name field was disposed and skipped by `Form.validate()`;
  the form and details pages now use a non-lazy scroll view.
- Tests: 15 new widget/unit tests (model, repository calls, list and
  filters, details, archive/restore, create, required name, edit with
  revision and backend error, permission and network errors, full library,
  role access for staff/admin/client, Home shortcut, 320 px at 2× in light
  and dark). `flutter analyze` clean; `flutter test` 518 passed; format
  clean (352 files); backend unit 238/238. Fictional data only.

## 2026-12-08 — US21 Phase 1: backend meal library

- Owner approved D1–D9 and the Phase 1 plan (P1 limits 200 active / 200
  archived; P2 meal types; P3 `manage_meal_library`; P4 404 for missing and
  foreign meals; P5 contact-detail check on names, notes and text
  quantities; P6 shared-file changes).
- Change record (uncommitted at the time; committed in `0350e84`):
  - New: `functions/src/meal_library.ts`,
    `functions/test/meal_library.test.ts`,
    `functions/test/meal_library_emulator.test.ts`.
  - Changed: `functions/src/rbac_http.ts` (five routes),
    `functions/src/endpoint_access.ts`, `functions/src/authorization_policy.ts`,
    `functions/src/audit.ts` (four actions, one target type),
    `functions/src/http_app.ts` (`MealLibraryError` → its status code),
    `functions/test/rbac_policy.test.ts`, `functions/package.json` (test
    lists), `firestore.rules`, `lib/model/authorization/role_permissions.dart`
    (one permission), docs and `CLAUDE.md`.
- No plan, workflow, allergy, versioning or client-screen code changed.
- Tests: backend 238/238; emulator 235 passed, 0 failed, 1 pre-existing
  skip; `flutter analyze` clean; `flutter test` 503 passed; format clean.
- The emulator suite ran on separate ports (auth 19099, Firestore 28080,
  functions 5011) from a scratch config because the owner's demo emulator
  was using 9099/18080 with export-on-exit; it was not touched.
- Test fix during the run: a "re-roled dietitian" case first edited
  `role_revision` directly (the backend reads revisions from the account,
  so access correctly continued); it now changes the role through
  `PATCH /admin/users/:id`.

## 2026-12-08 — Phase 5D: staff workspace

- Owner approved the Stage 1 plan (no audit toggle, no Access Denied
  Logout change, five commit categories, no Git writes by Claude).
- Unread badge: `unreadNotificationCountProvider` is derived from
  `notificationControllerProvider`, so it already follows load, refresh,
  mark-as-read and mark-all-as-read; Staff Home pull-to-refresh calls the
  controller's `refresh()`. No polling added.
- Change record (uncommitted; the owner commits one group at a time):
  1. **Staff navigation** — new
     `lib/view/staff/widgets/staff_bottom_navigation.dart`.
  2. **Staff dashboard** — new `lib/view/staff/pages/staff_home_page.dart`.
  3. **Routing integration** — `lib/view/routes/app_router.dart` (staff
     branches for Home, Profile, Clients, Payments, Notifications) and the
     existing tests the intended change affects:
     `test/features/admin/admin_workspace_test.dart` (expects
     `StaffHomePage` and the staff bar, still no admin bar),
     `test/app/routes/app_router_notification_test.dart` (taps the
     Notifications tab by key), `test/widgets/role_authorization_test.dart`
     (scrolls to the Audit logs shortcut before tapping).
  4. **Phase 5D tests** — new `test/features/staff/staff_workspace_test.dart`
     (four permission combinations, live revocation, badge 0/3/120 with
     semantics, Home data loading, tab navigation, Home reselect, sign-out
     confirmation, forced password change, 320 px / 2× text in light and
     dark with 4 and 5 tabs).
  5. **Docs** — `CLAUDE.md`, `docs/PROJECT_CONTEXT.md` (also refreshes the
     out-of-date repository-state section), this file.
  6. **Profile layout fix** (owner-approved separately) —
     `lib/view/authorization/pages/profile_page.dart`.
- Fixed: the Profile hub's staff permission rows overflowed at 320 px / 2×
  text when the chip read "Not allowed" (pre-existing since 5B, found by
  the new tests). The fix is in
  `lib/view/authorization/pages/profile_page.dart`: the chip is capped at
  40% of the screen width and scales down as a whole, so the full label
  stays visible.
- Verification: format 343 files, 0 changed; analyze no issues; Flutter
  491 passed, 0 failed; backend 165/165; `git diff --check` clean.

## 2026-12-08 — Merge of `origin/development` (`ce34710`) into `barsha`

- The owner started `git pull origin development` on `barsha` (HEAD
  `c897706`); three conflicts were resolved in the working tree with the
  owner's approval. Nothing was staged or committed by Claude; the owner
  stages the files and creates the merge commit.
- Change record, by category:
  - **M1 — merge resolution** (belongs in the merge commit):
    - `diet_plan_days_editor.dart`: development's version in full (one
      day and meal at a time, meal-name validation, nutrition totals).
    - `client_records_page.dart`: both sides' imports; barsha's refresh
      fields kept; development's removed `_newPlanRequestId` dropped.
    - `client_home_page.dart`: barsha design kept (Phases 2, 5B, 5C:
      payment-gated intake, BMI/weight tiles, dietitians link, FitNEP
      components, `onReselect`, no extra sign-out path). Taken from
      development: 720 px maximum content width, app-bar title that
      scales down, always-scrollable pull-to-refresh, unread count in the
      bell tooltip. Not taken: coming-soon cards, nutrition tip, activity
      card, Logout and My profile app-bar icons.
    - `app_router.dart`: the automatic merge put
      `initialCategory: state.uri.queryParameters['category']` on the
      Wellness route; moved to the My Plan (`/client/records`) route
      where development placed it.
    - Tests: `client_home_page_test.dart` checks the chosen home (weight
      tile, bell tooltip, no preview cards or extra icons, scroll physics,
      720 px width); `role_authorization_test.dart` greeting back to
      "Welcome back", "View nutrition" scroll restored, development's
      shortcut test now opens Profile from the tab and records via
      `clientWeightHistory`, development's 15-day test no longer sets a
      meal time (barsha has no meal times).
    - Kept as merged: `new_fifteen_day_plan_page.dart`,
      `diet_plan_creation.dart`, `client_dashboard_cards.dart` (unused by
      the chosen home), `app_routes.dart`, `diet_plan_editor.dart`,
      `diet_plan_editor_test.dart`.
  - **M2 — sentence case** (separate change): "Create New Plan" →
    "Create new plan" in `client_records_page.dart`,
    `diet_plan_editor.dart` and six assertions in
    `role_authorization_test.dart`.
  - **M3 — docs**: this entry.
- Verification: `dart format` 336 files, 0 changed; `flutter analyze` no
  issues; Flutter 442/442; backend 164/164.

## 2026-12-08 — Phase 5C: remaining screens and status badges

- Owner approved 5B after Android testing, then the 5C plan with decisions
  D1–D6.
- New: `lib/view/shared/status_badges.dart`,
  `test/widgets/workspace_status_and_navigation_test.dart`.
- Shared: `FitTabBar` badge (`badgeCount`, `fitTabBadgeKey`); client,
  dietitian and admin bars show unread counts; client bar now uses
  `FitTabBar`; `EmptyStateWidget`/`LoadingMessage` delegate to `Fit*`
  states; `IntakePriorityCard` takes a `FitTone`; `ConsultationStatusChip`
  uses `StatusChip`.
- Status colours unified (plan, membership, package, intake, consultation,
  payment, account, catalogue, role). Labels "Submitted for review" and
  "Pending information" now sentence case.
- Restyled notifications (list, tile, destination, version history,
  comparison), My Plan, intake history, privacy preferences, consultation
  details, admin client list and profile, package pages.
- Admin: Clients-tab sign-out uses `confirmAndSignOut`; filter tags and
  snack bars use tone colours; payment-history rows open payment details
  only for real payment records.
- Backend (approved): `mergePaymentHistory` in `rbac_http.ts` marks
  receipts with `source: "payment"`; new unit test in
  `rbac_policy.test.ts`.
- Fixed overflows at 320 px / 2× text: notifications mark-all bar, privacy
  page app-bar action (now an icon button with a tooltip).
- Tests: 22 new (status mappings, AA contrast for every tone and the
  intake cards, consultation chips, tab badge count/99+/semantics, bars
  at 320 px 2×, badge updates without extra requests, notifications and
  intake/privacy states at 320 px 2×, payment-history parsing and
  navigation, admin sign-out icon and menu, My Plan friendly errors).
  Updated wording and harness in five existing test files.
- Results: CI format check passes; analyze clean; Flutter 440/440;
  backend 164/164. Not yet tested by the owner on a device.

## 2026-12-07 — Phase 5B: profile and account hub

- Owner approved 5A after Android testing, then the 5B plan with decisions
  P1–P5 (login page after sign-out; no password row; existing About,
  Policy and Terms only; `ownProfileProvider` for greetings; inline
  personal details).
- New: `lib/widgets/ui/settings_group.dart` (`FitSettingsGroup`,
  `FitSettingsTile`), `lib/view/account/widgets/account_header.dart`,
  `lib/view/authentication/confirm_sign_out.dart`,
  `lib/viewmodel/account/own_profile_controller.dart`.
- `profile_page.dart` rebuilt as the hub for all four roles. Save payload,
  guardian consent and date-of-birth validation unchanged; added instant
  contact email and phone checks (server rules), a date picker, Save only
  when changed, `FitLoadingState`/`FitErrorState`, and links to
  membership, privacy preferences, appearance, About, Policy and Terms.
- Home drawer "Logout" is now "Sign out" with the shared confirmation; both
  paths open the login page. Dietitian and admin Home greetings read
  `ownDisplayName`.
- Tests: new `test/features/account/account_hub_test.dart` (23 tests: every
  role's groups, staff in all four permission combinations, client and
  non-client saves, invalid input, guardian prompt, server rejection,
  failed load and retry, greeting refresh with request counts, sign-out
  cancel/confirm/failure, signed-out redirect, hub links, appearance,
  320 px / 2× text in light and dark). Updated `authentication_flow_test`
  (confirmation step, cancel check) and `role_authorization_test` (scroll
  to Health information).
- Results: CI format check passes; analyze clean; Flutter 418/418; backend
  163/163. No backend, Firebase, API, auth, permission or route changes.
  Not yet tested by the owner on a device.

## 2026-12-07 — Phase 5A: reliability and error handling

- Owner approved Phase 4 after Android testing, then approved sub-phases
  5A–5D (one at a time) with exclusions B1–B7 and N1–N7.
- Read retries: `ApiClient` retries `GET`/`HEAD` at most twice (0.4 s,
  1.6 s) on connection failures or 502/503/504; never retries writes. The
  final failure keeps the original request options.
- `friendlyErrorMessage` (`lib/repo/shared/friendly_error.dart`) replaces 32
  raw `toString()` error displays in 20 files (admin pages and controllers,
  profile, users and roles, consultations, dietitian client, intake,
  notifications, food catalogue, plan editor error text only).
- Shared `FitLoadingState` / `FitEmptyState` / `FitErrorState`
  (`lib/widgets/ui/fit_states.dart`), used on the audit log and users and
  roles pages (both gained a Try again button).
- Connection banner: `connectionStatusProvider` and
  `ConnectionStatusInterceptor` (`lib/viewmodel/shared/connection_status.dart`),
  `lib/view/shared/connection_banner.dart`, wired in `app.dart` and
  `api_client_provider.dart`. Intermediate retry attempts are ignored so
  the banner does not flash while a read recovers.
- Startup screen hint after 8 s that the server may be waking up.
- Tooltip added to the client-list search close button (now every icon
  button has one).
- Formatting: formatted `user_management_page.dart` and
  `dietitian_fakes.dart` and all files touched in 5A (changes only on 5A
  lines). Five owner files are left unformatted pending approval; previews
  were prepared outside the repository.
- Tests: new `test/shared/reliability_test.dart` (18 tests: error mapping,
  bounded read retries, writes never retried, status reporting through a
  real Dio pipeline, banner Try again / auto-clear / Dismiss, startup hint,
  shared states at 320 px / 2× text in light and dark). Updated
  `notifications_page_test` to expect the friendly message and no raw
  exception text.
- Owner reviewed full diffs and approved formatting the five remaining
  files (`authorization_repository.dart`, `client_records_page.dart`,
  `intake_editor_page.dart`, `country_field.dart`,
  `client_intake_form_test.dart`). Each was confirmed identical to its saved
  original first; changes are whitespace, line breaks and trailing commas
  only (`client_records_page.dart`: one block re-indented, lines 686–814).
- Results: CI format check passes (327 files, 0 changed); analyze clean;
  Flutter 395/395; backend 163/163. No backend, Firebase,
  API, auth, permission or payment changes. Not yet tested by the owner on
  a device.

## 2026-12-07 — Phase 4: admin interface

- Owner approved Phase 3 after testing on an Android phone, then approved
  the Phase 4 plan with decisions D1–D4 (complete dashboard counts only,
  five admin tabs, no cross-client plan-review endpoint, section-by-section
  restyle of the client profile).
- Five-tab admin bar (Home, Clients, Payments, Notifications, Profile) on
  `FitTabBar`, added by the router for the admin role only.
- New admin home: greeting, pending payments (unpaged queue) and packages
  on sale, the five newest pending payments, and permission-filtered
  shortcuts. It never loads the client list or `clients/assigned`.
- Restyled (layout and colour only): client list cards, client profile
  sections (the owner's uncommitted refresh button and locked-step icon
  kept), users and roles, staff accounts and history, audit log, payment
  review and details, package management, history and forms, and the
  shared admin widgets. Hard-coded light-only status colours replaced
  with `FitTone` so dark mode reads correctly.
- Layout fixes found by the new tests at 320 px with 2× text: the client
  profile payment-history row and the users-and-roles role dropdown.
- Tests: `test/features/admin/admin_workspace_test.dart` (summary unit tests,
  admin tabs, dashboard never loads client lists, staff with and without
  payment access, 320 px / 2× text light and dark layouts for seven admin
  screens). Updated `staff_accounts_page_test` for the status pills and
  `role_authorization_test` to fake the dashboard's payment and package
  data. Results: analyze clean; Flutter 377/377; backend 163/163. No
  backend, Firebase, API, auth or permission changes. Not yet tested by
  the owner on a device.

## 2026-12-07 — Phase 3: dietitian interface

- Owner approved Phase 2 after testing on an Android phone, then approved
  the Phase 3 plan with three decisions: (A) the dietitian home must not
  load assigned clients; (B) a dedicated client overview page on the
  assignment route; (C) visual-only changes to the plan editors.
- Five-tab dietitian bar (Home, Clients, Agenda, Notifications, Profile) on
  the shared new `FitTabBar`; added by the router for the dietitian role
  only.
- New dietitian home: greeting, consultations today and this week
  (Sunday–Saturday, Nepal time), today's agenda and shortcuts. It calls
  only `dietitian/consultations`, never `clients/assigned`.
- New client overview page on `/dietitian/assigned-clients/:id`: header
  with initials and email, Records and diet plans, full intake form,
  onboarding progress, consultation card, assignment details.
- Restyled (layout and colour only): assigned client cards, intake review,
  consultation agenda, records plan cards, diet plan editor and the
  15-day editor/view/nutrition summary. No change to labels tests rely
  on, keys, editing, validation, nutrition calculations, warnings, saving,
  submission or approval.
- Tests: `test/features/dietitian/` (agenda summary unit tests, tab
  navigation with a check that home never reads client records,
  staff/admin without the dietitian bar, client overview, 320 px / 2× text
  layouts in light and dark). Results: analyze clean; Flutter 369/369;
  backend 163/163. No backend, Firebase, API, auth or permission changes.
  Not yet tested by the owner on a device.

## 2026-12-07 — Phase 2: client interface

- Bottom navigation: five working tabs (Home, My Plan, Consultations,
  Notifications, Profile) replacing the disabled Pro/Explore/Store/Tools
  placeholders. New client consultations page (upcoming and past, a
  "Payment verified" banner, no booking). Route permissions reuse existing
  ones (`view_own_consultations`, `view_own_client_records`).
- Dashboard: greeting with the client's first name, BMI and weight tiles,
  restyled membership, intake and updates cards, "Our dietitians" link.
- New BMI and weight-history page (`/client/wellness`, read-only). No
  "Update weight" button — no safe existing workflow (see
  `docs/PROJECT_CONTEXT.md`).
- Welcome slides rewritten with FitNEP's real flow (package → intake and
  consultation → plan); removed the borrowed "Kate/coach" copy. Login,
  sign-up and password recovery share a restyled header and card.
- Public "Our dietitians" page with the three approved names, initials and
  placeholder text only.
- Packages: NPR intro banner, toned duration and membership chips; the
  manual payment-proof flow is unchanged. Intake: step header card; fields
  and validation unchanged.
- Clients see published plans with Overview / Meals / Tips pill tabs and a
  "Your meal plan is ready" banner; other roles keep the full card.
- Fixed an existing overflow in the onboarding progress step row at 320 px
  with 2× text.
- Tests: new navigation, wellness, dietitians and 320 px / 2× layout tests
  (light and dark); updated welcome, home, records and role tests for the
  new copy and tabs. Results: analyze clean; Flutter 361/361; backend
  163/163. No backend, Firebase, API, auth or permission changes.

## 2026-12-07 — Phase 2 planning; project docs created

- Created `CLAUDE.md`, `docs/PROJECT_CONTEXT.md` and this log.
- Owner decision: no Git commits until all development phases are complete;
  one UI phase at a time with approval between phases.
- Prepared the Phase 2 (client UI) implementation plan for approval.

## 2026-12-07 — Commit plan verified (reference only)

- Grouped all uncommitted work into nine commits; rebuilt each commit in a
  scratch copy outside the repository and ran analysis and tests for every
  intermediate state (all passed). Kept as a reference; to be regenerated.

## 2026-12-07 — Phase 1: design system

- `lib/view/theme/app_theme.dart`: fresh green palette (primary `#18763F`,
  dark `#86DCA6`), white cards, pill buttons and chips, rounder cards and
  inputs, navigation bar and rail themes, accent and gradient tokens.
- New `lib/widgets/ui/` components (see `CLAUDE.md`) and
  `test/widgets/fitnep_ui_test.dart`.
- Fixed issues found by the new tests: chart labels overflowing at 2× text,
  amber status text below 4.5:1 contrast, a `const` constructor assert.
- Results: analyze clean; 343/343 Flutter tests passed.

## 2026-12-07 — Emulator verification

- All seven emulator-dependent suites passed, including the six-stage
  onboarding test proving plans cannot be published before the consultation
  is completed. One RBAC test skips by design with triggers enabled; it
  passed in a separate trigger-free run (39/39).

## 2026-12-07 — Read-only audit

- Audited branch `barsha`, 63 uncommitted items, architecture and role UIs.
- Baseline: backend 163/163, `flutter analyze` clean, Flutter 338/338.
