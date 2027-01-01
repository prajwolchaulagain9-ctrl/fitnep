# FitNEP project context

Last updated: 2027-01-01

## Code organisation (team decision, 2026-12-31)

The Flutter code and its tests are grouped by feature, with one folder for each role. MVVM
was removed and no other formal architecture replaces it. Folders and conventions:
[lib/README.md](../lib/README.md). Sections below may describe earlier work with old folder
names.

## Food alternatives and swaps (US51, merged from `development`, 2027-01-01)

Automated tests pass. Not tested on a phone and not deployed from this branch.

- **Dietitian:** "Food Alternatives" on Home (`/dietitian/exchange-lists`) holds the exchange
  lists, approvals and history. A client's page opens the same screen for that client. An
  approval covers one food for another, in one direction, or a whole exchange list, for all
  clients, all except some, or selected ones. Exclusions always win.
- **Client:** "Swap food" on Meals shows the approved alternatives with a serving that matches
  the calories of the planned food. After the client confirms, the server checks the approval
  again and saves the swap for that food, meal and date. The published plan does not change.
- **Allergies and diet:** the server checks every alternative against the client's latest
  submitted intake, also on confirmation. Foods that conflict, or cannot be checked, are never
  offered. The app only explains the server's answer: "Checked against your recorded
  allergies…", "No compatible alternatives" or "More information needed". Unusual wording in
  the allergy or restriction answer therefore gives a client no swaps until it is clarified.
- **Flutter:** `lib/nutrition/` (approvals, history and their screens) and `lib/client/`
  (`providers/food_swap.dart`, `widgets/food_swap_sheet.dart`,
  `widgets/food_restriction_feedback.dart`).
- **Backend:** `food_alternative_approvals.ts`, `approved_alternatives.ts`, `food_swaps.ts` and
  `food_swap_serving.ts`. Routes and rules: `functions/README.md`. Client history contract:
  `docs/food-alternative-client-history.md`.
- **Still to do:** a phone test, and deploying the backend before the app.

## US47: activity goals (in progress)

**Test suite:** cut from 2,567 to 235 distinct tests on 2026-12-31, on the team leader's
decision. Counts on 2027-01-01:

- Flutter (`test/`): 187.
- Backend: 34 without an emulator, 129 with emulators and 3 for packages with emulators.
- Integration (`integration_test/`): 13. Some repeat Flutter tests.

Older test counts and test file names in this document are history. Details and known gaps:
`docs/DEVELOPMENT_LOG.md`.

**Validation (2026-12-30):** all US47 work, merged with `development`, passed its automated
checks, and a debug APK was built. Results: `docs/DEVELOPMENT_LOG.md`.

- Backend: type check and build passed; unit tests 411 of 411; emulator suite 519 passed,
  0 failed, 2 skipped; roles suite 150 of 150 (including those 2); package emulator suite
  13 of 13.
- App: formatting (725 files) and analysis clean; 1,943 of 1,943 tests passed.
- A release APK, including background step saving, was built on 2027-01-01 without the release
  signing key.
- **Outstanding:** testing on a physical phone, a signed release build, the Google Play health
  declaration, running the `integration_test` files, and deployment.

Unit 1, the daily step goal, is built and tested with automated tests
(2026-12-29); phone test and deployment open. Rules: `docs/rbac.md` (Daily step
goal).

- The client sets and changes their own goal, 500 to 50,000 steps, on Health Data
  (`/client/health-data`, `StepGoalCard`). There is no default goal. A change
  applies from today (Nepal time) and earlier days keep their goal.
- With step data the card shows today's steps, percentage and steps to go.
  Without it, only the goal and "No step data yet", never 0%. Steps are never
  typed in.
- Today's steps come from Health Connect (see "Health Connect integration" below).
  Labelled mock data is for development only (`HEALTH_DATA_MOCK_ENABLED`, off by
  default).
- Owner decisions: daily step totals are stored on the server (this replaces "never
  uploaded" under Home metrics), clients can keep their activity history private from
  the care team, admins never see it, it is kept until the client deletes it, and
  weeks start on Sunday.

Unit 2A, the server side of the daily step history, is built and tested with
automated tests (2026-12-29). Not deployed. Rules: `docs/rbac.md` (Daily step history).

- One total per client and Nepal day, steps only, stored whatever the client shares.
  Assigned dietitians and staff read it only while sharing is on. Admins never do.
- Stored history, sharing consent and the step goal are separate: turning sharing off
  deletes nothing, and the goal is never shared.
- The client can permanently delete the whole history. Days before the deletion cannot
  be uploaded again. The step goal and old undated records stay.
- The old `activity-data` upload is closed (410). Admins can no longer read its old
  records either.

Unit 2B, the client app for that history, is built and tested with automated tests
(2026-12-29). Not deployed and not tested on a phone.

- **2B-A, data (complete):** `StepHistory` model, `StepHistoryRepository` and
  `stepHistoryProvider`.
- **2B-B, screen (complete):** Step history (`ClientStepHistoryPage`,
  `/client/health-data/step-history`, opened from a card on Health Data). It shows one Nepal
  week, Sunday to Saturday, and moves by week, never past today.
  - A day without a saved total says "Not recorded" (today: "Nothing recorded yet"). A saved
    zero says "0 steps". Today shows "so far", and a past total read before its day ended is
    marked as possibly incomplete.
  - Loading, a week without saved days, and errors each have their own state. Try again is
    offered unless the server refused access.
- **2B-C, privacy (complete):** the page and Privacy preferences explain who sees the
  history. Sharing on includes earlier days; sharing off deletes nothing. The choice is
  changed only in Privacy preferences. The records page does not offer admins "Device
  activity".
- **2B-D, deletion (complete):** `StepHistoryDeletionPage` needs a tick and a separate button.
  It keeps the step goal and the old undated records. "Deleted" shows only after the server
  confirmed it. Without a confirmation it says "Not confirmed", and trying again is safe.
  - Clients who have not accepted version 3 reach it from the privacy step ("Delete my stored
    step history"). It uses the deletion-only session (owner decision 2026-12-29; contract in
    `functions/README.md`) and accepts nothing.
- **2B-E, regression tests (complete):** on 2026-12-29, 1,743 passed and 14 failed in the full
  app suite; the 14 also failed without Unit 2B. None failed in the validation of 2026-12-30.

**Health Connect integration** (Android) is built and tested with automated tests
(2026-12-29). Not deployed, and **never run on a phone or an Android emulator**. A release
APK was built on 2027-01-01, without the release signing key. Results:
`docs/DEVELOPMENT_LOG.md`.

It was merged with the Health Connect work on `development` on 2026-12-30, which added
distance, active calories and the Daily Activity page. The validation above covers the merged
code, and its debug APK was built from it.

- **What each reading is for:**
  - Steps: today's steps on Home, Health Data and Daily Activity, the step goal, and the
    saved daily step history.
  - Activity minutes (from exercise sessions): Health Data and Daily Activity.
  - Distance and active calories: the cards on Daily Activity (`ClientActivityPage`,
    `/client/activity`, opened with "View Daily Activity" on Home while connected). Both also
    appear in the "Recent activity" list there and on Health Data.
- **Permissions:** read-only access to steps (`READ_STEPS`), exercise (`READ_EXERCISE`),
  distance (`READ_DISTANCE`) and active calories (`READ_ACTIVE_CALORIES_BURNED`). Android asks
  only after the client continues from FitNep's own explanation, and allowing just one works.
  "Connected" means steps and exercise are allowed; with only some it says "Partially
  Connected". Distance and calories are optional and do not change that. Health
  Data links to Health Connect settings, or to the store when the Health Connect app is
  missing or too old. The privacy link inside Health Connect opens FitNep's Privacy Policy.
- **Exact permissions (2026-12-30):** `healthPermissionsProvider` holds which of the four the
  client allows, and nothing while there is no connection. The status is only a summary:
  - Fully granted (`granted`): steps and exercise are allowed. Distance and active calories may
    still be missing.
  - Partially granted (`partiallyGranted`): something is allowed, but not both steps and
    exercise. FitNep still reads whatever is allowed, and steps are still saved when they are.
- **Missing permissions:** Home, the Steps Counter and Health Data say whether steps or activity
  are not allowed; Daily Activity says it for each of the four figures. This is kept apart from
  "nothing recorded yet today". A figure that is not allowed shows "—", never 0, and allowed
  readings stay visible.
- **Review permissions:** offered on Home while partially granted, and on Health Data while any
  of the four is missing. It opens the permission page directly, without the explanation again:
  the page lists all four as allowed or not, "Allow missing data" asks Android, and a button
  opens Health Connect settings. The list follows what the client changed in settings when they
  return. Android may not show its permission screen after earlier refusals; this differs
  between versions and was not tested on a phone. So when nothing was added, the page says so
  and points to settings. A review that fails does not end a working connection.
- **Phones:** Android 9 and newer; Android 13 and older also need the Health Connect app.
  Something on the phone must record the data there. FitNep itself needs Android 8 or newer
  (`minSdk = 26`, raised from Android 7 on `development`). On Android 8 it says that Health
  Connect is unavailable.
- **Reading:** daily totals for today and the 29 days before it, each from Nepal midnight to
  Nepal midnight, whatever the phone's time zone. Health Connect only offers the 30 days
  before the permission was first given, so an older day could be incomplete and look like a
  real, lower total. Health Connect does the totalling, so a walk recorded by two apps counts
  once. A day without data is missing, never 0.
- **Saving:** whole-day step totals go to the existing daily history
  (`PUT /clients/:id/activity-days`); there is no second history. All readable days are sent
  once per Nepal day, and in between only changed ones. A failed save is shown on Health Data
  and the next reading sends it again.
- **Never sent:** activity minutes, distance and active calories, which are only shown on the
  phone, and mock data. The server has no field for them.
- **Connection:** needs Android's permission and the client's own choice. The choice is kept
  on the phone per account and survives a restart, so another client who signs in must
  connect for themself. No step count is kept with it. Other roles never read or send.
- **Disconnecting** stops reading and saving for that account, also after a restart. Saved
  history stays until the client deletes it, and Android's permission stays until the client
  removes it in Health Connect.
- **Sharing is separate:** daily totals are saved whether or not the client shares them.
  Sharing only decides whether the assigned dietitian and staff may read them.

Limitations of the integration:

- Background saving covers only a short time after the client leaves the app; see "Background
  step saving" below. Everything else is saved when the app is used and Home or Health Data is
  opened. After more than 30 days without that, the older days are not saved.
- No iPhone support (HealthKit).
- Several clients on one phone: the steps belong to the phone, not to a person. If two
  clients both connect, both accounts save the same phone's steps.
- After a permanent deletion, a phone that is still connected starts a new history from that
  day. The deletion page says how to stop it.
- The server refuses a save when the phone's clock is more than 5 minutes ahead.
- Distance, active calories and activity minutes have no history on the server. The app shows
  only what Health Connect still offers, at most the last 30 days.

**Background step saving** (Android, 2027-01-01, ported from `origin/dilochan`). Built and
covered by automated tests, and a release APK was built. **Never run on a phone.**

- **Worker:** `HealthConnectSyncWorker.kt` (WorkManager) starts FitNep's own Dart code without
  its screens (`syncSteps` in `lib/main.dart`, `lib/client/data/background_step_sync.dart`).
- **Schedule:** one unique job, asked to run every 15 minutes (the shortest period Android
  allows) with a network connection. Android decides the real time. A run does nothing while
  FitNep is on screen, because the open app saves by itself.
- **Permission:** Android's separate "read in the background" permission. FitNep asks only when
  the client taps "Allow background saving" on Health Data, never while connecting. It can be
  removed in Health Connect settings. Some Health Connect versions do not have it.
- **What is saved:** the totals of today and yesterday, each from Nepal midnight, added up by
  Health Connect. They go through the same `PUT /clients/:id/activity-days` as from the open
  app. Steps only, whatever the client shares. Missing days are left out.
- **Session limit:** a run uses only the session the app left behind. The hosted server ends a
  session after 15 minutes without use, and a run never starts or renews one. So expect about
  one background save after the client leaves the app, and sometimes none. Saving all day would
  need an approved backend change.
- **Retries:** at most three per period, each after a longer wait, and only after a connection
  failure, a failed reading, 429 or a server error. A refusal is not repeated.
- **Cancelled** when the client disconnects, signs out, or removes the steps or background
  permission, and when a run finds no usable session. Opening FitNep schedules it again if
  everything needed is there.
- **No duplicates:** only one job can exist, and every save is a day's whole total under the same
  installation ID. Saving a day twice never adds steps.
- **Without "Remember me"** nothing runs in the background, and Health Data says so.
- **Status on Health Data:** "on" appears only after Android stored the schedule. Otherwise it
  says off, not available or not running. "On" does not promise that a run has saved anything.

Not verified on a phone: the permission screen, when Android really runs the job, and saving
after the app is closed. Battery saver, Doze and some manufacturers' battery settings can delay
or stop the job, and after "Force stop" it cannot run until FitNep is opened again. FitNep does
not ask to be excluded from battery restrictions.

**Before a Google Play release:** reading Health Connect data, and reading it in the background
(`READ_HEALTH_DATA_IN_BACKGROUND`), must be declared in Play
Console (what is read and why), with a privacy policy that covers it. Check Google's current
requirements first. This has not been done. The Privacy Policy text names only the step count.
Activity minutes, distance and active calories are explained on the permission page, not in
the policy.

**Release warnings (policy version 3):**

1. **Do not release version 3 before the compatible backend and app are ready.** The policy
   promises that clients can delete their step history, and only the Unit 2B app has the
   button.
2. **Deploy the backend and the Firestore rules together with that app.** Older apps cannot
   accept version 3 and may be blocked at the privacy step.
3. **Every existing client must accept again.** Their care team cannot open their shared
   records until they do. Clients under 18 must also confirm guardian permission again.
4. **Clients who decline must be able to reach the deletion-only flow** ("Delete my stored
   step history" on the privacy step).
5. **Health Connect depends on version 3.** It is the wording that covers storing daily step
   totals, so do not release the integration to clients under an older policy. A client who
   has not accepted it cannot save steps. The integration did not change the wording.
6. **Local demo:** a restart renews acceptance for the four built-in demo clients
   (`demo_consent.ts`, 2026-12-30). A client registered in the demo has not accepted the policy
   and cannot save steps or a step goal. Emulator and demo builds skip the privacy step, so they
   cannot fully demonstrate the deletion-only flow.

Remaining limitations:

- The server cannot confirm that a submitted step count comes from Health Connect.
- The backend lets assigned dietitians and staff read shared daily totals, but the app has no
  screen for it yet. "Device activity" on the records page shows only the old undated
  records.
- Nothing in US47 was tested on a phone. The Firestore trigger suites and
  `auth-emulator.test.cjs`, not run for the single units, passed in the validation of
  2026-12-30.

Not built: iPhone support, the care-team history screen (and
clearing it when access ends), weekly summaries, workouts, US49 charts.

## Client engagement and Water Tracker (2026-12-26)

Owner-approved. Status: built and tested with automated tests; phone test and
deployment open. Rules and access: `docs/rbac.md` (Water, goals and badges).

- Home shows Achievement badges, Today's goals and Daily streak, in this order,
  directly under the four health cards (`ClientEngagementSections`). This
  replaces the 2026-12-13 decision that kept meals and water off Home. All
  figures come from one read, `GET /clients/:id/engagement`; while it loads or
  fails, no figures are shown.
- Badges: Hydration Hero (the dietitian's target reached, never the default one),
  Meal Champion (every planned meal of a day recorded, whatever its status: it
  rewards tracking, not eating as planned), Consistency Star (7 days in a row),
  Comeback Champion (tracking again after 3 or more missed days). Workout Warrior
  cannot be earned: no workout feature exists. The workout goal says "Not
  assigned" and is in no percentage.
- A tracked day has every planned meal recorded and some water, or only water on
  a day without planned meals. An unfinished today never breaks a streak.
  Streaks and badges start with this release: older water dates were chosen by
  the app and are not trusted.
- Water Tracker (`/client/water-intake`): bottle, 250 / 330 / 500 ml and custom
  amounts, undo of the latest entry, 7-day chart, comparison with yesterday at
  the same Nepal time. A tap shows at once. Without a clear answer the amount is
  "not saved" and can be sent again with the same request ID, so it never counts
  twice. There is no offline queue; an amount that is still "not saved" is
  forgotten when the page closes.
- Water target: the assigned dietitian sets 500 to 6,000 ml on the client page.
  It starts the next Nepal day. Until then the client sees a labelled 2 L default.
- Republished plans: meals recorded earlier the same day are matched to the new
  version (same reminder ID, else same name) for goals, streak and meal
  adherence. Meals shows them as "Recorded before plan update".
- Expired membership does not stop meal or water tracking (checked, unchanged).
- Later, as its own project: the full workout workflow.

## US56 Phase 1: staff shifts and attendance (completed and tested, 2026-12-23)

Status: completed and tested, ready for commit review. Test results are in the
2026-12-23 entries of `docs/DEVELOPMENT_LOG.md`.

- Task 1, done: the backend shift schedule for admins
  (`functions/src/staff_shifts.ts`). Rules: `docs/rbac.md` (Staff shift
  schedule).
- Task 2A.1, done: `GET /staff/shifts`, the read-only team schedule for staff.
- Task 2A.2, done: the staff Shifts tab shows the weekly Team schedule
  (`StaffShiftsPage`, `teamScheduleProvider`, `TeamScheduleRepository`),
  read-only, Sunday to Saturday in Nepal time. It also asks for the day before
  the week, so Saturday's night shift shows on Sunday morning. Each week is
  requested once per visit; pull down or return to the app to read it again.
- Admin shift management, done: "Staff shifts" on the admin Home
  (`/admin/staff-shifts`, `StaffShiftManagementPage`, permission
  `manage_staff_shifts`) shows the same week and adds, edits and cancels
  shifts through the Task 1 routes. The server decides about duplicates and
  started or finished shifts, and its reason is shown. Trying an unclear save
  again never adds a shift twice.
- Task 3A, done and approved (backend only, 2026-12-22): staff attendance in
  `functions/src/staff_attendance.ts`, with `staff_schedule_guards.ts` shared
  with the shift schedule. Staff check in and out (`record_own_attendance`);
  admins settle missing checkouts, decide on extra hours and approve exceptions
  in advance (`review_staff_attendance`, admin only). Shifts now need the
  admin's confirmation for a second shift on the same date, never overlap, and
  lock once someone checks in; the admin shift form asks for that confirmation.
  Rules: `docs/rbac.md` (Staff attendance).
- Task 3B, backend stage done and approved (2026-12-22): separate
  `staff_reason` (shown to the staff member) and `internal_note` (admins only),
  the deciding admin's name in admin answers, and
  `GET /admin/staff-attendance/:id/history`. Older single reasons stay
  admin-only. Rules, permissions and calculations are unchanged.
- Task 3B, staff screens done, approved and phone-tested by the owner (2026-12-22):
  the My attendance card on the Shifts tab (check in, check out), the weekly
  page `/staff/attendance`, and the person's own shift in "Today's shift" on the
  staff Home. They use `GET /staff/attendance` and the two save routes only.
- Task 3B admin screens, done, approved and phone-tested by the owner (2026-12-23):
  `/admin/staff-attendance` (`review_staff_attendance`, card on the admin Home)
  with Needs review, All attendance (by week, filters for staff and status) and
  Exceptions (add, revoke). A record's page settles or corrects a checkout,
  decides about extra time and shows the full history with the admins' names.
- Not built yet: a way to record who
  covers 6:00–7:00 AM.
- Outside Phase 1: salary deductions, paid leave and shared care work.

## Repository state

- Branch `barsha`. Phases 1–5C are committed and pushed (`c897706`), and
  two `development` merges are committed (`91bd130` client dashboard and
  15-day plan creation; `2422c1e` client daily meals). Five stashes exist
  and must be kept; `stash@{0}` is the backup made before the 2026-12-18
  development sync and `stash@{1}` the US21 Phases 1–5 backup.
- 2026-12-18: `barsha` was fast-forwarded to `origin/development`
  (`77fb75c`) and the work in progress re-applied on top (see
  "Development sync and allergy fixes").
- `origin/development` was pulled into `barsha` (development integration
  HEAD `03c8a69`) and the US21 work re-applied on top of it (2026-12-09).
- Phase 5D and the intake/admin fixes are committed (`a4895ae`, `b8070ef`,
  `ace3c17`). US21 Phases 1–5 are committed:
  `0350e84` (backend meal library and exchange lists) and
  `c865185` (Flutter meal library, exchange lists and plan integration),
  both on top of `03c8a69`. The owner creates every commit manually.
- US32 (publish confirmation and regression tests) is committed
  (`ec9f0d4`). The staff-led approve-and-publish workflow (Phases 1–4) was
  tested by the owner on an Android phone and committed (`e5c108b`,
  2026-12-10). The owner then merged further development work; `barsha`
  was at `d1afd00` when UI/UX Phase 1 started (2026-12-11).
- Support Chat backend B1–B5 is committed (`e042aea` B1, `065f9d6` B2,
  `daee35e` B3, `ef8280e` B4+B5). On
  2026-12-13 the owner committed, in order: `9c48ab7` dietitian D1 top bar
  and navigation, `74675ac` client Support Chat tab (placeholder),
  `abf3aa0` client Home health overview, `fc3fe7c` client navigation test
  follow-up and `7af4744` Phase C Step 1 (Support Chat consent). Then
  `1b6d741` D2b dietitian dashboard summary endpoint (backend) and
  `c776d92` D2a dietitian Home redesign.
- 2026-12-20: the work above is committed locally as `cac5dd2` (backend),
  `65c41d1` (app) and `04c8dfb` (documentation). The UI standardization
  (see "One design system") comes after it.
- Do not commit: `.scratch_emulators/`, all `firebase-export-*` folders,
  `US-20-reference/`.

## Product

| Role | Main features |
|---|---|
| Client | Sign-up and email verification, packages and manual payment proof, onboarding tracker, health intake (drafts, versions), consultations (view), diet plans, notifications, privacy preferences |
| Dietitian | Assigned clients, client records, intake review, Diet Plan Builder and shared templates, editors for older plan layouts, plan history, consultation scheduling |
| Admin | Staff accounts, users and roles, client accounts, packages, payment approvals, audit logs, reading diet plans of clients whose care team they are on |
| Staff | Staff workspace (S1): Home, Clients, Plans, Chat, Shifts tabs; assigned clients' contact details, onboarding, diet plans, Support Chat replies and meal photos; review of submitted plans (approve and publish, or return with a note); audit log when granted. Payments are verified from the Admin dashboard |

Onboarding is strictly ordered and enforced by the backend:
registration → package → payment verified → intake submitted →
consultation completed → plan published.

## UI redesign roadmap

Reference: 11 client screens (intro slides, dietitians carousel, registration,
dashboard, wellness tracking, program enrollment, onboarding form, schedule
consultation, meal plan, plan-ready notification, chat support).

| Phase | Scope | Status |
|---|---|---|
| 1 | Design system and reusable components | **Done** (2026-12-07) |
| 2 | Client interface | **Done and owner-approved** (2026-12-07, tested on an Android phone) |
| 3 | Dietitian interface | **Done and owner-approved** (2026-12-07, tested on an Android phone) |
| 4 | Admin interface | **Done and owner-approved** (2026-12-07, tested on an Android phone) |
| 5 | Whole-app hardening, split into 5A–5F | 5A–5C done, owner-tested on Android and committed. **5D done** (2026-12-08) and committed (`a4895ae`). 5E/5F need separate scope approval |

Backend-dependent features that need separate approval (not in Phases 2–5
unless approved): chat, sleep tracking (water: approved 2026-12-26; steps: see US47), client self-booking of
consultations, PDF download of plans (owner declined for now), and a client
"update weight" action.

Full dietitian profiles are done (2026-12-26; tested on a physical Android
device): public cards at `/dietitians` and a profile page for each dietitian at
`/dietitians/:id`, with bundled content and photos and no backend.

## UI/UX overview (owner decisions, 2026-12-11)

Reference: the owner's overview document (client dashboard, navigation,
Quick Access, staff support chat, AI assistant, escalation, dietitian
workspace). It is a reference, not a pixel copy; the FitNep palette,
cream backgrounds, Inter, Material 3, light/dark themes and `fitnep_ui`
components stay unchanged.

Owner decisions:
- The six-step onboarding and its logic stay. Workout Routine is a
  separate Quick Access feature, never an onboarding step; dietitians may
  create and approve routines, AI never prescribes workouts.
- Client tabs: Home, My Plan, Explore, Consultation. Bell and avatar at the
  top right; privacy and sign-out in Profile. (Revised below: Explore
  becomes Support Chat in Phase C.)
- Meal photos are a core requirement: clients send a photo of every meal
  (Breakfast, Lunch, Dinner or Snack) through Staff Support Chat; staff
  review them and follow up. Dietitians never receive routine photos or
  messages automatically. The "Share meal photos" consent needs a clear
  explanation before chat work; access limits and audit logging stay.
- Escalation: staff escalate only serious health-related text messages to
  the assigned dietitian, who replies in the same conversation. Built; what
  the dietitian sees was decided on 2026-12-24 (see "Support Chat escalation
  and consent version 2").
- Wellness Essentials: no purchasing, payments or supplement
  recommendations; maybe an information-only catalogue later.
- Weight updates: staff record them; the design (with audit history) needs
  owner approval before building.
- AI assistant: separate from staff chat; general education, recipes and
  app help only. No identifiable health data goes to an outside provider
  until provider, data rules, privacy policy and consent are approved.
- Emergency and escalation wording is drafted for owner review before it
  appears in the app.

Revised plan (owner-approved structure, 2026-12-11, after phone testing):
- Quick Access on Home: Wellness Essentials, Workout Routine, Explore,
  Progress (Explore replaces Nutrition). The carousel is on Home only.
- Explore is the success-stories page: only stories, results and photos a
  client explicitly consented to share, reviewed by authorised staff and
  confirmed by the client; first name, initials or anonymous; separate
  consent per photo and detail; withdrawal unpublishes immediately. No
  sample or invented content; an empty state until approved content exists.
- Final client tabs, exactly four in this order: Home, My Plan, Support Chat,
  Consultation. The visible label is "Support Chat". Explore
  is not kept as a fifth tab; it stays reachable from the Explore Quick
  Access card on Home. (Original 2026-12-11 plan: keep Home, My Plan,
  Explore, Consultation until the Phase C chat screens were ready.)
  Current decision (owner, 2026-12-13): Support Chat replaced Explore in
  the client bottom navigation on 2026-12-13, labelled "Support Chat". It
  shows a placeholder for now; the actual chat UI is future work (Phase C).
  See "Client UI updates, 2026-12-13".
- Support Chat: one conversation per client with every active staff member
  on the current care team (each reply records its sender; removed staff
  lose access at once). Backend-enforced lock until the client's diet plan
  is published (same server check as the onboarding plan step); not locked
  again by membership expiry; deactivated accounts lose access. Separate
  consents: Support Chat, Share meal photos, Share nutrition records
  (turning nutrition sharing off never blocks text chat).
- Meal photos: one history. The Meals page photo button stays as a shortcut;
  every photo, from either place, appears in the chat with the same
  consent, authorisation, timestamp and duplicate rules. Routine meal
  photos are for assigned staff only: no dietitian access or photo
  notifications, no default admin access (any exception is an explicit,
  audited permission). Progress photos are visible to the owner and current assigned dietitian
  under their own consent. Dated height and weight history is also limited to
  the owner and assigned dietitian, with nutrition sharing required for the
  latter. The dietitian can open the Progress summary from the Records icon.
  Daily weight logs are entered by the client and stay private to that client.
- Staff inbox separates unread messages, new meal photos and clients with
  missing meals: a meal scheduled in that day's published plan with no
  photo by the end of the day, Nepal time; one photo satisfies one meal.
- Escalation: staff escalate serious health text messages to the assigned
  dietitian in the same conversation, for the messages they select (see
  "Support Chat escalation and consent version 2").
- Home metrics (Phase F): four cards (BMI, Current weight, Sleep, Steps)
  for every registered client, never restricted by payment, membership,
  consultation, plan publication or onboarding completion. The cards always
  show; without data they show an empty, Connect or unavailable state, never
  a hidden card or an invented value. BMI uses the latest valid weight and
  height and updates with each new valid weight entry; Current weight shows
  the latest authorised record, keeping weight history, authorisation and
  audit. Sleep shows actual daily sleep duration and Steps the actual daily
  step count, after device permission and consent. All four fit at 320 px
  with 2x text in light and dark mode. Staff weight recording: assigned
  staff only, immutable entries, corrections as new entries with a reason
  and a link to the corrected one, who and when recorded, no weight value
  in audit metadata, latest by measurement date. Sleep (not built
  yet) is read on the device only (Health Connect on Android 9+, HealthKit on
  iOS), never uploaded or shared. Steps are read from Health Connect (built for
  Android on 2026-12-29, see US47): daily totals are uploaded to FitNep, and the
  assigned dietitian and assigned staff can read them only while the client
  shares device activity, admins never; older devices show an unavailable state rather than
  raising the app's minimum Android version (it was raised to Android 8 on
  `development` on 2026-12-29). Never fabricated values.
  The four cards' UI was built on 2026-12-13 ahead of Phase F (see "Client
  UI updates, 2026-12-13"): Sleep and Steps show only a not-connected
  state until Phase F adds device data; staff weight recording and the
  health-data work above are still future work.
- Phases: A Explore card and stories empty state (implementation complete
  2026-12-11; the owner tested it on a physical Android phone, confirmed
  that the Explore Quick Access card opens the Explore page and that it
  works as expected); B Support Chat backend; C chat screens and the
  tab change; D dietitian escalation; E success stories and moderation;
  F Home metrics and health data. Later, each approved separately:
  dietitian dashboard and navigation, AI assistant, Workout Routine and
  Wellness Essentials.

Original order (superseded by the revised plan): 1 client dashboard and navigation
(done 2026-12-11, awaiting owner review); 2 dietitian dashboard and
navigation; 3 staff chat backend; 4 client and staff chat UI with meal
photos; 5 dietitian escalation; 6 dietitian Plans tab and dashboard
counts; 7 AI assistant after approval; 8 Workout Routine and Wellness
Essentials once their requirements are final.

## Phase B (Support Chat backend), task by task

Approved structure (2026-12-11): B1 consent and consent audit; B2 meal
photos for assigned staff only; B3 chat access rules and data model; B4
conversation and text-message API; B5 meal photos in the chat history; B6
chat notifications; B7 staff inbox summary; B8 Firestore rules and full
regression. One task at a time; the owner commits each task before the next.
Progress (2026-12-12): B1–B5 complete; B6 starts only after owner approval.
Owner decisions: sticky unlock (`unlocked_at`, `unlocked_plan_id`) after the
first valid published plan; without Support Chat consent the client can
read but not send and staff have no access; storage in
`conversations/{clientId}` with subcollections; no backfill of older meal
photos; several photos per planned meal, one meal counted once, one photo
never for two meals; at most one unread chat notification per conversation
and recipient; contact details allowed in messages; `meal_type` optional
until Phase C; dedicated `chat.*` audit actions including
`chat.inbox_viewed`; messages immutable; 30 text messages per minute per
sender. The locked-state request never creates a conversation.

### B1 (Support Chat consent and consent audit) summary

- New sharing choice `shareSupportChat` (`share_support_chat` in
  `privacy_preferences/{clientId}` and the `/privacy/preferences` API), off
  by default for new and existing clients: a missing document or field reads
  as off. No other choice implies it, and it implies none: meal-photo uploads
  still need only Share meal photos, and turning nutrition sharing off does
  not affect it.
- `FirestorePrivacyPreferencesRepository.updateSharing` saves only choices
  whose value changes (unchanged submissions write nothing) and, given the
  signed-in client and correlation ID, writes one `privacy.updated` audit
  event per changed choice in the same transaction: target
  `<clientId>/privacy/<field>`, status `enabled` or `disabled`, client ID.
  No other data. The demo seed still writes without audit.
- Since 2026-12-24 the consent also has a version, and turning it off closes an
  open escalation (see "Support Chat escalation and consent version 2").
- `healthSharingChoices` gains `support-chat` → `shareSupportChat` for the
  later chat reads (B3 adds the staff-only chat rule; no route uses the
  category yet). The old `messages` category keeps nutrition sharing.
- The app reads only the privacy fields it knows, so the new field changes
  nothing there; the consent screen is Phase C, with wording for approval.

### B2 (meal photos for assigned staff only) summary

- Routine meal photos (`meal-photos` records: list, single record and photo
  preview) can be read only by the client and active staff on the client's
  current care team. The assigned dietitian and admins are refused with the
  existing 403, even when an admin is in `team_member_ids`; there is no
  admin override. Other categories (nutrition records, progress photos,
  device activity, weight history, plans, intakes) keep their earlier
  care-team access.
- One rule: `staffOnlyHealthCategories` (`meal-photos` only) in
  `audited_health_reads.ts` sets the new `staffOnly` flag of
  `PrivateRecordAccessService.assertCanRead`, used by every record read and
  by the post-download recheck in `readPhoto`. Account status, role
  revision, current assignment, privacy acceptance and Share meal photos are
  still checked on every read, so removal from the team revokes access at
  once.
- Uploads are unchanged: they still need only Share meal photos, never
  Support Chat consent.
- App: the client records page (`ClientRecordsPage`) offers the Meal photos
  category only to clients and staff; dietitians and admins no longer see
  it. Other categories and navigation are unchanged.
- Firestore rules unchanged (B8).
- Tests (2026-12-11): backend unit 257/257, emulator suite 281 passed and
  2 skipped, role-access emulator 76/76, Flutter 686/686.

### B3 (Support Chat foundation) summary

- `functions/src/support_chat.ts`, `SupportChatService` (service only; the
  HTTP routes, messages, notifications and inbox are B4–B7, so nothing
  calls it from the app yet). One conversation per client at
  `conversations/{clientId}`: `kind: "support_chat"`, `client_id`,
  `created_at`, `unlocked_at`, `unlocked_plan_id`, `last_message_at`,
  `last_client_message_at`, `last_staff_message_at` (last three null
  until B4). `messages` and `read_state` subcollections are reserved.
- Rule (owner, 2026-12-11): a client is permanently eligible from their
  first genuinely valid published plan, new or legacy. One resolver,
  `firstValidPublication` (`functions/src/support_chat_unlock.ts`), serves
  both the publication hook and the request-time fallback, so both record
  the same plan and the same stored Timestamp (copied, never rebuilt;
  Firestore keeps microseconds). Earliest wins; ties by plan ID.
- A publication counts if either:
  - current rules accept the plan now (`readOnboardingRecords`,
    `publishedDietPlanFields`, as for plan access), counted from its
    earliest publication record after the consultation (or, for plans with
    no record, the stored `published_at` as before); or
  - history proves, at its time T: T from an immutable publication record,
    T on or after 2026-11-25 (Nepal; intake review history starts then), a
    completed consultation at or before T (`consultationCompletedAt`, now
    also returned by `readOnboardingRecords`), the intake submitted or
    reviewed and not awaiting information at T (intake submissions plus
    `intake_review_history`), and a verified package proven at or before T.
- Publication records: catalogue versions (created at publication,
  `created_at`), day-wise versions (`status: "published"`, `updated_at`
  set at publication and never changed afterwards) and the new plan field
  `first_published_at`. It is set only by a publication of a plan with no
  earlier publication (no `published_at`, `published` or legacy status), so
  republishing never moves it and legacy plans never get an invented time.
- Package proof: (1) memberships with stored `status: "active"` (set at
  activation and never changed back; expiry is derived from the dates, so
  an expired or completed package still counts) and a `payment_id`: its
  `start_at` (activation requires start at or after verification); the
  payment's own time (manual `verified_at`; checkout `reviewed_at` with
  `status: "verified"`), checked against client and membership; or a
  `payment.verified` audit event for that payment (owner-approved
  exception): `outcome: "succeeded"`, `status: "verified"`,
  `target_type: "payment"`, `target_id` = the payment, `client_id` = the
  client, `occurred_at` set. (2) Retained legacy `customer_purchases`
  under the client, on the `assignmentStatus` terms: `is_active` not
  false, `purchased_at` and `expires_at` Timestamps with `expires_at`
  later, `customer_id` (if present) the client; proof time `purchased_at`,
  whether or not it has expired since.
- Precision (`provablyAtOrBefore`): Timestamps (publications, intake
  events, audit events, purchases) compare exactly by seconds and
  nanoseconds. ISO strings (membership `start_at`, payment times,
  consultation `completed_at`) hold milliseconds only, so they count only
  in an earlier millisecond than T. `consultationProgress` now also returns
  the stored completion value (`completedStored`) for this; the current-
  rules path keeps the gate's millisecond rule.
- Reads: per-plan version queries and per-membership payment and audit
  reads run in parallel; intake and package history is read only when a
  historical candidate is earlier than the current-rules result. No caps,
  no caches.
- Field projections (owner-approved): plan, published-version and intake
  head/version reads fetch only the fields the resolver uses
  (`planHistoryFields`, `planVersionHistoryFields`, `intakeHistoryFields`
  in `support_chat_unlock.ts`), never plan content or intake answers. A
  test checks that the projected snapshots hold exactly those fields.
- Publication hook: both layouts in `writeDietPlan` call
  `prepareSupportChatUnlock` after the unchanged gate (`planPublishBlocker`)
  and before any write. With no conversation yet it creates one with the
  resolver's earliest publication, or else the plan being published at its
  `published_at` (same commit); `created_at` is the commit time; one
  `chat.conversation_created` event. An existing conversation is never
  changed; concurrent publications conflict on its read and Firestore
  retries one, and `transaction.create` never overwrites.
- Request-time fallback (`SupportChatService.conversation`): if no
  conversation exists, the same resolver creates it, so a legacy client
  with a historically valid publication unlocks even after package expiry
  or an intake re-request. Otherwise the state is `{status: "locked"}` and
  nothing is written. Once created it never locks again.
- Access (`authorize`, every request, inside the transaction): active
  account with the current role revision; the client only for their own
  conversation, reading without Support Chat consent but sending only with
  it; staff only when on the current care team (role revision on the
  assignment), the client has accepted the privacy policy and Support Chat
  consent is on. The dietitian and admins were always refused in B3 and B4;
  since 2026-12-24 the current dietitian can read an open escalation, admins
  still nothing. `support-chat` joined `staffOnlyHealthCategories`.
- Legacy `GET /conversations/:id` and `GET /messages/:id` refuse any
  document with `kind: "support_chat"` (also rechecked inside the read
  transaction); other conversations and messages are unchanged.
- Audit: actions `chat.conversation_created`, `chat.message_sent`,
  `chat.messages_read`, `chat.read`, `chat.inbox_viewed`; target types
  `support_chat` and `support_chat_inbox`. Only creation is written in B3
  (B4 adds `chat.message_sent` and `chat.read`).
- No new permission in B3: the role rules are in the service; B4 added
  the route permission `use_support_chat` (mirrored in
  `lib/account/models/role_permissions.dart`). Firestore rules
  unchanged (B8).

### B4 (conversation and text-message API) summary

Completed 2026-12-12 in six reviewed steps. Backend only: no app screens,
notifications, unread counts, read receipts or staff inbox (B6, B7, C).
Firestore rules unchanged; the catch-all deny covers the new paths (B8).

- Permission `use_support_chat`: a role permission for client and staff
  only when B4 was built; dietitians now hold it too, and the service limits
  them to an open escalation (`authorization_policy.ts`, mirrored in
  `lib/account/models/role_permissions.dart`; not a per-account
  grant). Admins and unverified accounts get 403
  `permission-denied` before any route. Routes (`endpoint_access.ts`,
  `rbac_http.ts`):
  - `GET /support-chat/:clientId` (state)
  - `GET /support-chat/:clientId/messages?before=&limit=` (history)
  - `POST /support-chat/:clientId/messages` (send)
  The service then runs the B3 `authorize` inside each transaction.
- Access: the client reads their own conversation with or without Support
  Chat consent and sends only with it (403
  `support-chat-sharing-required` otherwise). Staff read and send only while
  active, on the current care team with the current role revision, with the
  client's privacy acceptance and Support Chat consent; removal, an inactive
  account or consent withdrawal refuses them at once (403
  `permission-denied`). Admins are always refused, even in
  `team_member_ids`; a dietitian needs an open escalation. Meal-photo and
  nutrition-record sharing neither grant nor remove chat access, and Support
  Chat consent never allows a meal-photo upload.
- Locked and unlock: until the client's first valid published plan the
  state is `{status: "locked"}` with nothing written; history and send give
  409 `support-chat-locked`. The B3 unlock is unchanged: publication
  normally creates the conversation; otherwise the first read or send
  creates it from `firstValidPublication` (one `chat.conversation_created`
  event, in the same commit), and it never locks again.
- Validation (`support_chat_messages.ts`, `parseSendMessageInput`): the body
  holds exactly `text` and `request_id` (other keys, including any sender
  fields, are refused). Text: well-formed UTF-16; CRLF becomes LF; no C0
  or C1 control characters except newline and tab (DEL and a lone CR
  refused) and no bidi overrides or isolates (U+202A–U+202E,
  U+2066–U+2069), checked before trimming; trimmed; 1–2,000 Unicode code
  points (an emoji counts as its code points). Phone numbers, e-mail
  addresses, emoji and any script are allowed; text is stored as sent (no
  normalisation). `request_id` matches `[A-Za-z0-9_-]{16,128}`. Failures
  are 400 `invalid-argument` before anything is read.
- Messages: `conversations/{clientId}/messages/{messageId}`, `messageId` =
  SHA-256 of sender, client and request ID. Fields: `kind:
  "support_chat_message"`, `client_id`, `sequence` (1, 2, 3 … without
  gaps), `type: "text"`, `sender_id`, `sender_role` (`client` or `staff`),
  `sender_name` (the account's stored name at sending, else "Client" or
  "FitNep staff", never an e-mail), `text`, `request_fingerprint` (SHA-256
  of the text), `created_at` (server time). All set by the server from the
  signed-in account; written with `transaction.create` and never changed.
  The API shape leaves out the fingerprint and, since B5, the sequence.
- Send (one transaction, every read before any write): authorize, the
  message document, the conversation, then (new messages only) the
  sender's rate log. Same request ID and text: 200 with the stored message,
  nothing written, no rate slot used. Same request ID, other text: 409
  `request-conflict`. New: 201; the message, the conversation update
  (`message_count`, `last_message_at`, `last_client_message_at` or
  `last_staff_message_at`), the rate log and one `chat.message_sent` event
  commit together.
- Rate limit: at most 30 new messages per sender (all their conversations
  together) in a rolling window; each accepted message counts for 61
  seconds (60 plus one second of margin). Log
  `support_chat_rate_limits/{senderUid}`, `sent_at`: at most 30 Timestamps.
  "Now" is the Firestore read time of that log in the transaction (checked
  on the SDK and emulator), never the server clock. Over the limit: 429
  `rate-limited` with `Retry-After` (seconds until a slot frees, at least
  1), nothing written. A malformed log fails closed (503).
- Contention: Support Chat transactions run with at most 5 attempts
  (`runSupportChatTransaction`); contention beyond that is 503
  `support-chat-busy` with `Retry-After: 1`, never 429. Nothing is saved,
  so the same request can be sent again. In 40 concurrent sends at most 30
  succeed; about half of a burst usually gets 503.
- State response: `{data: {support_chat: {status: "locked"}}}` or
  `{status: "unlocked", can_send, conversation: {client_id, created_at,
  unlocked_at, last_message_at, last_client_message_at,
  last_staff_message_at, message_count}}`. Same shape since B5; for staff
  with Share meal photos off the values leave out photo messages (B5).
- History response: `{data: {messages, next_before}}`, at most `limit`
  (1–50, default 50) messages, oldest first. The first page is the newest
  messages; `next_before` fetches the page before, or is null when nothing
  older is visible. Sequences never change and new messages only get
  higher ones, so pages neither repeat nor skip messages while new ones
  arrive. Superseded by B5: `next_before` and `before` are now an opaque
  message-ID cursor (no longer a number), messages no longer carry
  `sequence`, and invalid stored documents are skipped while a page is
  filled rather than returning empty pages. Other or repeated parameters
  are 400; invalid documents are never returned raw; a fractional
  sequence fails the read (503).
- Audit (identifiers only, never text, fingerprints or request IDs):
  `chat.conversation_created` once per conversation; `chat.message_sent`
  per new message (`record_ids`: the message ID); `chat.read` per
  successful state or history read, client or staff, in the same
  transaction (history reads add the returned message IDs). Locked,
  refused and invalid reads write nothing. `chat.messages_read` and
  `chat.inbox_viewed` stay unused until B6/B7.
- Errors: 400 `invalid-argument`; 401 signed out; 403 `permission-denied`
  or `support-chat-sharing-required`; 409 `support-chat-locked` or
  `request-conflict`; 429 `rate-limited`; 503 `support-chat-busy` or
  `unavailable` (a stored document that is not valid Support Chat data).
- Tests: `functions/test/support_chat_messages.test.ts` (validation, model,
  rate-limit and query rules) and the Support Chat tests in
  `rbac_policy.test.ts` and `rbac_emulator.test.ts`. Results: see the
  development log, 2026-12-12.

### B5 (meal photos in Support Chat) summary

Completed 2026-12-12 in four reviewed steps (Step 3 with an approved
privacy fix). Backend only: no notifications, inbox, unread counts, read
receipts, missing-meal detection, `meal_type` choice, Firestore rule
changes, backfill, migration or app screens (B6–B8, Phase C).

- Photo messages (`support_chat_messages.ts`): every new meal-photo record
  becomes one Support Chat message in the same Firestore transaction, so
  both commit or neither does. Message ID: SHA-256 of
  `support_chat_meal_photo`, the client ID and the photo record ID (one
  message per photo, never two). Stored fields: `kind`, `client_id`,
  `sequence` (the next number after text messages, shared counter),
  `type: "meal_photo"`, `sender_id` (the client), `sender_role: "client"`,
  `sender_name` (stored name, else "Client"), `photo_record_id`,
  `content_type`, `meal` (the scheduled-meal identity, or null for a plain
  upload), `photo_recorded_at` (the photo's time) and `created_at` (commit
  time). No image bytes, text or fingerprint; the image stays in
  `client_records/{clientId}/meal-photos`.
- Upload paths (`firestore_private_records_store.ts`): the inline upload
  (`collectRecord`) and the Cloudinary finish (`finishPhotoUpload`, also
  used by `recoverPhotoUploads`) prepare the message before any write and
  write it with the record. Recovery has no signed-in account: the sender
  is still the client. Photo uploads, their consent rules and the photo
  routes are otherwise unchanged; Support Chat consent is not needed for a
  photo to reach the chat.
- Locked conversation: no message, now or later (no backfill). If the
  client has a valid published plan but no conversation yet, the B3
  fallback creates it in the same commit (one
  `chat.conversation_created`). Each photo message updates
  `message_count`, `last_message_at` and `last_client_message_at` and
  writes one `chat.message_sent` event (the message ID only). Photo
  messages do not use the text rate limit.
- History visibility (`GET /support-chat/:clientId/messages`): the client
  sees every text and photo message, also after withdrawing Support Chat
  or Share meal photos consent. Staff (still needing Support Chat consent
  and the B4 access rules) see photo messages only while Share meal photos
  is on; otherwise photo messages are left out completely, with no
  placeholder or metadata. Nutrition-record sharing has no effect.
  Admins, unassigned and inactive accounts stay refused; dietitians never see
  photo messages.
- Public message shape (history and send, the same for clients and staff):
  text `{id, type: "text", sender_id, sender_role, sender_name, text,
  created_at}`; photo `{id, type: "meal_photo", sender_id, sender_role,
  sender_name, created_at, photo: {record_id, content_type, meal,
  recorded_at}}`. No `sequence` (its gaps would show staff how many
  messages are hidden); it stays in Firestore for ordering and paging.
  Phase C must keep messages in the order the server returns them.
- Paging: `before` is an opaque cursor, the ID of the oldest message on
  the previous page (64 lowercase hex characters), returned as
  `next_before`. The server looks it up in that client's conversation and
  pages below its stored sequence: a changed, unknown or damaged cursor,
  or one from another client's conversation, is 400 `invalid-argument`
  with nothing audited. A cursor naming a photo still works, so a consent
  change between pages does not break paging. Pages are filled by reading
  older messages in batches of 50 until `limit` visible messages plus one
  are found or none are left, so hidden or damaged messages never end a
  page early; `next_before` is null only when nothing older is visible.
  `limit` rules are unchanged.
- State for staff with Share meal photos off (`GET /support-chat/:clientId`,
  same response shape): `message_count` is the stored count minus a count
  of `type: "meal_photo"` messages; `last_message_at` and
  `last_client_message_at` are the times of the newest messages history
  would show that reader (read back in batches of 50 with the same
  converter, so photos and invalid documents are skipped);
  `last_staff_message_at` is unchanged (only clients send photos).
  Clients, and staff with the consent on, get the stored values.
- Legacy text messages (owner decision, 2026-12-13): a stored document
  with no `type` field at all is read as `type: "text"` in history, state
  and cursors, but only if it has the full text structure, a 64-hex
  `request_fingerprint` and no meal-photo fields. `type: null` or any other
  value, missing fields, or photo fields make it invalid, never text. The
  service always stores `type`; no migration or backfill.
- Audit and photos: `chat.read` lists only the returned message IDs, so a
  staff read with photos hidden names no photo message. Images are served
  only by the existing staff route
  `GET /clients/:id/records/meal-photos/:recordId/photo`, with its consent
  check and `health.read` audit; B5 adds no photo route.
- Limitations: a staff read with photos hidden may scan far back through
  hidden photos (no cap, by design, so nothing is skipped), which slows
  very long conversations. `message_count` counts stored message
  documents (minus photos for staff without meal-photo consent), so a
  malformed document, which the service never writes, is still counted
  although history leaves it out; excluding it would need a full scan per
  read or a new counter. A photo message ID can be computed by someone
  who already knows the photo record ID; used as a cursor it reveals
  nothing new.
- Tests: `support_chat_messages.test.ts` (photo model, cursor format) and
  the B5 tests in `rbac_emulator.test.ts` (atomic upload paths, recovery,
  locked fallback, visibility under both consents, hidden-photo paging,
  damaged records, cursor tampering and cross-client cursors, staff state
  values, legacy text messages without `type` and malformed ones). Results: development log, 2026-12-12.

## One design system (2026-12-20)

Every role uses one theme, one set of components and one set of layouts.
[DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) is the guide. The phase summaries below
describe each phase as it was built; where they differ from that page, for
example on the old side menu, that page is right.

- Tokens: `lib/shared/theme/app_tokens.dart` (spacing, corners, widths, sizes,
  motion) beside the colours and control styles in `app_theme.dart`.
- Components: `lib/shared/widgets/ui/`, including page frames (`FitPageList`,
  `FitPageScroll`), `FitAppBar`, notices, details rows, dialogs, sheets and
  messages. Shared app parts are in `lib/shared/widgets/`.
- Role workspaces share `RoleHomeScaffold`, `RoleGreeting` and
  `WorkspaceTabBar`. Tabs, pages and permissions are unchanged.
- Admin management pages open from the admin Home, listed in `role_menu.dart`.
  The side menu and `RoleHomePage` are gone.
- `test/shared/design_system_test.dart` fails when a screen uses its own
  colours, corners, spacing, text sizes, cards, app bars, messages or sheets.
- The admin sample data (`AdminLocalDatasource`) moved to `test/support/`,
  because only tests use it.
- Kept although unused: the staff weight pages (`staff_enter_weight_page.dart`,
  `staff_request_weight_update_page.dart` and their controllers; no route or
  backend) and `PrivacyPolicyPage.review` (an older consent screen). The owner
  decides about both.
- Not changed: backend, Firebase configuration, rules, permissions, payloads
  and business rules.

## Dashboard redesign roadmap (owner decisions, 2026-12-13)

- The client dashboard is treated as complete for this redesign (owner
  tested it on a phone); only bug fixes and previously approved features.
- Order, one task at a time, each reviewed and phone-tested by the owner
  before the next: D1 dietitian top bar and navigation (done, `9c48ab7`);
  D2 dietitian workspace Home (D2a layout done, `c776d92`; D2b backend
  summary done, `1b6d741`; D2b frontend next); S1 staff visual refresh and
  navigation; A1 admin consistency and navigation. S1 and A1 have not
  started.
- Staff and admin navigation: Option C (bell and avatar top bar; the side
  menu and sign-out icon removed only after checking that every
  destination, including Payments, Plan reviews and audit access, stays
  reachable).
- Deferred (backend, separate approval): a dietitian-wide plans list (for a
  Plans tab), Support Chat escalation (built since), the dietitian Chat entry and a New
  messages count; B6/B7 and Phases D–F are not part of the redesign. The
  assigned-client and awaiting-review counts were approved and built in
  D2b (see "Dietitian D2").

## Dietitian D1 (top bar and navigation) summary

- `RoleDashboardAppBar` (`lib/shared/widgets/role_dashboard_app_bar.dart`):
  FitNep wordmark and the "Dietitian dashboard" title, a notifications bell
  with the unread count (`unreadNotificationCountProvider`; badge "99+"
  above 99; tooltip "Notifications, N unread") and a `ProfileAvatarButton`
  with the dietitian's initials that opens Profile. Keys use the prefix
  `dietitian_home` (`_notifications`, `_notifications_badge`, `_profile`).
  The client Home keeps its own bar; staff and admin will reuse this one
  in S1/A1.
- `DietitianTab`: Home, Clients, Agenda, Profile. Notifications left the
  bar: the bell opens the unchanged `/notifications` route, which keeps
  the bar with no tab selected (`DietitianTabScaffold` without `current`).
- The dietitian Home no longer has the side menu or the sign-out icon.
  Every former side-menu destination for the dietitian (My profile,
  Notifications, Assigned clients, Consultation agenda) is reachable from
  a tab, the bell, the avatar or a Home shortcut; a test checks this.
  Appearance and sign-out (with its confirmation) are in Profile.
  (Superseded 2026-12-18: the development sync put a Sign out icon back in
  `RoleDashboardAppBar`, beside the avatar. The side menu is still gone.)
- Not changed: Home content and shortcuts, agenda, client pages, plan
  editors, permissions, backend. Home still never loads `clients/assigned`.
  No Plans tab until a plans list exists (deferred). Not yet recorded as
  tested on a phone. (The Home content changed later in D2a; see
  "Dietitian D2".)

## Dietitian D2 (workspace Home) summary

History. The current Home is described in "US57 Dietitian Dashboard".

### D2a: Home layout (`c776d92`)

- Order: greeting (unchanged), one compact statistics card, Quick actions,
  Today's agenda (unchanged, with its consultation details), Tools.
- Statistics card (`dietitian_home_stats`): Today's consultations (with
  "N still scheduled") and This week (Sunday to Saturday, Nepal time),
  both from the existing consultation agenda; side by side, stacked when
  large text needs the room; each opens the Agenda tab. Keys
  `dietitian_home_today_tile` and `dietitian_home_week_tile` kept.
- Quick actions: Clients and Agenda (`dietitian_home_clients_action`,
  `dietitian_home_agenda_action`), existing tab routes and permissions;
  the tile is private to the dietitian Home.
- Tools: Meal library and Exchange lists, existing keys and routes.
- Removed: the Shortcuts rows for Assigned clients, Consultation agenda and
  Notifications; the tabs, quick actions and bell still reach them.
- Agenda loading and errors use `FitLoadingState` and `FitErrorState`
  (Try again reloads the agenda; key `dietitian_home_agenda_error` kept);
  after a failed load no figures or agenda are shown. Pull-to-refresh
  unchanged. Home still makes one request (`dietitian/consultations`) and
  never loads `clients/assigned`.
- Responsive at 320 px with 1x and 2x text, light and dark. The owner
  tested and approved the screen on a phone.

### D2b backend: dashboard summary endpoint (`1b6d741`)

- `GET /dietitian/dashboard-summary`
  (`functions/src/dietitian_dashboard_summary.ts`) returns only
  `{ assigned_clients, plans_awaiting_review }`, with
  `Cache-Control: no-store`. No client IDs, names, plan statuses or health
  information.
- `assigned_clients`: assignments naming the dietitian that
  `getCurrentAssignment` accepts (active assignment, active client and
  dietitian accounts, current role revisions); unassigned, inactive and
  stale assignments are excluded.
- `plans_awaiting_review`: of those clients, the ones who share nutrition
  records and whose latest plan is `submitted`. Draft, returned, published,
  locked and legacy `approved` plans are not counted; clients are counted,
  not plan documents. The latest plan is chosen by `latestOnboardingPlan`
  (`functions/src/assigned_clients.ts`), shared with the Clients list,
  whose behaviour is unchanged.
- Access: permission `view_dietitian_dashboard` (dietitian only) on the
  route, and the service refuses every other role before reading; the
  dietitian's own account must still match the sign-in.
- Audit: one `dashboard.summary_viewed` event per request (target type
  `dietitian_dashboard`, the dietitian's own ID, no client IDs or record
  details); no per-client `health.read` events.
- Cost: one read-only transaction, about 7–8 Firestore reads per client
  (more for clients with several plans). It also reads past assignments
  that still name the dietitian. No stored counters, background jobs,
  polling or changes to write paths.

### D2b frontend: approved design (not built yet)

- The two-statistics card becomes one horizontally scrollable row of three
  statistics: Assigned clients (opens the Clients tab), Awaiting review
  (opens the Clients tab) and Today's consultations (opens the Agenda
  tab). This week leaves the card.
- Today's consultations reuses the existing agenda data: no extra request.
  The two other figures come from one summary request.
- New messages is deferred: dietitians have no authorised Support Chat
  message-count source. They can open only their open escalations, and the
  dashboard (US57) must never show more than that.

### D2 verification

- D2a: `flutter test` 720/720, `flutter analyze` no issues, `dart format`
  clean, `git diff --check` clean.
- D2b backend: `npm --prefix functions test` 294/294; dashboard summary
  emulator tests 5/5; full emulator suite (Auth, Functions and Firestore,
  `FITNEP_RUN_TRIGGER_TESTS=true`) 334 passed, 0 failed, 2 skipped by
  design; the RBAC suite without trigger tests 108/108, including those
  two. No tests were weakened. Run on the test ports (Auth 9098, Firestore
  18090, Functions 5001) with the current `firestore.rules`; the rules
  copy in `.scratch_emulators/` is out of date and should not be used for
  rules tests.
- Found during verification, not changed: meal-photo record transactions
  (`functions/src/firestore_private_records_store.ts`) return 500 instead
  of 503 "busy" when Firestore contention outlasts its retries, which made
  one Support Chat burst test fail once under load. Fixing it needs owner
  approval.

## Client UI updates, 2026-12-13 summary

- Support Chat tab (`74675ac`, test follow-up `fc3fe7c`): `ClientTab` is
  Home, My Plan, Support Chat (`/client/support-chat`, chat-bubble icon),
  Consultation. (Since 2026-12-16 the tab is the real chat; see "Staff S1
  audit".) At first the tab opened `ClientSupportChatPage`, a UI-only
  placeholder: "Support Chat is coming soon" / "You will be able to
  message your FitNep care team here. Messaging is not available yet."
  There is no message list, typing box, sending, photo upload or API call;
  the real chat is Phase C. The route uses `view_client_dashboard`, like
  Explore. Explore (`/client/explore`) is no longer a tab: its Home Quick
  Access card opens it on top of Home, with the bar and no tab selected.
  The owner confirmed on a phone that Support Chat appears in the client
  navigation.
- Home health overview (`abf3aa0`): four `StatTile` cards, BMI, Weight,
  Sleep Tracking (moon icon) and Steps Counter (walking icon), in a
  two-column grid (one column with large text), for every registered
  client whatever their package or payment status. BMI and Weight use the
  existing setup measurements (`clientHealthSnapshotProvider`) and open the
  BMI and weight page; without measurements they show "—" and "Not recorded
  yet" and do nothing when tapped. Sleep Tracking and Steps Counter always
  show "—" and "Not connected": no readings, device integration,
  permissions, Health Connect or HealthKit, or backend changes.
- Home no longer has "Your plan today" (the Nutrition card, which only
  opened My Plan) or the Meals card. My Plan (`ClientRecordsPage`, client
  only) shows a Meals link (`client_plan_meals_link`) to the existing
  Meals screen and route (`/client/meals`); the offline saved-plan view
  already had one. Plan access, payment restrictions, published-plan
  visibility and the other Home sections and tabs are unchanged.
  `TodayFocusCard` is no longer used but was kept. The owner tested and
  approved the client dashboard on a phone.

## Phase C Step 1 (Support Chat consent) summary

- `PrivacyPreferences.shareSupportChat` (`PrivacySharingCategory.supportChat`,
  field `share_support_chat`), off by default; a missing or non-boolean value
  reads as off. It is part of equality and is saved on its own: changing it
  sends no other choice. Since 2026-12-24 turning it on also sends
  `support_chat_consent_version`, the wording the client agreed to.
- Privacy preferences lists "Share Support Chat" first, with the approved
  description for each state and an explanation: assigned support staff
  can read and reply while it is on; the assigned dietitian sees only what is
  shared with them; FitNep admins do not read the chat; meal photos in the
  chat are shown to staff only when Share meal photos is also on.
- Turning it on saves directly. Turning it off asks first ("Turn off
  Support Chat sharing?"): Keep on, or tapping outside the dialog, changes
  nothing; Turn off sends one change. The withdrawal note adds that turning
  it off stops new messages and removes support staff access, while the
  chat history is kept and stays readable by the client.
- The wording (A1–A7; version 2 since 2026-12-24) is in
  `lib/support_chat/models/support_chat_text.dart`
  (`SupportChatConsentText`); tests match it exactly.
- Not part of Step 1: the chat screens, sending, meal-photo upload in chat,
  and the persistent "not an emergency service" notice. The owner approved
  that notice's wording for the chat screen, opened by tapping the
  persistent notice (no first-open popup, no device storage); it is not in
  the app yet.

## Support Chat escalation and consent version 2 (2026-12-24)

Implemented and tested automatically; not yet tested on a phone or the live
server. Full rules, errors, audit events and limitations: `docs/rbac.md`,
"Support Chat escalation to the dietitian".

- Sharing is off by default. Turning it on agrees to wording version 2. Clients
  who shared under the earlier wording see "Please review this change" with
  "I agree" in Privacy preferences, and a notice in the chat. Until they agree,
  their dietitian sees nothing and staff cannot escalate; assigned support staff
  keep their access.
- Staff ("Escalate concern") write a reason and may select up to 20 of the
  client's loaded text messages (`SupportChatEscalationForm`). The form says that
  the client is notified and can read the reason.
- The current dietitian sees only the open escalation: the reason, the selected
  messages, the client's direct replies and their own messages. No staff messages,
  photos or files. Admins see nothing.
- The dietitian opens concerns from "Escalated requests" (answer and resolve) or
  "Staff support history" (read-only, with search; in Tools on the dietitian Home).
  The first opening marks the concern "In progress" and notifies the client.
- Nobody can delete a message for everyone, in the app or through the server.
  Clients and staff can edit their own text for five minutes and use "Delete for
  me", which hides a message, meal photos included, from their own view only.
- The client is notified of every escalation and opens "Shared with your
  dietitian" in the chat to read the reason and what the dietitian can see.
- Resolving ends the dietitian's access and leaves the conversation page.
  Withdrawing consent or changing the dietitian closes the escalation. Nothing
  reopens it; staff create a new one.
- US57 (Dietitian Dashboard) must stay within this access and never show the
  whole conversation.
- Deploy the backend before the app.

## US57 Dietitian Dashboard (2026-12-25) summary

All eight stages are implemented and tested automatically. Not yet tested on a
phone or the live server, and not deployed. Privacy rules, routes and permissions:
`docs/rbac.md`, "Dietitian Dashboard (US57)".

Home (`DietitianHomePage`), from the top:

1. "You're all caught up", only when every source loaded and nothing is open.
2. Needs your attention: pending intake reviews, then support concerns.
3. Client follow-ups, earliest due first.
4. Your Tasks: plans to revise, today's consultations, meal plans to prepare.
5. Overview: waiting for staff (plans sent for review) and assigned clients.
6. Your work: finished work, for today or this month, and "Still open".
7. Tools, now with "Staff support history".

- Rows and work sections with nothing open are left out. A figure that could not
  be loaded shows "—", never 0, and then "Still open" is "—" too.
- Plans waiting for staff do not count as the dietitian's open work.
- `/dietitian/intake-reviews` lists the intakes waiting for review and opens the
  existing review page. Saving a review refreshes the list and the Home figures.
- Your work counts intake reviews, consultations, follow-ups and plans sent for
  review, in Nepal days and months. There is deliberately no percentage, because
  open work is not a share of finished work.
- The ring in Your work (`ActivityRing`) shows the sum of those four counts, and
  each segment is one count's share of it. They come from different records, so
  nothing is counted twice. "Still open" is the current figure for either period
  and is never part of the ring.
- Only follow-ups the person can complete count as overdue. The staff Home uses
  the same panel and keeps showing it when it is empty.
- The consultation agenda covers every assigned client. It used to stop at 50
  clients, and at 100 consultations for each group of ten clients.

Deployment order: Firestore indexes (wait until they are ready), backend, app.
`firestore.indexes.json` has three new indexes for the task summary, on
`audit_events`, `consultations` and `tasks`. Without them the finished work in
"Your work" fails to load; the rest of Home does not use them. With an older
backend, pending intake reviews show "—".

Known limitations:

- A follow-up assigned to a former dietitian stays open. Reassigning follow-ups
  was not part of US57.
- Client replies sent before the new backend is deployed are not marked unread.
- Home does not poll. The summary counts are read again only after pull to
  refresh or a saved intake review.

## UI/UX Phase 1 (client dashboard and navigation) summary

- `ClientTab`: Home, My Plan, Explore (`/client/explore`, permission
  `view_client_dashboard`), Consultation. Notifications and Profile left the
  bar; their routes are unchanged and show the bar with no tab selected.
- Home top bar: logo, then the bell (unread count unchanged) and a
  `ProfileAvatarButton` with the client's initials (from the profile request
  Home already makes). The client side menu, privacy icon and sign-out icon
  were removed; Profile keeps privacy preferences, appearance and sign-out,
  and Home keeps Packages and Membership. (Superseded 2026-12-18: Home has
  a Sign out icon beside the avatar again.)
- The Home "Quick access" section uses `ClientQuickAccessCarousel`: all
  four cards, always shown, in one horizontally scrolling row with
  fixed-width cards (owner correction, 2026-12-11; an earlier version hid
  unfinished categories). Since Phase A the carousel is on Home only.
  - Wellness Essentials → `/client/explore/wellness-essentials`, a "coming
    soon" page. No products, purchasing or supplement advice.
  - Workout Routine → `/client/explore/workout-routine`, locked for every
    client, explaining how to ask the care team for access, with a "View
    consultations" button.
  - Explore (Phase A, replacing Nutrition) → `/client/explore`, the
    success-stories page (`ClientExplorePage`). It shows only an empty
    state ("No success stories yet") until Phase E adds consented,
    reviewed stories. The card switches to the Explore tab.
  - Progress → the existing BMI and weight page (`/client/wellness`).
- Future work (needs owner approval, backend): workout access approval.
  Nothing in the app or backend grants or records workout access today. It
  needs a per-client access record set only by the assigned dietitian or
  authorised staff, an audit event, a client request path (Staff Support,
  Phase 4) and the routine itself (dietitian-created). Until then the card
  stays locked.
- Profile (`ProfilePage`, all roles) shows the existing sign-out icon in its
  app bar while the profile is loading or could not be loaded, because the
  client Home no longer has its own sign-out. When loaded, nothing changes.
  (Superseded 2026-12-18: Profile always shows it; see "Stage 2: account
  menu and sign-out".)
- Owner corrections (2026-12-11): when the profile cannot load, Profile
  still shows the App group (Appearance, About, Privacy Policy, Terms),
  which needs no profile data. The Home "Training" image card was removed
  (no working workout feature). "Your FitNep updates" lists only notices
  clients really receive: Diet plans, Consultations, Intake requests and
  Payments (with membership); Messages and Tasks were removed.
- Not changed: onboarding card and logic, BMI and weight tiles, consultation
  card, meals, plan access, notifications, privacy, authentication, backend.
- Not built: plan-length and weight-change tiles from the reference (they
  would add a plan and a weight-history request to every Home load), the
  support-chat bar and the AI button (later phases).

## Phase 5 scope (owner decisions, 2026-12-07)

- Approved: 5A reliability and error handling; 5B profile account hub with
  confirmed sign-out for all roles; 5C restyle of remaining screens,
  unread badges, tappable admin payment-history rows; 5D staff workspace
  with permission-aware navigation (test all four payment/audit
  combinations; staff never gain admin-only permissions). One sub-phase at
  a time, each approved before the next. 5E not started.
- Excluded unless separately approved: B1 real payment/merchant QR, B2
  account deletion, B3 production app ID / Firebase re-registration /
  release signing, B4 expired-membership rule, B5 hosting, B6 new backend
  endpoints or admin-wide data, B7 in-app password change, N1–N7 and any
  other new feature. No legal, privacy or medical wording written on the
  owner's behalf.

## US21 reusable meals and exchange lists

Owner decisions (2026-12-08): D1 dedicated permissions; D2 libraries
private to the owning dietitian (no admin access); D3 archive/restore, no
permanent delete; D4 dietitian-owned exchange lists only; D5 no automatic
nutritional equivalence (dietitians define alternatives); D6 no
client-visible alternatives (US20 client plan format unchanged; since 2027-01-01 clients
see approved alternatives, see "Food alternatives and swaps"); D7 US20
day-wise plans only; D8 save from the day-wise editor copies only meal
content; D9 meal-type filter, per-dietitian limits, audited changes.
Phases (each approved before the next): 1 backend meal library (**done,
2026-12-08**), 2 Flutter library screens (**done, 2026-12-08**), 3 insert/save
(**done, 2026-12-08**) in the day-wise editor, 4 backend exchange lists
(**done, 2026-12-09**), 5 exchange-list UI (**done, 2026-12-09**). All
five phases are reviewed and committed: backend (Phases 1 and 4) in
`0350e84`, Flutter (Phases 2, 3 and 5) in `c865185`.

### Phase 1 (backend meal library) summary

- `functions/src/meal_library.ts`: meals at
  `users/{dietitianUid}/meal_library/{mealId}` (`owner_id`, `title` ≤ 60,
  `note` ≤ 200 or null, `meal_type` early_morning / breakfast / lunch /
  snack / dinner / other, 1–50 `items` in the US20 `PlanFoodItem` shape,
  `status` active/archived, `revision`, timestamps) and a counter at
  `users/{uid}/meal_library_state/summary`. No client, plan or health fields.
- Routes (permission `manage_meal_library`, dietitian only):
  `GET /meal-library` (`status`, `meal_type` filters; returns counts and
  limits), `POST /meal-library` (`request_id`, idempotent),
  `PATCH /meal-library/:id`, `POST /meal-library/:id/archive`,
  `POST /meal-library/:id/restore` (all with `revision`). No delete route.
- Limits: 200 active and 200 archived meals per dietitian, enforced in the
  same transaction as each change.
- Missing meals and other dietitians' meals both return 404 "Saved meal not
  found." (`MealLibraryError`); only the caller's own path is ever read.
- Food names, units, nutrition and allergen tags are resolved by the server
  (catalogue or the owner's custom foods), never taken from the request.
- Meal names, notes and text quantities reject e-mail addresses and phone
  numbers (`containsContactDetails`); numeric amounts, IDs and system
  fields are not checked. The detected value is never echoed.
- Audit: `meal_library.created/updated/archived/restored`, target type
  `meal_library_item`, with revision and status only (no client ID, no
  meal content).
- `firestore.rules`: explicit deny for both new subcollections.
- Flutter: only `manage_meal_library` added to the dietitian permission map
  (parity test); no screens yet.

### Phase 2 (Flutter meal-library screens) summary

- Route `/dietitian/meal-library` (`AppRoutes.dietitianMealLibrary`),
  gated by `manage_meal_library` in `permissionForRoute`; staff, admins and
  clients get the access-denied page and never call the endpoints. Reached
  from the dietitian Home shortcut "Meal library"; no new tab.
- `MealLibraryPage`: counts and limits ("Active: x of 200"), a full-library
  message, status (Active/Archived) and meal-type filters, meal cards (name,
  type, status, food count, kcal), loading/empty/error states with Try
  again, pull to refresh, and "New meal" (hidden for archived view or a
  full library).
- `LibraryMealDetailsPage`: type and status chips, note, meal nutrition,
  foods with quantities and units (US20 `DietPlanPortions`, read only),
  edit (active only), archive and restore with confirmation dialogs.
- `LibraryMealFormPage`: name (≤ 60), meal type, note (≤ 200), foods via
  the US20 food picker and amount dialog (no scheduling), privacy hint,
  required-name and at-least-one-food checks; backend errors (contact
  details, revision conflicts, limits) shown through
  `friendlyErrorMessage`. New meals send one `request_id` per form, so a
  retried save never creates a duplicate; edits send the meal's `revision`.
- Data layer: `LibraryMeal`/`LibraryMealDraft`/`LibraryMealList`,
  `MealLibraryRepository`, `mealLibraryProvider` (autoDispose family on
  status and type). Status tone `libraryMealStatusTone` (active = success,
  archived = neutral).
- No US20 plan editor, workflow, allergy, versioning or client-screen code
  changed; shared US20 widgets are reused as they are.

### Phase 3 (day-wise editor insert/save) summary

- Only in day-wise plans (`DietPlanDaysEditor`), only when the account has
  `manage_meal_library`. Legacy flat-format plans, and a new plan switched to
  "Flat food list", show neither action.
- "Insert saved meal" opens `SavedMealPicker` (active meals, search by meal
  or food name, meal-type chips, loading/empty/error states). The chosen
  meal is copied (`LibraryMeal.toPlanMeal`): name, note, foods, quantities,
  units and nutrition; foods the plan already holds show the plan's own
  details, as the server keeps them on save; a food the plan measures in
  another unit is refused with an explanation. The copy goes after the
  selected meal (or replaces an empty meal) and is edited like any other
  meal; the library is never written. Allergen and nutrition checks run on
  plan save exactly as before (the server re-resolves every food).
- "Save meal to library" copies the selected meal's name, note, guessed
  type and food IDs with quantities (`LibraryMealDraft.fromPlanMeal`; no
  slots, refresh flags, plan, client or health data), checks the active
  library first (full library → message; identical name and foods →
  "Already in your library" confirmation), then opens the library form with
  a review hint ("remove anything about this client"). One `request_id` per
  form prevents double saves. Success and errors show under the editor.
- Plan payload, validation, versioning, saving and approval are unchanged.

### Phase 4 (backend exchange lists) summary

Owner decisions E1–E8 (2026-12-09): limits 100 active / 100 archived, 2–30
alternatives, name ≤ 60, required description ≤ 300; permission
`manage_exchange_lists` (active dietitian accounts only); no per-food notes;
each food once per list; optional `food_group` filter label; numeric amount
≤ 10,000; Phase 1 helpers reused by export only; 404 for missing and
foreign lists, 400 for validation, conflicts and limits.

- `functions/src/exchange_lists.ts`: lists at
  `users/{dietitianUid}/exchange_lists/{listId}` (`owner_id`, `name`,
  `description`, `food_group` or null, `items`, `status`, `revision`,
  `request_fingerprint`, timestamps) and a counter at
  `users/{uid}/exchange_list_state/summary`.
- Items use the US20 `PlanFoodItem` shape without `slot`; `name`, `unit`,
  `nutrition` and `allergen_tags` are always resolved by the server
  (catalogue or the caller's own custom foods via `customFoodsForPlan`).
  Sent food details, slots, refresh flags, notes and unknown keys (client,
  plan or equivalence fields) → 400.
- Routes: `GET /exchange-lists` (`status`, `food_group`; counts and
  limits), `POST /exchange-lists` (`request_id`, idempotent),
  `PATCH /exchange-lists/:id`, `POST /exchange-lists/:id/archive|restore`
  (all with `revision`; lost-response replay is a no-op). No delete route.
- Contact-detail check (Phase 1 `containsContactDetails`) on name,
  description and text quantities; the detected value is never echoed.
- No totals, ratios, equivalence or substitution logic anywhere; the
  public list returns only the stored choices.
- Audit `exchange_list.created/updated/archived/restored`, target type
  `exchange_list`, revision and status only. `firestore.rules` denies both
  new subcollections.
- `meal_library.ts`: `isRecord`, `parseRevision`, `parseRequestId`,
  `readSummary`, `requireDietitian` and the `Summary` type are now exported;
  nothing else changed. Flutter: `manage_exchange_lists` added to the
  dietitian permission map (parity test); no screens.

### Phase 5 (exchange-list UI and manual swap) summary

Owner decisions F1–F8: separate route plus a Home shortcut; no nutrition
on exchange-list screens or alternatives (no totals, comparisons or
equivalence); one swap button per meal; only active lists containing the
chosen food; the list portion is pre-filled and editable; one-step Undo
until the next editor change; optional food group with "No group";
replacement in the same position. No backend change.

- Data: `lib/nutrition/models/exchange_list.dart` (`ExchangeList`,
  `ExchangeAlternative.toPlanFood`, `ExchangeUnitConflict`,
  `ExchangeListDraft`, `ExchangeListCollection`),
  `lib/nutrition/data/exchange_list_repository.dart`,
  `lib/nutrition/providers/exchange_lists.dart`
  (`exchangeListsProvider`), `exchangeListStatusTone`.
- Screens (`lib/nutrition/screens/`): `ExchangeListsPage` at
  `/dietitian/exchange-lists` (gate `manage_exchange_lists`, Home shortcut
  `dietitian_home_exchange_lists_shortcut`), `ExchangeListDetailsPage`
  (archive/restore with confirmation), `ExchangeListFormPage` (non-lazy,
  one `request_id` per form). `ExchangeFoodRow` shows name, portion,
  "Custom" and allergens only.
- Shared US20 picker: `FoodCataloguePicker.hideNutrition` (owner-approved,
  default false, so every US20 screen is unchanged); the exchange-list form
  turns it on, which shows "Measured in <unit>" instead of calories and
  macros. Custom-food handling is unchanged and shared.
- Swap (`lib/nutrition/widgets/exchange_substitution.dart`):
  `DietPlanDaysEditor.onSwapFood` (button `plan_exchange_swap`), passed by
  `DietPlanEditor` only for day-wise plans and `manage_exchange_lists`.
  Steps: food in the meal → a different food from an active list holding
  it → editable portion → review (`plan_exchange_review`, Replace
  `plan_exchange_confirm`). Nothing changes before Replace; the lists are
  only read. A unit clash with the plan is refused. Undo
  (`plan_exchange_undo`) restores the original food object exactly and is
  refused, with a message, once the plan content has changed. Existing
  meal/day nutrition totals, validation, allergy warnings, saving,
  versioning and approval are unchanged.

### Phase 1 known limitations

- Names of people in free text cannot be detected; Phase 2/3 screens will
  show a hint. Spelled-out numbers are not detected.
- Notes allow line breaks (plan meal notes can contain them).
- The list is not paged (at most 400 meals per dietitian).

## Staff plan review and publishing (US32, revised)

Owner decisions (2026-12-10), replacing US32's separate publishing step:

1. Any staff member on the client's care team reviews a submitted plan and
   decides alone: approve and publish, or return with a required note. There
   is no separate approval stage and no admin step.
2. Plans already Approved under the earlier workflow can be published by
   assigned staff.
3. A submission is refused if the care team has no active staff member.
4. Changing a client's dietitian still clears the care team (unchanged).
5. Publishing stays blocked until payment, intake and consultation are
   complete; the plan stays Submitted.

Kept from US32: the publication date is the start date, with no manual start
date, and clients see all their published plans.

### Backend

- `transitions` in `functions/src/diet_plan_workflow.ts`, for both plan
  layouts: `submit` (dietitian, from draft), `return` (staff, from submitted)
  and `publish` (staff, from submitted or approved). `approve` is refused
  (400). Admins, dietitians, clients and unassigned staff cannot publish or
  return. Assignment, consent, status and version checks still apply.
- Publishing a submitted plan records `plan.approved` and `plan.published`.
  The server sets `published_at`; its Nepal calendar date is Day 1. A new
  version replaces the visible one only when it is published.
- `return_reason` (up to 500 characters) stays on the working plan through
  edits and resubmission until publication or a newer return.
- Notifications: each submission or resubmission of either layout notifies
  the active staff on the care team once, never admins. A return notifies the
  assigned dietitian without the note's text.
- `GET /diet-plans/:id` includes `client_id` for assigned staff only
  (owner-approved, read-only).

### App

- `ClientRecordsPage`: on a submitted plan, staff see "Return for changes" and
  "Approve and publish"; on an approved one, "Publish plan". Publishing opens
  a confirmation (`publish_plan_dialog`) with the plan name, version, client
  visibility and Day 1. Cancel sends nothing, and repeated presses send one
  request. Admins have no plan actions; "View diet plans" is read-only and
  works only when the admin is on the care team.
- The plan details page has "Review this plan" (`review_plan_button`) for
  staff. It opens `/care/clients/:id/records?review_plan=<planId>`, which shows
  only that plan. Missing, outdated and inaccessible plans show a message.
- `PlanChangesRequested` shows the note read-only in all three plan editors.
- Staff see the food warnings a dietitian accepted in 15-day plans, with the
  reasons, on the review and details pages. The app had shown them only to
  admins and dietitians; the backend already sent them to assigned staff.
- Plan reviews (from the development sync): staff with `review_plans` get a
  queue of submitted plans for their assigned clients
  (`/care/plan-reviews`, `GET /admin/plan-reviews`). Its review page offers
  the same two decisions and lists accepted warnings for every plan layout.

### Staff plan review known limitations

- Accepted warnings in day-wise plans appear only on the Plan reviews page,
  not on the client's records or the plan details page. Staff without
  `review_plans` can decide from the records page without seeing them.
- The warnings in a 15-day plan are inside the schedule: reviewers open
  "15-day meal schedule" and then the day. There is no summary above the
  action buttons.
- Changing the dietitian clears the staff too, so a plan already under review
  waits until an admin adds staff again.
- Day-wise plans submitted before this change sent no notification. Staff open
  them from the client's records.
- Notes erased by edits before this change cannot be recovered.
- The new app and backend must be released together: the earlier app's
  "Approve plan" and admin "Publish plan" buttons are refused.
- For catalogue plans, publishing creates the next version number, so the
  client sees a higher number than the dialog. Day-wise plans keep theirs.
- "Today" in the dialog means the Nepal date.
- Offline, the client has only the newest published plan; daily meals always
  follow the most recently published one.
- Not yet tested on a device.

## Diet Plan Builder, account menu and back navigation (2026-12-18) summary

Owner-approved three-stage UI/UX work. The backend changes are
limited to the new shared template library.

### Stage 1: one Diet Plan Builder

- Records page: one "New diet plan" button (`records_new_diet_plan`)
  replaces "Create new plan" and "New 15-day plan". It asks "Create new
  plan" (blank) or "Use shared template", then opens `DietPlanBuilderPage`
  for that client. Both save a draft through the existing `_savePlan` with
  one `request_id` per new plan (a retried save never makes two plans), and
  then follow the unchanged submit, staff approve-and-publish / return,
  versions and restore workflow.
- Duration: 15 days by default; 7, 30 or custom (1–60, the backend limit).
  Shortening asks before removing days that have content. Blank days start
  with Early Morning, Breakfast, Lunch, Snack and Dinner.
- Meals: add from categories or a custom name, rename, remove, reorder;
  several catalogue, custom or manual foods per meal with amount and unit;
  meal time and preparation notes. Tools: duplicate a day, copy chosen meals to
  other days (fill empty same-name meals or replace the day), replace one
  meal (blank or a saved meal). The meal library and exchange-list swap
  work as before. Preview flags meals without foods.
- Layouts stay as stored: catalogue day plans open the builder; structured
  15-day plans open `DietPlanEditorPage`; flat `food_items` plans open
  `DietPlanEditor`. New plans are always catalogue day plans.
- Stage 1 first removed `new_fifteen_day_plan_page.dart` and
  `diet_plan_creation.dart`. The development sync kept development's version
  of both, as the "Previous Plans" page; since Fix 2 it starts new plans in
  the builder. See "Development sync and allergy fixes".

### Shared template library (backend approved by the owner)

- `functions/src/plan_templates.ts`: collection `plan_templates/{id}`,
  per-owner counter `users/{uid}/plan_template_state/summary`; permission
  `manage_plan_templates` (dietitian only, mirrored in
  `role_permissions.dart`); routes `GET/POST /plan-templates`,
  `GET/PATCH /plan-templates/:id`, `POST /plan-templates/:id/duplicate`,
  `POST /plan-templates/:id/delete`. Errors 403 (not the owner) and 404
  ("Template not found.").
- Ownership is checked on the server inside each transaction. `owner_id`
  comes from the signed-in account, is never returned (responses carry
  `is_owner` and `owner_name`) and cannot be set or changed by any request.
  There is no transfer route. An inactive creator's templates stay readable
  and usable.
- Content uses the day-wise plan parser; catalogue foods only (custom foods
  belong to one dietitian), no e-mail addresses or phone numbers; limits
  100 templates per owner, title 120, description 2000. Request-ID
  idempotency on create and duplicate; revision checks on edit and delete.
- Audit `plan_template.created|updated|duplicated|deleted`, target type
  `plan_template`, identifiers only.
- Independence: applying a template copies its days into a new client
  draft with no link back. Editing or deleting the template leaves client
  plans unchanged (emulator-tested).
- Flutter: `PlanTemplate*` models, `PlanTemplateRepository`,
  `planTemplatesProvider`; `PlanTemplatesPage` (`/dietitian/plan-templates`,
  All / Mine, Home shortcut) and `PlanTemplateDetailsPage` (Duplicate for
  everyone; Edit and Delete for the owner only).

### Stage 2: account menu and sign-out

- Cause of the glitch: the avatar went straight to Profile, and Profile
  showed its app-bar Sign out only while the profile had not loaded
  (`if (current == null)`). Sign-out appeared and then disappeared as the
  profile loaded, and each reload repeated it.
- Fix: `ProfileAvatarButton` is a `MenuAnchor` whose `MenuController`
  lives in widget state. It opens on tap, stays open, closes on a second
  tap or a tap outside, and survives app-bar rebuilds (such as a new unread
  count). It offers Profile only since 2026-12-20; Sign out is the separate
  button beside the avatar. `ProfilePage` always
  shows Sign out in its app bar. It also starts from the cached profile and
  doesn't overwrite fields the person is editing when the profile reloads.
  This applies to all roles, because the client Home and
  `RoleDashboardAppBar` share the button.

### Stage 3: back navigation

- `TopBackButton` is the last app-bar action on 55 app bars (49 files),
  with `automaticallyImplyLeading: false`. It appears only when the route
  can be dismissed, shows a close button for full-screen dialogs, and pops
  with `Navigator.maybePop`, so unsaved-changes guards (`PopScope`) still
  run. Tabs use `context.go`, which replaces the page, so main tabs never
  show it. Pushed pages return to the page they came from.
- Since 2026-12-20 About, Our dietitians and the sign-in pages, which have
  no app bar, also show the arrow at the top right (`PublicPageBackButton`)
  instead of a "Back" text button at the left.
- Unchanged on purpose: forms with their own leading Close that is
  disabled while saving (saved meal, exchange list), the intake journey's
  own back control, and the "Privacy check" gate, which has no back button.

### Verification (2026-12-18)

- `flutter analyze --no-pub`: no issues. `dart format`: clean except two
  untouched committed files (`test/shared/app_startup_test.dart`,
  `test/authentication/password_recovery_pages_test.dart`).
- Flutter: 871 tests pass in 91 files (the two known hanging files
  excluded), including new builder, template, account-menu and back-button
  tests and the nine updated tests.
- Backend: `npm --prefix functions test` 310 pass. Emulator suite on
  isolated ports (Auth 9098, Firestore 18090, Functions 5011): 345 pass,
  2 skipped by design; `test:rbac:emulator` 113 pass.

## Development sync and allergy fixes (2026-12-18 to 2026-12-19) summary

`origin/development` (`77fb75c`) was combined with the builder,
template, navigation and staff work, then audited. Fixes 1–3 below followed.
All of it is in `cac5dd2`, `65c41d1` and `04c8dfb`.

### Allergy and dietary-restriction workflow

- The sync replaced the outright refusal of allergy conflicts in day-wise
  plans. The server (`diet_plan_workflow.ts`) now accepts a conflict only
  with a written reason (up to 500 characters) and checks allergies and
  dietary restrictions. Drafts may hold open conflicts; submit and publish
  are blocked until each is removed or acknowledged. The app's warnings are
  a guide; the server decides.
- Conflict IDs are `allergy:<key>`, `restriction:avoid:<key>`,
  `restriction:vegetarian` and `restriction:vegan`. Allergies reported in
  English, Nepali or common romanised words match the same foods: reported
  "दूध" or "dudh" with a food tagged `milk` gives `allergy:milk`. The key
  comes from the food's tag or typed word, so reported "milk" with a manual
  "दूध चिया" gives `allergy:दूध`. `allergy:reported` is the fallback when
  typed text matches what the client wrote but no specific ID was found.
- Foods and their checks:

| Food | Checked by |
|---|---|
| Catalogue | Allergen tags and any preparation note. Current catalogue tags first; saved tags only when the catalogue no longer lists the food |
| Custom | Its own stored allergen tags and any preparation note |
| Manual (typed by the dietitian) | Entered name, preparation note and entered tags; never catalogue tags |

- In the builder a conflict shows on the food with "Acknowledge", which
  requires a reason. Reasons are sent as `food_acknowledgements`, kept in
  later versions while the conflict remains, listed for staff on the Plan
  reviews page and never sent to clients.

### Fixes 1–3

1. Conflict IDs: the builder and `DietPlanEditor` now produce the server's
   IDs for Nepali and romanised names. Before, some conflicts could not be
   acknowledged in the app and blocked submission. Both test suites read
   `functions/test/fixtures/allergy_conflict_ids.json`.
2. Previous Plans: "Continue to editor" asks "Create new plan" or "Use
   shared template" (template option only with `manage_plan_templates`, which
   dietitians have), then opens the full-screen builder for the selected
   client, checked against that client's intake. It starts a new draft and
   never opens an existing plan. Closing returns to Previous Plans without
   saving; a successful save opens the client's records page. Existing plans
   are edited with "Edit plan" on the records page.
3. Catalogue allergen tags: the builder loads the catalogue once and uses
   the current tags for the exact food ID, even when the plan has saved tags,
   as the server does (corrected 2026-12-19; it first did this only for foods
   without saved tags). Saved tags are used when the catalogue no longer lists
   the food. If the catalogue cannot be loaded, or an unlisted food has no
   saved tags, a notice says allergy warnings may be incomplete and names up
   to three foods; a failed load offers Try again. No tags are invented.
   The editor for older flat plans (`DietPlanEditor`) follows the same order
   and shows the same kind of notice (2026-12-19).

### Fix 5: one acknowledgement for every use of a food (2026-12-19)

- The server already matched reasons by food ID and conflict ID and stored
  them on every use with that conflict. The builder kept the reason only on
  the row where it was written.
- The day-wise editor now shows the reason on every use with the same food ID
  and the same current conflict, across meals and days. The dialog says how
  many places a reason covers. Other food IDs with the same name, and other
  conflicts on the same food, still need their own reason.
- Removing one use keeps the reason on the others. If every use is removed
  before saving and the food is added again, the builder asks again. No
  backend change.
- Fix 7: flat plans in `DietPlanEditor` now behave the same way.
- Fix 8 (backend): a save that sends the foods (`days` or `food_items`) keeps
  only the reasons sent with them; omitted reasons are no longer restored from
  the last save. A food removed everywhere and added back therefore needs a
  new reason before submission. Both editors already send every reason they
  hold. Submit, publish and title-only saves keep the saved reasons.
- Fix 9 (app): the editor for the earliest plans (`_DietPlanEditor`) clears a
  food's acknowledgement with its last use, also through "Remove meal", and
  blocks saving until a re-added food has a new reason.

### Acknowledgement consolidation (2026-12-19)

- The day-wise editor and flat plans use one set of rules, `PlanFoodReasons`
  (`lib/nutrition/models/plan_food_reasons.dart`). Reasons are shared or removed
  only once a food's checks are confirmed: the intake has loaded and the food's
  allergen tags are known. While checks load or have failed, saved reasons stay
  on their own rows and are still sent.
- When a conflict ends (changed intake, changed tags or an edited food), its
  reason is removed; if the conflict returns, a new reason is needed. The
  server drops such reasons on every save too.
- A food added or swapped in through a picker no longer brings copied reasons;
  it receives those of other confirmed uses.
- Sharing no longer runs during a widget build, and does not cancel Undo swap.
- The acknowledgement dialog says "covers all N places" only when every use is
  confirmed. Otherwise it says how many places are covered for now and how many
  still wait for their checks.
- Earliest plans (`_DietPlanEditor`): an acknowledgement is cleared when the
  server's food list no longer reports its conflict. A refused save now keeps
  the editor open with its edits and written reasons; before, it closed.
- No backend or API change; regression tests were added.

### Known limitations

- If a client's allergy is removed and reported again with no plan opened,
  saved or submitted in between, neither the app nor the server can tell, and
  the saved reason still counts.
- If different reasons are written for the same food and conflict while checks
  are unconfirmed, the first one in plan order is saved for every use.

- The server cannot tell a newly written reason from an old one that a client
  sends again. For the earliest plan layout (`food_ids` / `meal_days`) only the
  app asks for a new reason after a food is removed everywhere and added back;
  the server still reuses the saved acknowledgement.
- App versions from before 2026-12-16 send no reasons for day-wise or flat
  plans, so saving a draft there drops them; submission is then refused.
- Stored structured 15-day plans (`DietPlanEditorPage`) still use
  English-only matching in the app; the server also applies Nepali and
  romanised names to them.
- Dietary restrictions written in Nepali are not recognised by the app or
  the server.
- Dart has no Unicode NFKC normalization, so rare character forms can give a
  different ID.
- Closing the builder discards unsaved changes without asking.

### Verification (2026-12-19)

- `flutter analyze` clean; 1144 Flutter tests pass (the two known hanging
  files excluded). Backend: 333 unit tests pass. Emulator suite with
  triggers on isolated ports: 388 pass, 2 skipped by design.
- Not recorded as tested on a phone.

## US41 progress charts (2026-12-18) summary

User story: as a client, I want to see charts of my weight and meal
adherence so I can understand my progress. Tasks 1–6 approved and tested by
the owner on an Android phone; completed.

Where:
- Client: `/client/wellness` (`ClientWellnessPage`): the weight chart, then
  "Meal plan adherence" (`MealAdherenceSection`).
- Assigned staff and dietitian: a read-only "Progress" section
  (`ClientProgressSection`) on the full `ClientRecordsPage`
  (`/care/clients/:id/records`), not on the plans-only page. Admins and
  clients never get it, and it sends no request for them.

Weight chart (`lib/client/models/weight_progress.dart`, `TrendLineChart`):
- Periods 7 days, 30 days and All time; a period of N days is today and the
  N − 1 Nepal calendar days before it. Changing the period never reloads.
- Weights come only from submitted intake versions
  (`GET /clients/:id/weight-history`). The undated setup weight is left out,
  as are weights outside 1–500 kg and weights dated after today (Nepal).
- One point per Nepal calendar day: the latest valid weight that day.
- A trend needs weights on at least two different days in the period;
  otherwise a message, with "Show all time" when All time has enough.
- No new way to enter weight: intake-based weight updates are unchanged.

Meal adherence (`GET /clients/:id/meal-adherence?from=&to=`,
`functions/src/meal_adherence.ts`):
- Per Nepal day, counted against the published plan version in force that
  day: `planned`, `logged`, `skipped`, `not_recorded`, `upcoming`,
  `adherence_percent`, `has_plan`, `in_progress`. Counts only: no meal names,
  foods or plan content.
- `adherence_percent` = round(logged / (logged + skipped + not_recorded) ×
  100); `null` when that sum is 0 or there is no plan (never shown as 0%).
  Skipped counts as not followed. The app shows the server's value and never
  calculates it.
- Today is `in_progress` and labelled "So far today". A meal is due at its
  scheduled Nepal time; until then it is `upcoming`, shown apart from not
  recorded and not counted. Logged or skipped meals count at once. A meal
  without a valid time stays upcoming all day unless recorded. Past days
  have no upcoming meals.
- `from`/`to` are Nepal dates, `from` ≤ `to`, `to` not after today, at most
  90 days (else 400). The app asks for the last 7 days. `Cache-Control:
  no-store`, also on refusals.

Access (server-authorized; the app only decides where the section appears):
- Both endpoints use `readHealth` (`audited_health_reads.ts`), category
  `meal-adherence` or `weight-history`, governed by `shareNutritionRecords`.
- The client always reads their own progress, whatever the sharing
  setting, while their account is active.
- Assigned staff and the currently assigned dietitian read only with Share
  nutrition records on, the client's current privacy acceptance and a
  current assignment, from an active account. Removed, replaced or never
  assigned members are refused. `share_support_chat` is not consent here.
- Admins are refused both endpoints, even on the care team
  (`careTeamOnlyHealthCategories`). Their other permissions are unchanged.
- Each read is audited (`health.read`, identifiers only); refusals write
  `access.denied`. Deactivated accounts are refused by the sign-in check and
  audited in `audit_logs`. No audit record contains weights or meal content.
- Staff and dietitian progress is read-only: no edit, save or record action.

Known limitations:
- A due meal has no grace period.
- If a plan with a different ID is published mid-day, that day counts only
  the new plan's meal log.
- Admins on a care team can still read intake versions, which include the
  weight (owner's decision).
- The adherence card covers the last 7 days by day; there is no weekly view
  or longer range.
- Data loads once per page visit; pull to refresh (client) or Refresh
  (records page) reloads it. A phone dated ahead of the server's Nepal date
  gets the error card (400).

Verification (2026-12-18): `flutter analyze` clean; 838 Flutter tests pass
in all files but `authentication_flow_test` and `saved_plan_startup_test`
(known hangs). Backend: 301 unit tests, 113 RBAC emulator tests (three for
US41: adherence counting, adherence access, weight-history access and audit)
and 110 other emulator tests pass. `dart format` and `git diff --check`
clean.

## Staff S1 (staff dashboard redesign, 2026-12-16) summary

Frontend only; no backend, permission or Firebase change. Supersedes the
Phase 5D navigation and Home below. Not yet tested on a device.

- Tabs, exactly: Home, Clients, Plans, Chat, Shifts. Bell (unread count)
  and avatar on Home open Notifications and the account menu (Profile);
  Appearance is in Profile; the side menu is gone from the staff Home.
  Since the 2026-12-18 development sync a Sign out icon sits beside the
  avatar.
- Home: greeting, three horizontally scrolling cards, Tools (Meal photos,
  and Plan reviews / Audit logs when granted). No payment links for staff;
  an existing `verify_payments` grant still passes the route gate.
- Plans: assigned clients, each opening the existing `ClientRecordsPage`
  (`plansOnly`) with every plan status shown, plus Plan reviews when
  granted. Opening a client's plans is one audited read of that client.
- Chat: assigned clients, then the conversation through the B4/B5 API:
  history, older messages, reply, shared meal photos.
- Meal photos: assigned clients, then the existing photo history and
  preview. Not limited to shifts, because no shift data exists.
- Shifts: working hours, upcoming, and history sections, all "not
  available yet".

Missing from the backend (each needs the owner's approval):
- Total clients and Published plans for staff. `GET /clients/assigned` is
  paged and excluded from Home; plans are readable only per client with an
  audited read each. `GET /dietitian/dashboard-summary` is dietitian only.
- Shifts, working hours and attendance: no collection, route, model or
  admin screen that assigns them.
- A staff inbox, unread chat counts and chat notifications (B6/B7).
- Escalating a message to the dietitian (Phase D). Built since; see "Support
  Chat escalation and consent version 2".

### Staff S1 audit and client Support Chat (2026-12-16)

- Support Chat is two-way: `ClientSupportChatPage` replaced the placeholder
  and shares `SupportChatThreadView` with the staff chat. The client sees the
  approved locked screen (B1) until their first plan is published, their
  history with C1 in place of the message box while Share Support Chat is
  off, and the emergency notice (D1; D2 on tap). Staff see C3 when refused.
  C2 is not used: the chat photo button opens Meals, which already explains
  Share meal photos. No polling, unread counts or notifications.
- Fixed in the app: the "clients cannot open Support Chat" notice sat below
  the newest message and is gone; overlapping requests could hide a sent
  message or leave a gap in the history; staff messages and photo lists could
  stay on screen after access ended while the app was in the background;
  message length was counted in visible characters, not code points as the
  server counts; meal photos were listed in record-ID order.
- Backend authorization was audited and not changed. Added one emulator test
  for meal-photo paging, URL variants and never-assigned staff.
- Photo contention (fixed 2026-12-16): photos and texts sent together compete
  for the client's one conversation document. When Firestore's five attempts
  ran out (`ABORTED`), the direct photo save answered 500; it and the
  Cloudinary reservation now answer 503 (`unavailableOnContention`,
  `firestore_private_records_store.ts`). Nothing is saved in that case, and
  scheduled uploads can be sent again with the same upload ID.
- Still open: the server pages meal photos by record ID, not time (a change
  needs owner approval); everything under "Missing from the backend" above.

## Phase 5D (staff workspace) summary

- `StaffTab`, `StaffTabScaffold` and `StaffBottomNavigation` in
  `lib/staff/widgets/staff_bottom_navigation.dart`, built on
  `FitTabBar`. Tabs: Home `/staff/home`, Clients `/care/clients`, Payments
  `/admin/package-approvals` (only when `AuthorizationService` grants
  `verify_payments`), Notifications `/notifications`, Profile
  `/account/profile`. The selected tab is matched by destination, so it
  stays right when Payments appears or disappears. Notifications shows
  the unread badge from `unreadNotificationCountProvider`.
- `StaffHomePage` (`lib/staff/screens/staff_home_page.dart`):
  "Staff dashboard" title, greeting, unread-notifications tile, pending
  payments tile only with payment permission (the unpaged
  `paymentReviewQueueProvider(pending)`, summarised with
  `summarizePendingPayments`), shortcuts from `menusForRole`, the existing
  drawer and confirmed sign-out, Home reselect scrolls to the top. It never
  loads `clients/assigned` (paged, so no count) or audit records.
- The router adds the staff scaffold for the staff role only;
  `RouteAccessGate` stays outside it, so a page whose permission is
  removed shows "Access denied" without the bar. The forced
  password-change route stays outside every scaffold. No backend,
  permission or Firebase changes.

## Phase 5D known limitations

- **Fixed:** at 320 px with 2× text the Profile hub's "Payment
  verification" / "Audit log access" rows overflowed when the chip read
  "Not allowed" (pre-existing since 5B). The fix is in
  `lib/account/screens/profile_page.dart` (owner-approved
  separately); the two Phase 5D layout tests now pass.
- The app has no toggle for `audit_read` (the backend accepts it); audit
  combinations are covered by widget tests, not by an in-app switch.
- Home and the Payments tab each request the pending payment list when
  opened (the provider is released when the page closes).
- Not yet tested by the owner on a device.

## Phase 5C (remaining screens and status badges) summary

- Owner decisions D1–D6 (2026-12-08): unread badges on the client,
  dietitian and admin Notifications tabs; backend source marker so only
  real payment records open from admin payment history; confirmed
  sign-out on the admin Clients tab (shortcuts kept); status colour rules
  (inactive account danger, switched-off package neutral, draft plan
  neutral, role chips brand); staff dashboard left for 5D; sentence-case
  wording.
- Shared: `lib/shared/widgets/status_badges.dart` (one tone per status),
  `FitTabBar` badge support, client bar rebuilt on `FitTabBar`,
  `ConsultationStatusChip` on `StatusChip`, `EmptyStateWidget` /
  `LoadingMessage` delegate to the `Fit*` states, `IntakePriorityCard`
  uses `FitTone` (allergy and condition titles now pass AA; before:
  2.6:1 and 3.7:1).
- Restyled: notifications list, tile, destination, version history and
  comparison; My Plan states, friendly errors and readable record dates;
  intake history; privacy preferences; consultation details loading;
  admin client list, client profile, package history and management;
  assigned-clients, staff-account, user and account-header chips.
- Fixed while testing: the notifications "mark all as read" bar and the
  privacy page's Privacy Policy action overflowed at 320 px with 2× text.
- Backend (approved): `mergePaymentHistory` adds `source: "payment"` to
  real payment receipts in `GET /admin/clients/:id`; nothing else changed.

## Phase 5C known limitations

- Staff tab bar and badge were added in Phase 5D.
- The unread badge reflects the list loaded at sign-in or the last refresh;
  with no polling, new notifications appear after a pull-to-refresh or
  opening Notifications.
- The client Home app bar keeps its own bell badge, so clients see the
  count in two places.
- Older client-profile payment entries (no `source`) stay display-only by
  design.
- Not yet tested by the owner on a device.

## Phase 5B (profile and account hub) summary

- Owner decisions: P1 every sign-out lands on the login page; P2 no
  password-reset row (password work waits for B7); P3 only the existing
  About, Privacy Policy and Terms pages, no support contacts or new legal
  text; P4 `ownProfileProvider` so dietitian and admin greetings update
  after a name change; P5 personal details stay inline on the hub.
- `/account/profile` is now a hub for all four roles: header (initials,
  name, email, role chip, member since), Personal details (same fields,
  validation, guardian consent and save payload as before, plus instant
  checks for contact email and phone using the server's rules, a date
  picker, and Save enabled only when something changed), client-only
  Health and Membership and privacy groups, Account and security (status,
  sign-in method, and for staff read-only payment-verification and
  audit-log rows), App (appearance, About, Privacy Policy, Terms) and a
  Sign out button.
- Sign out (hub and Home drawer) asks for confirmation, then uses the
  existing sign-out (server session ended, offline fallback kept) and
  opens the login page. The drawer item is now labelled "Sign out".
- `ownProfileProvider` loads `profile/me` at most once per signed-in
  account for the Home greetings; the hub refreshes it when opened and
  replaces it after a save. Returning Home sends no extra requests.
- No backend, Firebase, API, permission or route changes.

## Phase 5B known limitations

- Password change, account deletion, notification settings, profile
  photos and support contacts are excluded (B7, B2 and owner content).
- The client membership row shows the same summary as Home (from the
  shared membership controller); full details stay on the Membership page.
- Clients can still edit their name and date of birth in both the hub and
  Health information (both save to the same record).
- Staff got the Profile tab bar in Phase 5D.
- Not yet tested by the owner on a device.

## Phase 5A (reliability) summary

- Reads (`GET`/`HEAD`) retry at most twice (after 0.4 s and 1.6 s), only on
  connection failures or 502/503/504; worst case about 3 × 15 s timeouts
  plus 2 s. Writes are never retried automatically, so payment proofs,
  submissions and saves cannot be duplicated by the app (existing busy
  flags and backend dedupe also remain).
- `friendlyErrorMessage` replaces 32 raw `toString()` error displays in 20
  screens and controllers. App failures keep their wording; technical text
  (for example "DioException …", "Instance of …") becomes "FitNEP could not
  … Please try again."
- Shared `FitLoadingState`, `FitEmptyState` and `FitErrorState` (with a Try
  again button); used by the audit log and users-and-roles pages. Other
  error screens already had Try again and were left as they were.
- One connection banner when FitNEP cannot be reached, with Try again (a
  health check capped at 20 s) and Dismiss; it clears itself when a
  request succeeds. Failed retry attempts that later recover do not show
  it.
- The startup screen explains after 8 s that the server may be waking up.
- Every icon button has a tooltip (fixed the client-list search close
  button).
- No backend, Firebase, API, auth, permission or payment changes.

## Phase 5A known limitations

- After the banner's Try again succeeds, each screen still needs its own
  Try again (or navigation) to reload; the banner does not refetch data.
- Dismissing the banner hides it until the connection recovers and fails
  again.
- Not yet tested by the owner on a device.

## Phase 4 (admin) summary

- Owner decisions: D1 only complete counts on the dashboard (pending
  payments, packages on sale; no client totals because the client list is
  paged); D2 five admin tabs; D3 no cross-client "plans awaiting review"
  list (it would need a new backend endpoint); D4 restyle
  `client_profile_page.dart` section by section.
- Five admin tabs (`AdminTab` in
  `lib/admin/widgets/admin_bottom_navigation.dart`): Home
  `/admin/home`, Clients `/admin/clients`, Payments
  `/admin/package-approvals`, Notifications `/notifications`, Profile
  `/account/profile`. The router adds `AdminTabScaffold` for the admin role
  only; staff (including staff who can verify payments) keep their pages
  and `RoleHomePage`. Users and roles, staff accounts, packages and the
  audit log stay in the drawer and dashboard shortcuts.
- Admin home (`AdminHomePage`) uses `GET /admin/payments?status=pending`
  (unpaged) and the active package catalogue only. Shortcuts are filtered
  by `menusForRole`.
- Restyled only: client list cards, client profile sections, users and
  roles, staff accounts and history, audit log, payment review and
  details, package management, history and forms, and the shared admin
  widgets (status and package pills, payment history, audit tile,
  deactivation dialog, filter sheet). Actions, dialogs, validation and
  wording are unchanged.

## Phase 4 known limitations

- No cross-client queue of plans awaiting review (D3). Admins on the care
  team read plans from the client profile; assigned staff review them.
- No admin-wide consultation agenda (no backend endpoint); consultations
  are managed on each client profile.
- The client list header still shows "x of y clients" from the existing
  client loader (pre-existing behaviour, unchanged).
- Staff accounts and package management pages were not added to the
  320 px / 2× text layout test (they need extra repository fakes).

## Phase 3 (dietitian) summary

- Five dietitian tabs (`DietitianTab` in
  `lib/dietitian/widgets/dietitian_bottom_navigation.dart`): Home
  `/dietitian/home`, Clients `/dietitian/assigned-clients`, Agenda
  `/dietitian/consultations`, Notifications `/notifications`, Profile
  `/account/profile`. The bar appears only for the dietitian role; staff
  and admin pages are unchanged. (Since D1, 2026-12-13: four tabs, with
  Notifications on the Home bell; see "Dietitian D1".)
- Home (`DietitianHomePage`) uses only `GET dietitian/consultations`:
  consultations today, this week (Sunday–Saturday, Nepal time), today's
  agenda and shortcuts. It deliberately does **not** load assigned clients
  (owner decision: no extra health-read audit entries, no partial client
  counts).
- `/dietitian/assigned-clients/:id` opens `DietitianClientPage` (header,
  Records and diet plans, full intake, onboarding progress, consultation,
  assignment details) instead of the generic notification detail page. It
  reads the same assignment record plus the non-audited onboarding and
  consultation endpoints.
- Assigned clients, intake review, agenda, records plan cards and the diet
  plan editors were restyled only; their logic, validation, nutrition
  calculations, warnings, saving, submission and approval are unchanged.

## Phase 3 known limitations

- The dietitian home shows no client counts or client list (by decision).
- The 15-day plan editor got light styling only and was not layout-tested
  at 320 px with 2× text; `client_records_page.dart` keeps its existing
  indentation until the owner approved formatting it in Phase 5A.

## Phase 2 known limitations

- No "Update weight": weight history comes only from submitted intake
  versions, and the setup-measurement endpoint could change onboarding
  status. The dashboard BMI uses the setup height and weight; the wellness
  page combines the setup height with the latest intake weight.
- Dietitian cards use initials and neutral placeholder text.

## Verification (2026-12-10, staff approve-and-publish working tree)

- `flutter analyze`: no issues. `flutter test`: 623 passed.
- Backend unit tests: 253 passed, 0 failed.
- Permissions suite without automatic delivery: 66 passed, 0 skipped.
- Full emulator suite (scratch ports): 267 passed, 0 failed, 1 skipped. The
  skipped test, "notifies only assigned reviewers…", delivers notifications by
  hand, so it skips when triggers are on; it passes in the permissions suite.
- `dart format` check: 377 files, 0 changed. `git diff --check`: clean.

## Verification (2026-12-10, US32 working tree)

- `flutter analyze`: no issues. `flutter test`: 599 passed (9 new, all in
  `client_records_page_test.dart`).
- Emulator suite (scratch ports): 257 passed, 0 failed, 1 skipped
  (pre-existing skip); 11 new tests in `rbac_emulator.test.ts`.
- Backend unit tests: 253 passed, 0 failed. Both backend runs were made
  before the dialog was added; no backend file changed afterwards.
- `dart format` check: 376 files, 0 changed. `git diff --check`: clean.

## Verification (2026-12-09, US21 integrated on development `03c8a69`)

- Backend unit tests: 253 passed, 0 failed. Backend typecheck clean.
- Emulator suite (scratch ports; the demo emulator untouched): 246 passed,
  0 failed, 1 skipped (pre-existing skip). It needs a fresh
  `npm --prefix functions run build` after pulling: a stale `functions/lib`
  plus a busy machine made the Functions emulator time out loading code
  on the first run (3 trigger/auth tests failed for that reason only).
- `flutter analyze`: no issues. `flutter test`: 590 passed.
- `dart format` check: 376 files, 0 changed. `git diff --check`: clean.

## Verification (2026-12-09, US21 Phase 5 working tree)

- `flutter analyze`: no issues. `flutter test`: 562 passed (28 new: 3 in
  `food_catalogue_picker_test.dart`, 14 in `exchange_lists_test.dart`, 11 in
  `plan_exchange_swap_test.dart`).
- `dart format` check: 365 files, 0 changed. `git diff --check`: clean.
- Backend unit tests (guard, no backend change): 252 passed, 0 failed.

## Verification (2026-12-09, US21 Phase 4 working tree)

- Backend unit tests: 252 passed, 0 failed (14 new: 13 in
  `exchange_lists.test.ts`, 1 HTTP policy test in `rbac_policy.test.ts`).
- Emulator suite (separate ports, the owner's demo emulator untouched):
  245 passed, 0 failed, 1 skipped (pre-existing skip in `rbac_emulator`);
  10 new in `exchange_lists_emulator.test.ts`.
- `flutter analyze`: no issues. `flutter test`: 534 passed.
- `dart format` check: 355 files, 0 changed. `git diff --check`: clean.

## Verification (2026-12-08, US21 Phase 3 working tree)

- `flutter analyze`: no issues. `flutter test`: 534 passed, 0 failed
  (16 new in `test/nutrition/plan_meal_library_test.dart`;
  the existing plan-editor tests pass unchanged).
- `dart format` check: 355 files, 0 changed. `git diff --check`: clean.
- Backend unit tests: 238 passed, 0 failed (no backend changes in Phase 3).

## Verification (2026-12-08, US21 Phase 2 working tree)

- `flutter analyze`: no issues. `flutter test`: 518 passed, 0 failed
  (15 new in `test/nutrition/meal_library_test.dart`).
- `dart format` check: 352 files, 0 changed. `git diff --check`: clean.
- Backend unit tests: 238 passed, 0 failed (no backend changes in Phase 2).

## Verification (2026-12-08, US21 Phase 1 working tree)

- Backend unit tests: 238 passed, 0 failed.
- Emulator suite (separate ports, the owner's demo emulator untouched):
  235 passed, 0 failed, 1 skipped (pre-existing skip in `rbac_emulator`).
- `flutter analyze`: no issues. `flutter test`: 503 passed.
- `dart format` check: 345 files, 0 changed.

## Verification baseline (2026-12-08, Phase 5D working tree)

- `flutter analyze`: no issues. `flutter test`: 491 passed, 0 failed.
- Backend unit tests: 165 passed, 0 failed.
- CI format check: passes (343 files, 0 changed).
- `git diff --check`: clean.
