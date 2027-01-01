# FitNep API and Firebase notification backend

This folder contains the mobile application's Firebase Cloud Functions backend.
It exposes authenticated HTTPS APIs for the Flutter app; it does not contain a
website or browser UI.

### Meal plan food catalog

Populate `food_catalog/{food_id}` in Firestore with verified records before
using the Dietitian dashboard food picker. Use a document ID containing letters,
digits, underscores or hyphens, a `name` string, an `allergens` string array and
a `restriction_conflicts` string array. `restriction_conflicts` names the diets
the food is incompatible with, not the diets it suits. Use `[]` only for a
verified record with no applicable tags; missing tags block the check. Catalog
writes are backend-only.

Use `dietary_tags` to describe a verified food: `vegetarian`, `vegan`,
`contains-meat`, `contains-fish`, `contains-dairy`, `contains-eggs`, and
`contains-other-animal-products`. A `vegan` tag also satisfies `vegetarian`.
Incompatible ingredient tags take precedence over suitability tags. An entry
without a suitable tag or explicit conflict warns that compatibility is not
verified. Use `restriction_conflicts` for other diets and specific exclusions.

The picker and submission checks use the client's submitted allergy and dietary
restriction records. Use consistent labels in the catalog and intake. Matching
ignores case and spacing; intake lists may separate labels with commas,
semicolons or line breaks. Standalone `Vegetarian` and `Vegan` labels (including
`Vegetarian diet` and `Vegan diet`) also count in food preferences. Free-text
plan notes and synonyms are not checked.

To keep a food that triggers a warning, the assigned dietitian must acknowledge
the matching tags and give a written reason when saving the draft. FitNep
records the reason, food, dietitian ID and server timestamp in the backend-only
`plan.allergy_acknowledged` audit event, or `plan.food_conflict_acknowledged`
when a dietary restriction is involved. The reason is excluded from the general
audit feed and client plan. Submission rechecks every catalog food and lists
unresolved conflicts. Changed matching tags require a new acknowledgement or
removal before review or publication.

### Runtime

The shared project stays on **Spark**. These Functions are local emulator
implementations; they are not deployed. Cloud Functions deployment requires a
billing-enabled project and is outside the agreed scope. The Flutter API URL
defaults to the existing Render service. Local device testing uses the same live
Firebase project through `node scripts/start-live-local.cjs`; see
[current auth and navigation fixes](../docs/auth-flow-fixes.md).

Sprint 2 adds a standalone Node 22 runner in src/server.ts. After building,
npm start runs the same Express API against cloud Firebase Auth/Firestore
with opaque platform sessions and backend-created audit storage. The
[Render setup](../docs/hosted-api.md) and [Day 1 handoff](../docs/sprint2-day1.md)
describe configuration and remaining integrations. The Node API is live at
https://fitnep-api.onrender.com. Eight hosted health/session/audit checks passed
on 22 November 2026; see the [verification evidence](../docs/sprint2-day1-live-verification.json).

## Firebase project and runtime

- Project: `fitnep-88908`
- Region: `asia-south1`
- Runtime: Node.js 22
- Exported HTTPS function: `api`
- Recovery callable: `checkSession`, in `us-central1`
- Optional signup callables: `sendSignupEmailCode` and `verifySignupEmailCode`,
  in `us-central1`; see [signup configuration](../docs/signup.md).
- Shared entry point: `lib/index.js`, built from TypeScript; it also exports
  the existing CommonJS recovery callable from `src/index.cjs`.

For local emulators, configure an Android emulator with:

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:5001/demo-fitnep/asia-south1/api/
```

## Authentication and roles

Every API request must include a Firebase ID token:

```text
Authorization: Bearer <firebase-id-token>
```

Assigned roles use one of these trusted custom claims:

```json
{ "role": "admin" }
{ "role": "dietitian" }
{ "role": "client" }
```

Role claims must be assigned by a trusted administrative process using the
Firebase Admin SDK. Never allow the mobile app to assign or edit its own role.
An account with a signed `email_verified: true` claim and no assigned `role`
receives standard client access. Unsupported assigned roles and unverified
accounts without a role are rejected. Firebase token verification always checks
revocation before resolving the role.

All roles are scoped to their own `uid` for notification access. Admin and
Dietitian roles do not receive an implicit bypass to client notifications.

## Privacy preferences API

- `GET /privacy/preferences`
- `PATCH /privacy/preferences` with `{ "share_nutrition_records": true }`
- `PATCH /privacy/preferences` with
  `{ "share_support_chat": true, "support_chat_consent_version": 2 }` to share
  Support Chat (see "Support Chat consent version" below)

Only the authenticated Client can read or update their own preference; the
server derives the client ID from the verified token. Preferences are stored in
`privacy_preferences/{clientUid}` and default to sharing disabled. Nutrition
record read handlers must call `NutritionRecordAccessService.assertCanRead`
before returning records. The gate permits the client to read their own records;
a dietitian must be the current assignee and sharing must be enabled. Assignment
storage is server-owned in `client_assignments/{clientId}`; direct mobile
Firestore access remains denied.

## Scheduled meal photo uploads

`POST /clients/:clientId/records/meal-photos/scheduled` accepts the raw image
bytes as JPEG, PNG, or WebP, up to 512 KiB. The `Content-Type` must match the
image signature. Send the scheduled meal as JSON in `X-FitNep-Scheduled-Meal`.
Send a unique `X-FitNep-Upload-Id` for each new photo using 16–128 letters,
digits, underscores, or hyphens. Keep that ID when retrying the same photo.

```json
{"plan_id":"example-plan","plan_version":2,"scheduled_date":"2026-12-10","meal_key":"meal-0"}
```

The verified client must own the scheduled meal and enable **Share meal
photos** in Privacy preferences. A successful request returns `201` with
the private photo record and its meal association. A missing sharing
preference returns `403` with code `meal-photo-sharing-required`. Invalid
photos or meal details return `400`, and oversized photos return `413`.
A retry with the same ID, scheduled meal, and image bytes returns the original
record. Reusing the ID with a different meal or image returns `409`. IDs are
scoped to the signed-in client.

### Read meal photos

- `GET /clients/:clientId/records/meal-photos` lists records. Pass the returned
  `next_cursor` as `after` to continue.
- `GET /clients/:clientId/records/meal-photos/:recordId` returns one record.
- `GET /clients/:clientId/records/meal-photos/:recordId/photo` streams the image
  through the authenticated API with `Cache-Control: no-store`.

List and detail responses include `content_type` and, for a scheduled photo,
`plan_id`, `plan_version`, `scheduled_date`, and `meal_key` in `details`.
Older unlinked photos include the content type. The client can read their own
photos. Care-team reads require a current assignment and the client's active
meal-photo sharing consent. Use the API preview path to display the image.

## Notification APIs

- `GET /notifications`
- `GET /notifications/:notificationId`
- `PATCH /notifications/:notificationId/read`
- `PATCH /notifications/read-all`

Recipient identity is always derived from the verified token. Requests that
try to supply `recipient_id`, `recipientId`, `user_id`, or `userId` are rejected.
Unknown and unauthorized notification IDs both return `404` to avoid leaking
whether another user's notification exists.

## Package APIs

- `GET /packages` lists packages for any authenticated FitNep role.
- `GET /admin/packages` lists active and inactive packages for administrators.
- `GET /admin/package-history` lists durable package changes for administrators.
- `POST /packages` creates a package for an `admin` role only.
- `PATCH /packages/:packageId` edits the current offer for future purchases.
- `PATCH /packages/:packageId/active` activates or deactivates an offer.

The create body uses `request_id`, `name`, `duration_months`, `price`, and
`feature_description`. The request identifier makes retries idempotent. Package
name and feature description are required, duration must be a positive whole
number of months, and price must be positive. Records are stored in the
Firestore `packages` collection. Direct mobile reads and writes remain denied
by Firestore rules.

Create, edit, activate, and deactivate operations also write a record to
Firestore `package_change_history` in the same transaction as the package
mutation. Each record contains the package reference and name, verified admin
UID and token-derived display name/email, action, changed timestamp, and the
previous/new values that changed. Repeated idempotent creates and no-op edits or
status requests do not create duplicate history. Direct mobile history reads
and writes are denied; administrators read history through the API.

## Client assignment APIs

- `GET /admin/client-assignments/:clientId/eligibility` returns the client's
  effective package status and whether assignment is allowed.
- `GET /admin/client-assignments/dietitian-counts` returns each dietitian's
  current number of active client assignments.
- `PUT /admin/client-assignments/:clientId` accepts `{ "dietitian_id": "..." }`.
  Reassignments atomically update the current `client_assignments/{clientId}`
  document and append immutable versioned records to
  `client_assignment_history`. Authorization reads only the current assignment,
  so the previous dietitian loses access as soon as the transaction commits.
  The same transaction appends one immutable `audit_events` record with action
  `client.assigned` or `client.reassigned`, the client, previous and new
  dietitians, trusted admin identity, assignment version, and server timestamp.

Both endpoints require an administrator. The write re-checks the existing
membership status and rejects pending, scheduled, expired, inactive, or missing
packages; only a client with an active package can be assigned to an active
dietitian.

`GET /dietitian/assigned-clients/:clientId/intake` returns the saved
`client_intakes/{clientId}` form only to the currently assigned dietitian. The
assignment and intake are read in one Firestore transaction. Allergies and
medical conditions are returned separately for priority display, while health
information, goals, restrictions, responses, and remaining intake fields are
returned as complete sections. Direct mobile access to intake documents is
denied.

## Diet plan review and publishing

Assigned staff decide on a submitted plan in one step. Every action uses `PATCH /clients/:id/diet-plans/:planId` with `action` and the plan's current `revision` (catalogue plans using `meal_days`) or `version` (plans using `days` or `food_items`).

| Action | Who | From | To |
|---|---|---|---|
| `submit` | Assigned dietitian | draft | submitted |
| `return` (requires `reason`, up to 500 characters) | Staff on the care team | submitted | returned |
| `publish` | Staff on the care team | submitted, or approved under the earlier workflow | published |

- There is no separate approval action: `approve` is refused with 400. Admins cannot publish or return plans. An admin on the care team can only read them.
- `submit` is refused when the care team has no active staff member who can review the plan.
- `publish` is refused, and the plan's status is unchanged, until payment, intake and consultation are complete.
- Publishing a submitted plan records both `plan.approved` and `plan.published` in the audit log.
- `return_reason` stays on the working plan through edits and resubmission until the plan is published or returned with a newer reason. Clients never receive it.
- Starting a revision from a returned, approved or published plan requires `revision_reason`. It is stored on that draft version, carried through later draft saves, and shown in version history and staff review. Publishing clears it from the working plan; older versions keep their own reasons.
- `GET /diet-plans/:id` includes `client_id` for assigned staff only, so the app can open the review screen from a notification.

## Food alternative approvals and swaps

A client can swap a planned food only for an alternative their current dietitian approved.

| Route | Permission | Use |
|---|---|---|
| `GET /food-alternative-approvals` | `manage_exchange_lists` | The dietitian's approvals and exclusions |
| `GET /food-alternative-approvals/history` | `manage_exchange_lists` | General history |
| `GET /food-alternative-approvals/client-history` | `manage_exchange_lists` | One assigned client's history ([contract](../docs/food-alternative-client-history.md)) |
| `GET /food-alternative-approvals/eligibility` | `manage_exchange_lists` | Which foods one assigned client may use, and why not |
| `PUT /food-alternative-approvals` | `manage_exchange_lists` | Change one approval or exclusion |
| `POST /clients/:id/daily-meals/swaps` | `collect_own_records` | The client's own swap: `action` is `preview` or `confirm` |

- An approval covers one food for another, in one direction, or a whole exchange list. It is
  for all clients, all except some, or selected ones. Exclusions win over approvals.
- `preview` returns the options, each with a `token`. `confirm` sends one token back, and the
  server checks the assignment, approval and serving again before it saves.
- The server sets the new amount to match the calories of the published food, rounded to
  0.01. A food is left out if rounding moves the calories by more than
  `FOOD_SWAP_TOLERANCE_PERCENT` (default 5).
- Foods that conflict with the client's submitted intake are left out. The server checks
  the saved allergies and dietary restrictions on every preview, search and confirmation,
  and ignores any sent by the app.
- A food is also left out when it cannot be checked: no submitted intake, a missing allergy
  or restriction answer, wording the server does not know, or unclear ingredients or
  allergen tags.
- `preview` and `POST /food-alternatives` return `restrictions_checked: true` with options
  that passed. When screening removed every option they return `empty_reason` instead:
  `restrictions-conflict` or `restriction-information-required`.
- A refused confirmation is a 400 whose `code` is one of those two, or `swap-unavailable` when
  the plan, approval or serving changed. Nothing is saved.
- A swap is saved for one food in one meal on one date, with a history. The published plan
  does not change.

Code: `food_alternative_approvals.ts`, `approved_alternatives.ts`, `food_swaps.ts` and
`food_swap_serving.ts` in `src/`.

## Diet plan versions

New drafts use `meal_days`, an ordered array of day objects. Each day has a `meals` array, and each meal has nonempty catalog `food_ids`. Drafts can have empty or missing days, but the existing `submit` action requires exactly 15 days with at least one meal on each. Submission checks the selected ingredients against the latest intake and rejects conflicts without a current acknowledgement. Existing flat `food_ids` remain readable but do not count as scheduled meals.

Plans using `days` follow the same draft/submission split. A draft can leave days
unfinished or a meal without foods so the dietitian can continue later. Before
submission, every saved day must contain at least one meal and every meal must
contain at least one food; revised plans must also carry their revision reason
through the ordinary submission and staff review workflow.

Submitting a plan that is already under review returns `409` with `code: "plan-already-submitted"`. The status, revision, version snapshot and submission audit are written together, so simultaneous requests or retries of the same draft cannot create another submission.

If the server cannot save or confirm a submission, the submission endpoint
returns `503` with `code: "plan-submission-unavailable"`. The mobile app checks
`GET /diet-plans/:id` after a failed response before offering another attempt.
It never sends an automatic write retry. An unsuccessful transaction leaves no
submission version, audit event, or notification queued.

The submission response and care-team plan reads include `submitted_at` while the plan is under review. It is the saved server timestamp of the submission, not the draft creation time.

The immutable `diet_plans/{planId}/versions/{version}` snapshot also records the
client name and previous status at submission, with `submission_id` set to the
existing `plan.submitted` audit ID. The working plan points to the latest
submission via `latest_submission_version`. The existing plan details API
includes `submission` only for authorized staff/admins and the currently assigned
dietitian who submitted it. The dietitian's version details retain their own
earlier submissions. Client views never include this metadata. Older snapshots
are not backfilled with names or statuses that were not captured at the time.

A successful submission of either plan layout also queues a `plan.submitted` event in that transaction. The existing delivery worker adds one **New Diet Plan Submitted** notification per submitted version to each eligible reviewer's inbox, with the client and dietitian names, plan ID, and submission time. Eligible reviewers are active staff on the client's current care team (never admins), with current consent and nutrition sharing. The inbox rechecks those conditions and hides the notice once the version is no longer under review. The linked Diet Plan Details screen uses the existing record permissions. Delivery retries do not repeat the submission or create duplicate notices.

Returning a plan queues a `plan.returned` event, which adds one **Diet plan returned for changes** notification for the currently assigned dietitian. It never contains the reason. It is skipped if the plan is no longer returned at that version, or the client has another dietitian, by the time it is delivered.

Run the submission-notification retry and access tests with
`firebase emulators:exec --only auth,firestore --project demo-fitnep "npm --prefix functions run test:rbac:emulator"`.
These tests use the worker directly to simulate a failed delivery and retry.

Draft saves only update the working plan. Every update to an existing plan requires the current `revision` from the working plan response, not a version number from history. For catalogue plans, submitting or publishing creates the next numbered snapshot with a create-only write, and editing or returning the working plan never alters a saved snapshot. Plans using `days` or `food_items` get a new version on each ordinary saved edit. A saved draft created by revising a published plan is reused on later saves of the same revision, so reopening it and selecting **Continue editing** does not fork another draft; submitting, returning and publishing update the status of that version. The history endpoints reject writes, and Firestore rules deny direct client writes to plans and their versions. Clients continue to see only the latest published plan.

An assigned dietitian can list `GET /diet-plans/:id/versions` (newest first, paginated with `after`) and open a complete snapshot with `GET /diet-plans/:id/versions/:version`. Both include `saved_by_name` and `saved_at`, captured when the version was submitted or published. For older snapshots, the API uses the matching plan audit event when available, otherwise the stored author and date. Both reads require current nutrition-record sharing. Existing historical numbers are preserved, so older histories can have gaps where drafts previously consumed a number.

`POST /diet-plans/:id/versions/:version/restore` takes the current working plan `revision` and returns the newly allocated `version`. The currently assigned dietitian can restore a previous version while nutrition sharing is enabled and the plan is not under review. The transaction creates a numbered, read-only draft snapshot, updates the working copy, and logs `plan.restored`. It leaves existing snapshots and the client-visible published plan unchanged. The new snapshot preserves the source content and records `restored_from_version_id`, `saved_by_id`, `saved_by_name`, and a server-set `created_at`. History and version details include `restored_from_version`. Prior food warning acknowledgements remain in the historical snapshot but do not carry forward to the editable draft, which goes through the ordinary submission and review checks.

## Customer purchase APIs

- `POST /purchases` creates a Pending package selection for the authenticated
  customer.
- `GET /purchases/current` returns that customer's latest selection or verified
  membership terms.

The purchase body contains `package_id` and an idempotent `request_id`. The
backend reads the current package and stores its immutable terms in a protected
`package_memberships` record. Pending responses have no start or expiry dates;
admin verification assigns them through the shared overlap guard. Membership
reads use the saved terms rather than the mutable catalog document. Existing
historical snapshots at `customer_purchases/{customerId}/purchases/{requestId}`
remain readable through the API.

These APIs process no money and include no payment gateway. Only trusted admin
verification activates a membership; clients cannot override its owner, price
or activation status.

## Workflow hooks

Cloud Functions listen to backend-owned Firestore workflow collections for:

- `diet_plans/{planId}` creation;
- `messages/{messageId}` creation;
- `tasks/{taskId}` creation;
- `payments/{paymentId}` transitions into `paid`, `confirmed`, or `succeeded`.

Each hook derives a stable event key so retries do not create duplicates.
Pending and failed payments are ignored. These hooks are backend-only and are
not exposed as public HTTP routes. Workflow documents accept the existing
camel-case names as aliases, but the preferred fields are:

| Workflow | Required notification fields |
|---|---|
| Diet plan | `client_id`, `assigned_by_id`, `assigned_by_role`; optional `title` |
| Message | `conversation_id`, `recipient_id`; optional `sender_name` |
| Task | `assignee_id`, `assigned_by_id`, `assigned_by_role`; optional `title` |
| Payment | `recipient_id`, `status`; optional `amount_label` |

Only trusted backend code may write these collections. The included Firestore
rules reject direct mobile reads and writes.

## Firestore storage

Production uses `FirestoreNotificationRepository`. Notification documents are
stored in `notifications` with this schema:

- `id` (Firestore document ID)
- `recipient_id`
- `title`
- `message`
- `type`
- `reference_id`
- `is_read`
- `created_at`
- `event_key` (internal idempotency key)

Every query and mutation includes the authenticated user's UID. Deterministic
SHA-256 document IDs and Firestore transactions make workflow retries
idempotent. Composite indexes are declared in `../firestore.indexes.json`.

## Commands

```powershell
cd functions
npm ci
npm run build
npm test
```

The declared Node 22 runtime uses Firebase Admin 14 and pins its database-compat
dependency to the previously tested Node-compatible release. Keep the lockfile
when installing shared dependencies.

### Tests

Every test file runs in at least one of these commands (exact lists:
`package.json`):

| Command | What it runs | Emulators |
|---|---|---|
| `npm test` | Type check, test build, then the 34 tests that need no emulator: role permissions, sign-in, sessions, reset and signup codes, onboarding rules, shift and attendance times, allergy checks, food swap servings, allergy and dietary screening of alternatives and the Support Chat limits | None |
| `npm run test:emulator` | 22 emulator test files with 129 tests: security, roles and permissions, sessions, Support Chat, client care, diet plans, exchange lists, food alternative approvals and swaps, staff shifts and attendance, step goals and history, and the workflow triggers | Auth, Firestore, Functions |
| `npm run test:packages:emulator` | `package_emulator.test.ts` only: 3 tests for packages and payments | Auth, Firestore |

No test runs in two of these commands, so run all three. CI does. The suite was
reduced on 2026-12-31 to the tests that protect security, payments, health data
and the main workflows. Before adding one, check that no test covers the rule.

Run the emulator tests from the repository root. They use only `demo-fitnep`,
never the live project. Java 21 is required. Stop the demo first: both use
ports 9099 and 18080.

```powershell
npm --prefix functions run test:emulator:all
```

This builds the backend, starts the Auth, Firestore and Functions emulators,
turns on the trigger tests and runs `test:emulator`. If you call
`emulators:exec` yourself, do the same: with only `auth,firestore` the
password-reset test fails, because it calls `checkSession` on the Functions
emulator (port 5001), and that emulator loads the last build in `functions/lib`.

While working on food swaps, `npm --prefix functions run test:food-swaps` runs only
`food_swap_serving` and `food_swaps`. The second needs the Firestore emulator. Both files
also run in the commands above.

Without `FITNEP_RUN_TRIGGER_TESTS`, the workflow trigger tests are skipped. With
it, no test is skipped. The script also gives the backend 60 seconds to load.

Run the package and payment tests:

```powershell
firebase emulators:exec --only auth,firestore --project demo-fitnep --non-interactive "npm --prefix functions run test:packages:emulator"
```

Run only the notification workflow-trigger tests with the Functions emulator:

```powershell
$env:FITNEP_RUN_TRIGGER_TESTS = 'true'
npm --prefix functions run build
npm --prefix functions run build:test
npx --yes firebase-tools@latest emulators:exec --config firebase.json --project demo-fitnep --only firestore,functions "node --test --experimental-test-isolation=none --test-concurrency=1 functions/.test-build/test/workflow_trigger_emulator.test.js"
```

Firestore uses port 18080 in the shared configuration. The emulator-only
commands work without deploying to the Spark project.

## Seeded demo admin

From the repository root, use the existing Firebase CLI login to seed an admin
in the same Firebase project as the Android app:

```powershell
npm --prefix functions run seed:admin
```

The account uses `demo-admin@fitnep.test`, has a verified email and the trusted
`admin` role, and opens client management after login. Its generated password
is saved in the ignored `.dart_tool/demo-admin.credentials.json` file. Rerunning
the seed preserves the password and verifies that login returns an admin token.
The seed only modifies its own saved demo account.

The retained deployment script is outside the supported Spark workflow. No
Functions deployment or billing upgrade is part of this integration. A live
notification service needs a separately agreed hosting arrangement.

## US 9 packages

The shared API also implements authenticated `GET /packages`,
`GET /memberships/me` and `POST /memberships`. Selection stores a Pending
catalog snapshot. `onPackagePaymentVerified` activates only matching trusted,
verified payment records and enforces date overlap in a Firestore transaction.
See [package schema and integration](../docs/packages.md) for contracts, ownership,
date boundaries, emulator checks and the outstanding live hosting/login handoff.

The zero-budget project uses manual admin verification via
`POST /admin/memberships/{id}/verify-payment`, with audited atomic activation.
`npm run demo:serve` hosts the existing API locally against Auth/Firestore emulators.
See [free demo](../docs/free-demo.md). No gateway or paid Functions deployment is used.

## US8 privacy and consent

- After Firebase verifies their email, clients complete the privacy step before
  continuing. Only the backend reads and writes `privacy_acceptances/{uid}`;
  Firestore rules deny all direct access to it. With the hosted API configured,
  the app calls `POST /auth/privacy` (`src/hosted_auth.ts`); without it, the
  `registrationPrivacy` callable (`src/registration_privacy.ts`). Both use the
  same checks and storage (`src/privacy_policy_acceptance.ts`). Builds that use
  the Firebase emulators skip this step.
- Both take the signed-in account's own `uid` (any other is refused) and an
  `action`: `status` reports whether the current policy is accepted, `accept`
  records it. A client needs a verified email. Staff, dietitian and admin
  accounts need no acceptance and get `accepted: true`.
- `accept` needs `privacy_policy_accepted: true` and
  `privacy_policy_version: "3"`. The app's form also sends `terms_accepted: true`,
  `terms_version: "1"` and `guardian_consent_confirmed: false`, all required when
  no `age` is sent. An `age` must be 1–120, and under 18 needs
  `guardian_consent_confirmed: true`. The server sets the timestamps. Accepting
  again changes nothing while the current version is accepted. If a date of birth
  saved later shows that the client is under 18, the backend requires the guardian
  confirmation and adds it to this record.
- The current policy is version 3. It covers the explicitly assigned FitNEP team
  and explains that daily steps are stored on the server even while activity sharing
  is off, what sharing them shows and how they are deleted. Acceptance of version 1
  or 2 no longer counts: every client accepts again, and their care team cannot open
  their shared records until they do. Renewal replaces the old acceptance record, so
  a client under 18 must confirm guardian permission again.
- Do not release version 3 before the compatible backend and app are ready: the policy
  promises that clients can delete their step history, and only the US47 Unit 2B app has
  the button. Deploy the backend and the Firestore rules together with that app: older apps
  cannot accept version 3 and may be blocked at the privacy step. Clients who decline must
  be able to reach the deletion-only flow (below).
- Restarting the local demo renews acceptance for its four built-in clients
  (`src/demo_consent.ts`). Clients registered in the demo count as not having accepted the
  current policy, because emulator builds skip the privacy step.
  Returning clients with current acceptance continue directly. Keep
  `privacyPolicyVersion` the same in the app
  (`lib/authentication/models/privacy_policy.dart`) and the backend
  (`src/privacy_policy_acceptance.ts`); Firestore rules hold no policy version.
  It is separate from `support_chat_consent_version` below.
- `GET /privacy/preferences` returns the client's current choices.
  `PATCH /privacy/preferences` accepts individual boolean fields
  `share_nutrition_records`, `share_meal_adherence`, `share_meal_photos`,
  `share_progress_photos`, `share_activity_data` and `share_support_chat`.
  Missing values in older accounts default to false. The Flutter screen uses
  this API; Firestore rules deny direct access to the document.
- The private record API is `/clients/:clientId/records/:category`. The
  categories are `nutrition-records`, `meal-photos`, `progress-photos`, and
  `activity-data`. GET lists up to 50 records and accepts the returned
  `next_cursor` as `after`. POST accepts a nutrition JSON record
  (`food_name`, `calories`) or raw JPEG, PNG, or WebP photo bytes up to 512 KiB.
  POST to `activity-data` is closed (410 `activity-upload-closed`); its old undated
  records stay readable, but never by admins.
  GET `/:recordId` returns one projected record. GET `/:recordId/photo` serves
  photo bytes. All three reads share the current assignment/consent guard and
  commit their metadata audit before returning content.
- Optional collection must go through this API. Read authorization uses the
  current trusted `client_assignments/{clientId}` document with
  `active: true`, `dietitian_id` and optional `team_member_ids` for explicitly
  assigned staff/admin. The target client's current policy and category sharing
  must both permit internal access. Clients keep owner access after withdrawal.
  The [Day 2 handoff](../docs/sprint2-day2.md) describes the shared reader,
  private-file and future resource contracts and remaining hosted proof.

### Daily step history (US47 Units 2A and 2B)

`src/activity_days.ts` stores one step total per client and Nepal day in
`client_activity_days/{clientId}/days/{YYYY-MM-DD}`. The parent document holds the
`generation` and `deleted_at` of the last deletion; days of another generation are
treated as deleted. The full rules are in
[`docs/rbac.md`](../docs/rbac.md) (Daily step history).

The client app reads, saves and deletes (`lib/client/data/step_history_repository.dart`). The
app has no history screen for dietitians and staff yet, although `GET` supports them.

The Android app sends `PUT` with the totals it read from Health Connect
(`lib/client/providers/step_upload.dart`). After the app is closed, an Android background worker
can send them too (`lib/client/data/background_step_sync.dart`). Not yet tried on a phone.

- Steps only, for today and up to 29 days before it, as whole totals of Nepal days. Never
  activity minutes, never mock data, and a day without data is left out, not sent as 0.
- One random `installation_id` per account and phone. It stays the same after disconnecting
  and connecting again. `observed_at` is the time just before the phone was read.
- The open app sends all readable days once per Nepal day, in between only changed totals. The
  worker sends today and yesterday.
- Only while the client has Health Connect connected, with sharing on or off. No iPhone support.
- The open app does not repeat a failed `PUT` by itself; the next reading sends the days again.
- The worker repeats one at most three times per 15-minute period, only after a connection
  failure, 429 or 5xx. This is safe: each day is a whole total that replaces the older one.
- The worker sends the platform session the app left behind and never starts or renews one. With
  the 15-minute idle limit it can save only shortly after the client leaves the app. After a
  401 or 403 it stops until the app is opened.

| Route | Use |
| --- | --- |
| `GET /clients/:id/activity-days?from=&to=` | Up to 90 days, missing days as `steps: null`. The client always; the assigned dietitian and staff while `share_activity_data` is on; never admins. |
| `PUT /clients/:id/activity-days` | The client's own whole-day totals, up to 31 days, whatever they share. |
| `DELETE /clients/:id/activity-days` | Permanently deletes the client's own history. |

```json
{ "installation_id": "install_7f3a",
  "days": [{ "date": "2026-12-28", "steps": 8150, "observed_at": "2026-12-28T18:20:00Z" }] }
```

- Repeated, older and corrected readings are safe to send. Several installations give the
  highest total, never the sum.
- 503 `activity-busy` means that updates collided; send the same request again.
- With hosted sessions (`src/server.ts`), every client request needs the current policy
  acceptance except this `DELETE`. It still needs an open session: a normal one, or the
  deletion-only one below. `/sessions/start` and `/sessions/activity` need the current
  policy.

#### Deletion without accepting the policy

Used by "Delete my stored step history" on the app's privacy screen
(`lib/authentication/data/step_history_deletion_service.dart`). Builds that use the Firebase
emulators skip that screen, so they cannot fully show this flow. Hosted sessions only; the local
demo and emulator servers without them have no such route (404) and accept the `DELETE`
with the sign-in token alone.

1. The client confirms. The server decides whether their sign-in is recent enough (15
   minutes); if not, the app asks them to sign in again.
2. `POST /sessions/step-history-deletion` with `Authorization: Bearer <ID token>` and an
   empty JSON body:

   ```json
   { "data": { "uid": "...", "session_id": "...", "scope": "delete_step_history",
     "expires_at": "2026-12-29T10:05:00.000Z" } }
   ```

3. `DELETE /clients/<own uid>/activity-days` with the same token and
   `X-FitNEP-Deletion-Session: <session_id>`. Success:
   `{ "data": { "deleted": true, "deleted_days": 12 } }`; 0 days is also a success.

| Answer | Meaning for the app |
| --- | --- |
| Start: 401 `recent-sign-in-required` | Ask the client to sign in again, then start again. |
| Start or delete: other 401 | The sign-in or the session ended. Sign in again. |
| Start: 403 | Not available: the policy is already accepted (use the normal session), the account is inactive, locked or unverified, or it is not a client. |
| Delete: 503 `activity-busy`, or no answer | Unfinished or unknown. Trying again is safe: the app shows "Not confirmed" and repeats both requests, and the server returns the same session while it is open. |

- The app sends these two requests outside `ApiClient` and `HostedSessionService`, with
  its own HTTP client: those start a
  normal session first, which is refused here, and a refusal clears the saved session.
- Never put the `session_id` in the normal session header, save it on the device or log it.
- Afterwards the client stays on the privacy screen. Deleting accepts nothing.
- Tests: `test/activity_days_emulator.test.ts`.

### Support Chat consent version

`support_chat_consent_version` records which consent wording the client agreed to
when they turned on `share_support_chat`. The wording in force is version **2**
(`supportChatConsentVersion` in `src/privacy_preferences_repository.ts`; the app
keeps the same number in `lib/support_chat/models/support_chat_text.dart`). It tells
clients what their assigned dietitian sees when staff escalate a concern; the
earlier wording said that dietitians do not read the chat.

`GET` and `PATCH /privacy/preferences` return the stored version, or `null` when
sharing is off or was given before versions existed.

| `PATCH` body | Result |
| --- | --- |
| `share_support_chat: true` and `support_chat_consent_version: 2` | Sharing is on under the current wording. Also used to agree again while sharing is already on. |
| `share_support_chat: true` alone (older app versions) | Turns sharing on for assigned support staff only; the version stays `null`. If sharing was already on, nothing changes. |
| `share_support_chat: false` | Withdraws consent and clears the version. |
| Any other version, or a version without `share_support_chat: true` | `400`; nothing is saved. |

Before a dietitian can open escalated content, the server checks on every request
that sharing is on and the stored version equals the current one, besides the
current assignment, privacy policy acceptance and an open escalation to them.

- **Outdated or missing version:** the dietitian gets `403`, and staff who
  escalate get `409` `escalation-consent-required`. Assigned support staff keep
  their chat access while sharing is on. The client's `GET /support-chat/:clientId`
  carries `consent_update_required: true`, so the app can ask them to agree again.
- **Withdrawn consent:** support staff and the dietitian lose access at once, and
  an open escalation is closed in the same transaction. The client keeps and can
  read their chat history but cannot send. Agreeing again does not reopen the
  escalation; staff must create a new one.

Each change to this choice or its version writes one `privacy.updated` audit
event, which names the version while the client agrees to one. Raise the number
in both files whenever the wording changes what is shared or with whom, and
deploy the backend before the app: a backend that does not accept the version the
app sends answers `400`. Full rules: `docs/rbac.md`, "Support Chat escalation to
the dietitian".

## US7 staff accounts

`GET /admin/staff-accounts` requires a verified Firebase token with the admin
role. It reads team accounts from Firebase Auth and returns only their UID,
name, email, role and active status. The result includes inactive staff,
dietitians and admins. Client accounts and accounts with no recognized role are
excluded.

Pass the returned `next_cursor` as the next request's `cursor`. A page can be
empty if Firebase returned only client accounts, so continue until
`next_cursor` is null.

Admins can create a staff, dietitian or admin account with
`POST /admin/staff-accounts`. Supply `request_id`, `name`, `email`, `role`,
and `temporary_password`. The account becomes active once its setup and audit
entry are saved. Reuse the same request ID and fields when retrying.

At first sign-in, the app opens the password change screen. The pending
session can use `POST /auth/staff/change-temporary-password` with
`new_password` after a recent password sign-in. The server requires a
different password, revokes existing sessions and clears the setup requirement.
The user signs in again with the new password.

Admins can change a staff account's `name`, `email`, or `role` with
`PATCH /admin/staff-accounts/{uid}` and a `request_id`. Role or email changes
require the affected account to sign in again. A different admin must make
changes to an admin's own role or email.

Admins can deactivate or reactivate a team account with
`PATCH /admin/staff-accounts/{uid}/active`. Supply a boolean `is_active` and
a `request_id`. Deactivation blocks sign-in and invalidates existing sessions.
Reactivation preserves the UID, profile, role and audit history. An admin
must use a different admin account to deactivate their own account.

In the app, open **Manage staff accounts** from the admin landing page.
The history button opens the newest changes first. The screen loads history
from the admin-only `GET /admin/staff-accounts/history` endpoint.

Creation, edits and status changes record the actor, target and before/after values in
`staff_account_history`. Temporary passwords are omitted from API responses
and audit records. Password setup and audit records are private to the backend.

The development merge combines package management/history with the guarded
membership workflow. `/purchases` creates a Pending selection, and
`/purchases/current` displays that selection or its verified membership terms.
Both selection endpoints share the same snapshots and overlap guard; existing
historical purchase snapshots remain readable. Admin-created packages use the
shared `packages` catalog and preserve calendar-month durations.

## Staff client flags (US 58)

Deploy the collection group index for `plans` in `firestore.indexes.json` before enabling
`GET /staff/client-flags`. Configure the optional Firestore document
`settings/client_flags` through a trusted administrator. Each field accepts an
integer from 1 to 365. Missing or invalid fields use their individual defaults.

| Field | Default | Meaning |
| --- | --- | --- |
| `meal_days` | 3 | Nepal calendar days including today with no logged meal. Skipped meals do not count. |
| `weight_days` | 7 | Days since the latest weight or registration when there is no reminder schedule. |
| `inactive_days` | 7 | Nepal calendar days since last app activity or registration. |

New clients get the meal interval to start logging. A scheduled weight becomes
overdue after its due time. A measurement or submitted intake weight on or after
the due date satisfies that period. Staff see one row per assigned client,
subject to current sharing preferences. Flags are computed on each read and
clear on refresh. Follow-up tasks have their own completion status.
