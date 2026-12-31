# FitNEP role-based access control

## Existing architecture and integration

FitNEP is one Flutter application using Riverpod, GoRouter, Dio, Firebase
Authentication (email/password, Google sign-in and the existing email OTP flow),
Firestore, and a TypeScript/Express backend. The Firebase HTTPS function and the
Node serverless adapter use the same backend services and authorization policy.

Before this change, Client/Dietitian/Admin route guards and selected backend
checks existed, but they read token role claims; Staff was missing. The Client
dashboard and package workflows existed. Staff/Dietitian/Admin home dashboards
have now been added around those workflows. The existing admin client and audit
pages previously used an in-memory datasource. Their production provider now
uses authenticated backend APIs. The local datasource remains only as an
explicit test fixture; application code does not select it.

The login, signup and OTP page layouts are preserved. Successful authentication
now enters the appropriate role dashboard. No privileged role selector is added
to signup.

## Canonical account schema

Each active FitNEP account is represented by `users/{FirebaseAuthUID}`:

| Field | Source |
| --- | --- |
| `full_name`, `email` | Firebase identity at provisioning; authenticated own-profile name edits |
| `role` | Exactly one of `client`, `staff`, `dietitian`, `admin` |
| `account_status` | `active` or `inactive`, changed by authorized administration |
| `role_revision` | Server-managed version, advanced on role/status changes |
| `created_at`, `updated_at` | Server-generated Firestore timestamps |
| `deactivated_at`, `deactivation_reason` | Server-owned optional deactivation details |

Firebase-only accounts have no business access until their account record is
provisioned. The authenticated session API provisions new users as Clients.
Existing trusted roles can be imported once from the Admin SDK's **current**
Firebase identity record when there is no account document. Existing malformed
account documents fail closed. Token role claims never authorize an API request.

The server also writes `account_access/{uid}` with only a revision and timestamp,
atomically with account provisioning and role/status changes. This is a change
signal, not a source of role authority. Direct Firestore profile reads remain
closed, including to the profile owner.

Own-profile edits accept only a name. Role/status/permission edits to an own
profile are denied. Administrative APIs also deny an administrator's changes to
their own role/status. Every privileged write validates the acting admin's
current account again inside the transaction.

## Central policy and dashboards

`functions/src/authorization_policy.ts` is the security policy.
`lib/model/authorization/role_permissions.dart` is its presentation equivalent.
A test compares the two permission maps. `AuthorizationService.hasPermission`
controls menus/actions, and `permissionForRoute` supplies reusable route guards.

| Role | Dashboard and permitted work |
| --- | --- |
| Client | Existing Client home, own profile, notifications, membership/packages, privacy preferences, own records and assigned diet plans |
| Staff | Staff home, own profile/notifications/workflow records, assigned client contact details, reading assigned clients' shared diet plans and publishing or returning submitted ones |
| Dietitian | Dietitian home, own profile/notifications, assigned client details, consented private records, create/edit plans for assigned active clients |
| Admin/CEO | Admin home, user/role/status/care-team management, existing client management, packages/payment approvals/history and audit logs |

Staff cannot access private health/photo records under FitNEP's existing
privacy policy. Shared activity is an exception (see Daily step history). Admin status does not grant a bypass to clients' private records.
These are deliberate business restrictions; granting private record access to
Staff would require a separate consent/assignment policy change.

## Backend enforcement and record access

Each protected API request verifies the Firebase ID token with revocation checks,
reads the current trusted account from Firestore, rejects invalid/inactive
accounts, checks the centralized endpoint permission, and then checks the
requested record. There is no role TTL, local role store or token-claim fallback
after account provisioning. Protected business data additionally requires a
verified email. OTP/session/profile provisioning remain reachable during signup.

* Notifications are queried and mutated only for the verified caller UID.
  Unauthorized or unavailable notification IDs return a generic 403
  `permission-denied` response without disclosing existence.
* Private records use `client_records/{clientId}/{category}`. Clients may read
  their own records. Dietitians must have an active, current assignment and
  explicit consent for that category. Private record authorization and consent
  reads occur within the Firestore transaction before data is read/written.
* `client_assignments/{clientId}` stores an assigned dietitian, Staff IDs and
  role revisions. Both the client and care-team account versions must match.
  Role changes and deactivation invalidate old grants. Admins can assign an
  active dietitian to any client regardless of membership. Assignments saved
  during client inactivity take effect on reactivation.
* Assigned-client lists query only assignments for the current actor. Staff get
  contact details, not financial or health data.
* Diet plan reads/writes validate the client and the current assignment.
  Creating/updating a plan derives the actor UID/role on the server.
* `GET` and `PUT /clients/:id/daily-meals` are owner-only and use the same payment, intake,   consultation, and publication requirements as the client's published plan. GET defaults to today's Nepal date and accepts `?date=YYYY-MM-DD`. It resolves the exact published plan version assigned on that Nepal date: the latest version whose Nepal publication date is on or before the selected date, including published versions in the plan's version history. It returns `scheduled_date`, `today`, and the inclusive `plan_period` (`start` and `end`, or `null` when no plan is visible). Day 1 is the published plan's calendar date in Nepal, using the saved snapshot date for legacy plans without a publication timestamp. Within the period, `day` is the calendar days since that start plus one, even if no meals are scheduled.
* Dates without meals return `plan: null`. Dates outside the period do not have a `day`. Dates with meals include the plan and its `statuses` for the selected date. Flutter only steps between two dates inside the returned period, using UTC for calendar arithmetic and rechecking the bounds on each tap.
* GET responses for days with scheduled meals include an `adherence` summary with `scheduled_meals`, `reported_meals`, `pending_meals`, `earned_points`, `eligible_points`, `percentage`, and `is_complete`. Scoring is centralised in `functions/src/meal_adherence.ts` and Flutter's `MealAdherenceService`: Followed 100, Partly Followed 50, Replaced 50, Skipped 0, with 100 points available per meal. Pending meals are excluded from the denominator and never scored as Skipped; an in-progress day is scored from reported meals only, and a fully reported day uses every scheduled meal once. Duplicate records for one meal resolve to the newest record, records are matched by client, plan, plan version and Nepal local date, a day with no scheduled meals scores 0%, and photos never affect the score.
* PUT accepts only today's Nepal date, calculated from the server clock (never the device clock). The same boundary is the edit window: editing a status or note closes at Nepal midnight on the scheduled date. After expiry the API rejects changes with a clear error, while GET continues to return the saved record. A meal occurrence is identified by the client, date, plan, plan version, and meal key, so one deterministic document exists at `client_meal_logs/{client}/days/{date}/plans/{plan}:{version}` with records keyed by meal ID. New plan versions never inherit or move saved records; historical records remain under their original plan/version path and stay readable for their Nepal date. Missing keys are Pending. A transaction records the first report and returns `status` and `already_recorded: false`; repeat requests return the original status with `already_recorded: true` without writing unless `edit: true` updates the same record. Each detailed record stores `client_id`, `plan_id`, `plan_version`, `meal_id`, `meal_name`, `tracking_state`, `adherence_status`, `note`, `photo_url`, `local_date`, `timezone`, `logged_at`, and `updated_at`. The server derives `meal_name` from the assigned plan, stores missing notes and photos as `null`, uses Firestore server timestamps for `logged_at` and `updated_at`, and preserves `logged_at` on edit. Each edit also appends an entry to the record's `history` array with previous and updated status, note and photo URL values plus a server-clock `edited_at` timestamp. GET returns the selected day's records with ISO timestamps. No migration is needed; older status-only records fall back to the legacy conversion.
* Flutter fetches the meal schedule on dashboard open, foreground resume, and date changes using the signed-in client's API session. A status save sends the plan ID and version, scheduled date, meal key, legacy status, adherence status, optional note and photo, and `edit` when updating. The dashboard shows the returned status only after the server confirms it and refetches the selected schedule. If a save cannot be confirmed, the previous status remains visible and the action can be retried. Writes affect only meal logs, not diet plan definitions.
* Message/conversation/task/payment destinations validate ownership/participants.
  Business-authorized administrators may read payment records.
* Admin client profiles return an explicit whitelist of business fields.
  Missing optional profile information stays absent; fictional birth dates,
  payments or client records are not generated.

The Express error boundary returns HTTP 403 with
`{"code":"permission-denied","error":"You do not have permission to access this feature."}`.
Permission matching follows Express's case-insensitive routes, optional trailing
slash and implicit `HEAD` handling. Captured record IDs retain their original
case. Each registered RBAC handler also checks its server-owned route policy;
an unconfigured handler fails closed before reading storage. Diet-plan reads
require the existing diet-plan permission before owner/assignment checks. Staff
need a current care-team assignment and the client's nutrition-record sharing to
read, publish or return a plan. Admins meet the same conditions to read a plan,
and can never publish or return one.
Dio consumers show a clear message and refresh current authority. Record denials
remain visible while other authorized panels, such as diet-plan tools, remain
usable.

## Live role changes

Role/status changes update the account and audit entry atomically. Every request
begun after the change reads the new account, even with the same old ID token.
Existing Firebase revocation checks still protect password-reset/signout sessions.

Flutter observes the self-only change signal and fetches the current account
through the revocation-aware API. Cached or locally pending signal snapshots
never authorize screens. A security change clears data cached for the
previous identity/role, closes dialogs, refreshes menus and redirects forbidden
screens to the new dashboard. Permission-denied responses refresh the account
without replaying the denied action when authority is unchanged. The existing
session observer also refreshes authority on resume and during its 30-second
foreground checks. Connection/verification failures display a retryable message
and hide protected content.

## Auditing

`audit_logs` is backend-owned and append-only to application users. Denied API
operations record an auto-generated ID, verified UID/current role when available,
attempted permission, resource, affected record ID, `DENIED`, server timestamp
and a bounded reason. Successful role/status/assignment changes record the actor,
target, previous/new values and a server timestamp in the same transaction.

No passwords, bearer tokens, raw URLs or request bodies are logged. Resource
names come from server policy, and credential-like record IDs are discarded.
If audit persistence
is unavailable, a denied API operation fails closed with 503.

Firestore rules deny ordinary direct writes to roles, business data and audits.
**Direct Firestore rule denials do not execute the Express audit writer.**
Production operators need a separate platform audit integration for those bypass
attempts, such as supported Firebase/Google Cloud audit-log exports, and must
verify coverage of their SDK/REST traffic. Firestore rules cannot create audit
documents as a side effect.
The custom audit collection covers requests through the application API.

## Deployment and migration

This implementation has been validated locally. Production role data, rules and
the backend must be deployed before the feature can be used against live data.
Create the default Firestore Native database with closed production rules before
running the migration. The Spark deployment gate below describes the external
hosting work required before public rollout.

1. Build the backend: `npm --prefix functions run build`.
2. With trusted server-side Firebase Admin credentials, preview migration:
   `node functions/scripts/migrate-rbac.cjs --project=fitnep-88908`.
3. Review the counts and invalid account IDs. Apply intentionally with the same
   command plus `--apply`. The migration preserves existing valid roles,
   creates missing account metadata and writes migration audit records.
   Invalid authoritative roles require operator review.
4. If no active admin exists, a trusted operator can bootstrap one existing,
   enabled Firebase account with `--apply --bootstrap-admin=<CEO_FIREBASE_UID>`.
   The script refuses bootstrap when an active admin already exists.
5. Deploy `firestore.rules` and the existing Firestore indexes using
   `firebase deploy --only firestore:rules,firestore:indexes --project fitnep-88908`.
6. Deploy the updated API and callable authentication helpers. To retain Spark,
   the existing Node serverless host can export the Express handler returned by
   `createFitnepApi()` from `functions/lib/api_factory.js`. Initialize it once
   per host instance and mount it at the configured API base URL. Firebase Admin
   credentials stay in that host's secret/managed-identity environment.
   Using Firebase Functions instead requires an eligible billing plan; the work
   here does not change billing or deploy live services.
7. Set Flutter's `API_BASE_URL` (or the corresponding dart-define configuration)
   to the deployed HTTPS API root. Retain the existing Google/OTP configuration.
8. Review care-team assignments after migrating roles. Legacy revision-zero
   assignments remain valid only for unchanged accounts. Renew assignments after
   a role/status change. Configure platform Data Access Audit Logs as described
   above, then perform a live account/device smoke test.

No destructive database reset is required. No service credentials belong in
Flutter assets or source control.

## Phase 1 review and Spark deployment gate (2026-11-22)

The live-project investigation confirmed the Android configuration targets the
active `fitnep-88908` project. Billing is disabled, the Firestore database list
is empty, no active `cloud.firestore` rules release exists, and the Cloud
Functions API is disabled. No external API URL is configured. Phase 1 changes
and tests do not create live accounts, deploy services, enable APIs or billing,
or supply a pretend backend URL.

Emulator builds open the dashboard for the signed-in user's role. Signed-out
users land on the demo entry. From the admin dashboard, open **Client accounts**
to test the client list. A Flutter regression verifies that every non-admin role is
denied before client-list data is requested. Production startup uses the welcome
route.

An approval-gated Spark rollout requires:

1. Choose the default Firestore database region, create it in production mode,
   and deploy the reviewed rules/indexes. Preview account migration with trusted
   credentials, review the real CEO UID, and apply only approved provisioning,
   role changes and care assignments. Ordinary users cannot choose roles.
2. Identify the user's existing external Node host and its eligible plan. Mount
   `createFitnepApi()` at a verified HTTPS root with server-side Firebase Admin
   credentials, current-account checks and audit persistence. Validate the
   chosen runtime; the package requests Node 22 but local emulators used Node 24.
3. Expose and validate the existing numeric OTP callable handlers on that host.
   `createFitnepApi()` alone does not mount them. Set both `SIGNUP_OTP_SEND_URL`
   and `SIGNUP_OTP_VERIFY_URL`, preserve the callable protocol, revocation checks,
   server-side OTP state, rate limits and Firebase email-verification update.
   Brevo credentials/hash secrets belong only in the host's secret store.
4. Replace Firebase-hosted workflow triggers with a trusted, idempotent external
   execution/retry mechanism for notifications and package payment activation.
   Mounting Express alone does not execute Firestore triggers. This host wiring
   remains deployment preparation work and must be tested before public rollout.
5. Review abuse protection, quotas, server monitoring and direct Firestore-denial
   logging. API denials already append safe audit records. Direct rule denials
   require platform logging coverage checks and an approved export pipeline;
   they cannot create custom audit documents from rules. Google documents that
   audit identity data can contain JWT header/payload, so exports to application
   audits must whitelist fields and omit that token data. Review any logging or
   export charges before enabling additional services.
6. Supply the verified `API_BASE_URL` and OTP HTTPS URLs as Flutter compile-time
   defines, rebuild the Android app, and verify real Google/email/OTP login and
   all four roles on the device. An `.env` file alone does not configure Flutter.

Firestore's documented free quota covers one database, 1 GiB stored data,
50,000 document reads/day, 20,000 writes/day, 20,000 deletes/day and 10 GiB
outbound/month. Live role reads, listeners and audit writes consume this quota.
Firebase-hosted Cloud Functions, TTL deletion, backups/PITR, restore and clone
features require billing. On Spark, OTP expiration is already enforced by code;
do not enable TTL. External hosting and Brevo have their own limits and charges,
and a provider's free tier must permit this business application.

Sources reviewed: [Firestore quotas](https://firebase.google.com/docs/firestore/quotas?hl=en),
[Functions deployment](https://firebase.google.com/docs/functions/get-started),
[TTL](https://firebase.google.com/docs/firestore/ttl?hl=en), and
[Firestore audit logging](https://docs.cloud.google.com/firestore/native/docs/audit-logging?hl=en).

## Support Chat escalation to the dietitian

Team decisions of 2026-12-24. The server enforces them inside the transaction of
every request (`SupportChatService.authorize` in `functions/src/support_chat.ts`;
`support_chat_escalation.ts`, `support_chat_escalation_state.ts`,
`support_chat_messages.ts`). Hiding something in the app is never the protection.

### Who can read a client's Support Chat

| Role | Access |
| --- | --- |
| Client | Their whole chat, also after withdrawing consent, and the reason of the latest escalation. |
| Assigned support staff | The whole chat while `share_support_chat` is on. Meal photos also need `share_meal_photos`. |
| Currently assigned dietitian | One open escalation only (below). |
| Admin | Never, also when on the client's care team: no `use_support_chat` permission, and the service refuses the role. |

Every request needs an active account with the current role revision. Staff and
dietitians also need the current assignment and the client's privacy policy
acceptance. A dietitian needs all of this as well:

- `share_support_chat` is on and the client agreed to the current wording;
- staff have an open escalation (`escalated` or `in_progress`) to this dietitian.

They then see the reason staff wrote, the client text messages staff selected,
the client's direct replies to them, and their own messages. They never get
staff messages, other client messages, photos, files, message counts, or
earlier escalations. A quote of a message outside that set is left out. Each
shared message carries the escalation's ID: dietitian reads query by the ID of
the open escalation and check the message type and sender again.

The older `GET /conversations/:id` and `GET /messages/:id` routes refuse Support
Chat records, and Firestore rules deny direct access to `conversations` and
`privacy_preferences`.

### Consent version

- `share_support_chat` is off by default; a missing value reads as off.
- The wording in force is version 2: `supportChatConsentVersion` in
  `functions/src/privacy_preferences_repository.ts` and in
  `lib/model/shared/support_chat_text.dart`. An app test compares the two. Raise
  both when the wording changes what is shared or with whom.
- Agreeing means `PATCH /privacy/preferences` with `share_support_chat: true` and
  `support_chat_consent_version: 2`. Any other version, or a version without
  `share_support_chat: true`, is 400 and saves nothing.
- `share_support_chat: true` alone, as older app versions send it, turns on
  support staff access only. Sharing saved before versions existed counts as the
  earlier wording.
- Until the client agrees, the dietitian is refused and escalating is 409
  `escalation-consent-required`. The client's chat state carries
  `consent_update_required`, and the app asks them to review the change.
- Turning sharing off removes the agreed version. Turning it on again needs a new
  agreement.

### Escalating

`POST /support-chat/:clientId/escalation/escalate`, assigned staff only:

- `reason` (1–1000 characters) and optional `message_ids`: at most 20 different
  text messages sent by this client. Any other message refuses the whole request
  (400). Without `message_ids` only the reason is shared.
- 409 `escalation-active` while one is open for the current dietitian.
- The dietitian and the client each get a notification, without the reason or any
  message text. Both are saved in the same transaction as the escalation. If they
  cannot be saved, nothing is escalated, no message is shared and no access opens.
- The client reads the reason, the number of selected messages and the status in
  Support Chat (`GET /support-chat/:clientId/escalation`).

### Opening

The dietitian's first read of the messages, or
`POST /support-chat/:clientId/escalation/in-progress`, moves a new escalation to
`in_progress`, adds an `escalation_audit` record without the reason and notifies
the client, in one transaction. Repeating it changes nothing. Only the current
dietitian of an open escalation can do this.

"Staff support history" (`/dietitian/staff-support`) lists the same open
escalations as "Escalated requests" and opens them read-only with a search by
word and date. It gives no access beyond the open escalation.

### Managing messages

In Support Chat, clients and assigned staff can long-press a message to open its
actions. The sender can edit text for five minutes from the server's send time.
"Delete for me" hides a message from the caller's own view only, at any time.
No role can delete a message for everyone, read or unread, in the app or through
the server (owner decision 2026-12-24, confirmed 2026-12-28). This also covers
attachments and meal photos. The `delete` action is refused before anything is
read or written: 400 for clients and staff, 403 for dietitians and admins.
Messages deleted for everyone before this change stay hidden.
Hiding never changes the message or the meal-photo record itself, and a meal
photo stays visible to everyone else who may see it.
Staff inbox archive, mute and clear settings are personal. Clear chat hides all
earlier messages for the caller and leaves later messages visible.

The server checks permissions and the edit time in the same transaction as the
change. It keeps the original message and sequence for auditing and retries.
Audit entries record identifiers and the action, without message content.
Legacy delete routes still return 404 and Firestore rules deny direct writes.

### Ending

- `resolved`: the dietitian resolves it with a summary. Their access to the
  messages, reason and escalation record ends at once. The client is notified.
- `closed`: the client turned sharing off (`consent_withdrawn`), or the assignment
  changed to another or no dietitian (`dietitian_changed`). Both assignment routes
  do this. The closure is saved in the same transaction as the change, or neither
  is saved. No separate notification is sent.
- A resolved or closed escalation never reopens, also not after agreeing again or
  assigning the same dietitian again. Staff create a new one and select the
  messages again. The client's chat history is always kept.

### Audit

| Event | Contains |
| --- | --- |
| `chat.escalated` | Staff member, client, dietitian and the selected message IDs |
| `chat.escalation_resolved` | Dietitian and client |
| `chat.escalation_closed` | Who made the change, client, dietitian; status is `consent_withdrawn` or `dietitian_changed` |
| `privacy.updated` | The choice, on or off, and the version agreed to |

They are saved in the same transaction as the change and never contain the reason,
the summary or message text. The reason and summary are stored in the
conversation's `escalation_audit` records, which only the server reads.

### Dietitian Dashboard (US57)

US57 must read Support Chat only through these routes;
`GET /support-chat-escalations` lists the dietitian's open escalations. It must
not query `conversations` or their messages itself, show the whole conversation,
or show anything the dietitian could not open here, including counts and
resolved or closed escalations.

On the dietitian Home, "Support concerns" shows only the number of open concerns,
how many are new or have an unread reply, and how long the oldest has waited:
never a client's name, the reason or a message. A concern has no due time, so the
app never calls one overdue. The list is read again when the dietitian returns to
Home from "Escalated requests" or reopens the app, and after pull to refresh.

Unread replies:

- `has_unread_reply: true` is sent with an open escalation, to its current
  dietitian only, while the client's latest direct reply has not been on their
  screen. It does not say which reply or how many. Staff and clients never
  receive it.
- It comes from the private `dietitian_unread_reply` field of the conversation
  (escalation ID and message ID, no text). Only the server uses it, and it is
  separate from the read marks of staff. Other client messages never set it.
- It is removed when the dietitian has seen that reply and when the escalation is
  resolved, closed or replaced. One left from another escalation never counts.

Routes (dietitian only; each checks the signed-in account again and sends
`Cache-Control: no-store`):

| Route | Permission | Returns |
| --- | --- | --- |
| `GET /dietitian/dashboard-summary` | `view_dietitian_dashboard` | Five counts; `intakes_to_review` is new |
| `GET /dietitian/pending-intake-reviews` | `view_assigned_client_records` | Client ID, name, submission time and intake version, 25 a page, longest waiting first; `after` takes the returned `next_cursor` |
| `GET /dietitian/task-summary` | `view_dietitian_dashboard` | The Nepal date and counts of the person's own finished work, today and this month so far |

- US57 adds no permission. `/dietitian/intake-reviews` in the app needs
  `view_assigned_client_records`.
- An intake waits for review while its status is `submitted`: not yet reviewed
  and not sent back for information. The count and the list use the same check,
  and only for current assignments with privacy acceptance and nutrition sharing.
  Neither reads intake answers.
- The list writes one `health.read` event for each client on the page. Each
  summary writes one `dashboard.summary_viewed` event without client IDs.
- The task summary counts intake reviews (reviewed or sent back, once per intake
  version), completed consultations, completed follow-ups and plans sent for
  staff review (once per plan). It is the person's own work, so a client who has
  since moved to another dietitian still counts. Support concerns are never
  counted.

### Deployment order

Deploy the backend before the app. The earlier backend answers 400 to
`support_chat_consent_version`, so clients of the new app could not turn sharing
on. An older app works with the new backend, but its clients cannot agree to the
new wording, so nothing can be escalated for them.

For US57, deploy the three new Firestore indexes first and wait until they are
ready, then the backend, then the app. Not deployed as of 2026-12-25.

### Known limitations

- An escalation left open from before version 2 becomes readable to its dietitian
  once the client agrees.
- Clients can also read the reason of their latest escalation if staff wrote it
  before clients could see it.
- Staff can select only messages already loaded in the chat.
- "Escalation history" shows a dietitian only the open escalation.
- Opening the escalation list, an escalation's details or its history writes no
  audit event; reading the chat does (`chat.read`).
- A client message has one read receipt, shared by staff and dietitian.

## Water, goals and badges

| Route | Permission | Who |
|---|---|---|
| `GET /clients/:id/water-intake` | `view_own_water_intake` | the client |
| `POST /clients/:id/water-intake`, `.../undo` | `log_own_water_intake` | the client |
| `GET /clients/:id/engagement` | `view_client_dashboard` | the client |
| `GET`, `PUT /dietitian/assigned-clients/:id/water-target` | `manage_client_water_targets` | the assigned dietitian |

- Clients reach only their own records. Staff, dietitians and admins cannot read
  a client's water, goals, streak or badges. The dietitian needs the current
  assignment, the client's privacy acceptance and `share_nutrition_records`.
- The server decides every date and time (Nepal). A request holds only
  `amount_ml` (1 to 10,000) and a `request_id`; an older app may still send
  `date`, which must be today. The same `request_id` never adds water twice, also
  after midnight; with another amount it is refused (409 `request-conflict`). At
  most 100 entries a day, undone ones included.
- Undo takes back only today's latest entry (409 `not-latest` otherwise). The
  entry stays stored with `voided_at` and leaves every total.
- A target change needs the current `revision` (409 `target-changed`), starts the
  next Nepal day and is kept in `history`. Past days keep their own target.
- `client_engagement` is written only by the server, in the same transaction as
  the meal, water or undo that caused it. A day's result is stored, so a later
  plan change, hidden plan or expired membership never changes past days. Each
  badge is one document, so it is awarded once. Only undoing water on the day it
  was earned can reverse it, and never Meal Champion, which water does not cause.
- Firestore rules deny every direct read and write of `client_water_intake`,
  `client_water_targets` and `client_engagement`.
- Audit: `water_target.updated`, `water_intake.undone`, `achievement.awarded` and
  `achievement.reversed` hold identifiers only, never amounts. Reads write
  `health.read`.
- Deploy the backend and rules before the app. No new Firestore index is needed.

## Daily step goal

| Route | Permission | Who |
|---|---|---|
| `GET /clients/:id/step-goal` | `view_own_client_records` | the client |
| `PUT /clients/:id/step-goal` | `collect_own_records` | the client |

- Only the client reads or changes their goal. Other clients, staff, dietitians and
  admins get 403, also while `share_activity_data` is on. Turning that choice off
  never stops the client from managing the goal.
- A change needs an active account, the current privacy acceptance and the current
  `revision` (409 `goal-changed`). Sending the saved goal again changes nothing.
  Goals are whole numbers from 500 to 50,000; without one `goal_steps` is null.
- The server decides the date (Nepal). A goal applies from today.
  `client_step_goals/{clientId}` holds the current goal and `history/{date}` the last
  goal set on each day it changed. The goal of any day is the newest history entry
  with `effective_from` on or before it; earlier entries are never rewritten.
- Firestore rules deny every direct read and write of `client_step_goals`.
- Audit: `step_goal.updated` holds identifiers and the revision, never the number.
  Reads write `health.read`.
- Deploy the backend and rules before the app. No new Firestore index is needed.

## Daily step history

US47 Unit 2A (backend) and Unit 2B (client app), both complete and not deployed. The server
decides every rule below. Code: `functions/src/activity_days.ts`.

Validated with automated tests on 2026-12-30, together with the step goal and the merged Health
Connect code:

- Backend type check and build passed. Unit tests: 411 of 411. Emulator suite: 519 passed,
  0 failed, 2 skipped. Roles suite: 150 of 150, including those 2. Package emulator suite:
  13 of 13.
- Flutter formatting (725 files) and analysis are clean, 1,943 of 1,943 tests passed, and a
  debug APK was built.
- Outstanding: testing on a physical phone, a release build and running the `integration_test`
  files. Details: `docs/DEVELOPMENT_LOG.md`.

| Route | Permission | Who |
|---|---|---|
| `GET /clients/:id/activity-days?from=&to=` | `view_client_records` | the client; the assigned dietitian and staff while activity is shared |
| `PUT /clients/:id/activity-days` | `collect_own_records` | the client |
| `DELETE /clients/:id/activity-days` | `collect_own_records` | the client |

Three separate things:

- **Stored history:** the client's own daily totals, kept until the client deletes them.
- **Sharing consent** (`share_activity_data`): only decides whether the care team can
  read that history. It never starts, stops or deletes storage.
- **Step goal** (Daily step goal): private to the client, never part of this history,
  never shared and not removed when the history is deleted.

Access:

- The client uploads and reads their own history with sharing on or off. Uploading needs
  an active account and the current privacy acceptance.
- The assigned dietitian and assigned staff can read while sharing is on, the assignment
  is current and the client has accepted the current policy. With sharing off they get
  403 `activity-sharing-required`. They can never upload or delete.
- Admins are always refused, even on the care team, for this history and for the old
  `activity-data` records (`careTeamOnlyHealthCategories`). Other clients and unassigned
  staff or dietitians are refused too.
- **Withdrawal** applies to the next read and deletes nothing. Data already on a
  viewer's screen cannot be recalled. Turning sharing on shows earlier days too.
- **Reassignment** ends the former care team's access at the next read and opens it to the
  new team while sharing is on.
- **Inactive accounts:** an inactive client cannot read, upload or delete, and the care
  team cannot read that client's history. An inactive staff member is refused. The
  history is kept.
- **Direct Firestore access** to `client_activity_days` is denied to every role.
  Responses use `Cache-Control: no-store`.

Storage:

- `client_activity_days/{clientId}/days/{YYYY-MM-DD}` holds one total per Nepal day:
  `client_id`, `date`, `steps`, `observed_at`, `source`, `readings` (the newest reading of
  each app installation), `revision`, `generation` and `updated_at`. The API never returns
  the readings, source, revision, generation or times.
- The parent `client_activity_days/{clientId}` exists only after a deletion and holds
  `client_id`, `generation` and `deleted_at`, never steps. Without it the generation is 0.
  A day counts only when its `generation` equals the parent's.
- No new Firestore index is needed.

Upload (`PUT`):

- The body has `installation_id` (8 to 64 letters, digits, `_` or `-`, starting with a
  letter or digit) and 1 to 31 `days` of `date`, `steps` (0 to 200,000) and `observed_at`
  (ISO time with its offset). Dates run from 30 days ago to today in Nepal. A reading
  cannot be older than the start of its Nepal day or more than 5 minutes ahead of the
  server. Unknown fields and repeated dates are refused. One invalid day refuses the
  whole request (400).
- `steps` is the day's whole total, never an amount to add, so a repeat cannot raise it.
- Each day answers with a `status`: `saved`; `unchanged` (the same reading again);
  `ignored_older` (that installation already sent a newer one); `ignored_deleted`;
  `ignored_limit` (a sixth installation on one day).
- An installation's newer reading replaces its older one, also when it is lower (a
  correction). Two totals read at the same moment: the higher one stays.
- Several installations: the day's total is the highest one, never the sum.
- Uploads run in transactions. When too many collide, the answer is 503 `activity-busy`:
  nothing was saved and sending the same request again is safe.

Read (`GET`):

- At most 90 days, none after today. Every date is listed. `steps` is null when nothing
  was saved and 0 only for a recorded zero.
- `in_progress` marks today. `complete` means the total was read after the day ended;
  `false` on a past day can be a real but unfinished total.

Permanent deletion (`DELETE`):

- Removes the client's whole daily history and returns `deleted` and `deleted_days`. The
  first commit raises the parent's `generation`, which hides every earlier day from all
  readers at once. The documents are then removed in pages of up to 300. If that is
  interrupted (including a 503), sending `DELETE` again removes the rest. Repeating it is
  safe.
- Old uploads cannot bring the history back: days before the deletion's Nepal date stay
  closed for good, and the day of the deletion starts again only from a reading made after
  it.
- It keeps the step goal, the old undated `activity-data` records and the audit entries,
  which hold no dates or step counts.
- **It does not need the current privacy policy** (owner decision 2026-12-29). The hosted
  server checks acceptance on every other client request; `http_app.ts` skips only that
  check, and only for this route and method. Sign-in, an open hosted session, the login
  lock, an active account, the client role and ownership are still required. Hosted `GET`
  and `PUT` still need the current policy.
- A normal hosted session cannot be started or extended without the current policy and ends
  after its idle time (15 minutes by default). A client who has not accepted can delete
  while an earlier session is still open, or with a deletion-only session (below).

Deletion-only session (hosted server, owner decision 2026-12-29):

- `POST /sessions/step-history-deletion` (empty body, no query) gives a signed-in client who
  has **not** accepted the current policy a session for one request:
  `DELETE /clients/:id/activity-days` on their own ID.
- Needed to start it: a valid sign-in made in the last 15 minutes, a verified e-mail, no
  pending password change, no login lock, an active account and the client role. Staff,
  dietitians and admins get 403. So does a client who accepted the current policy: they use
  their normal session.
- It lasts 5 minutes, at most one per sign-in. Asking again returns the same session with the
  same end time. After it ends, only a new sign-in can start another. Nothing extends it or
  turns it into a normal session. It can be used again while open, so a lost answer is safe
  to repeat.
- It travels in its own header, `X-FitNEP-Deletion-Session`, and lives in its own collection,
  `platform_deletion_sessions`, closed to direct Firestore access. The server reads that
  header only for this route and method. Everywhere else, and in the normal session header,
  it is worthless.
- Sign-in, lock, account, role and expiry are checked again on the delete itself, and the
  route still checks ownership. Signing out of the normal session closes it too.
- Starting one writes the audit event `session.started` with status `deletion_only`, without
  the session ID.

In the app (Unit 2B); hiding something there never replaces the checks above:

- The client reads their history on `/client/health-data/step-history`, inside
  `RouteAccessGate` with `view_own_client_records`. Sharing is changed only in Privacy
  preferences.
- The client deletes it from that page with the normal session, or from the privacy step with
  the deletion-only session when they have not accepted the current policy. Both need a tick
  and a separate button, only ever name the signed-in client, and report success only after
  the server's confirmation.
- Only the signed-in, active client reads the phone's Health Connect data and sends it
  through `PUT`, always for their own ID. Staff, dietitians and admins never do, whatever is
  stored on the phone.
- It needs Android's permission and the client's own choice to connect, which is kept per
  account on that phone. Another client who signs in there has to connect too. If both do,
  both accounts save the same phone's steps.
- Disconnecting stops reading and sending. It is not a deletion and not a sharing choice:
  saved history and `share_activity_data` stay as they are. Turning sharing off does not stop
  saving either.
- Health Connect readings and where they go:

  | Reading | Shown in the app | Sent to FitNep |
  |---|---|---|
  | Steps | the client | yes, as whole-day Nepal totals (`PUT`) |
  | Activity minutes, distance, active calories | the client | no, they stay on the phone |

  `PUT` refuses unknown fields, so it cannot store the last three. With no copy on the server,
  the care team cannot read them, whatever the client shares.
- Daily Activity is `/client/activity`, inside `RouteAccessGate` with
  `view_own_client_records`, which only the client role has. It shows the signed-in client's
  own phone readings and calls no route of its own.
- Admins are not offered "Device activity" on the records page.
- Assigned dietitians and staff may read shared totals through `GET`, but the app has no
  screen for it yet. "Device activity" shows them only the old undated records.

Old upload:

- `POST /clients/:id/records/activity-data` is closed for the client: 410
  `activity-upload-closed`. Everyone else gets 403. Old records have no activity date:
  they stay readable there under the same sharing rule and are never converted or added
  to daily totals.

Also:

- The numbers are what the client's app reports. The server cannot confirm that they come
  from Health Connect. The app sends only what it read there, and never mock data.
- Audit: `activity_days.updated` (only when something was saved) and
  `activity_days.deleted` hold identifiers only. Reads write `health.read`.
- Release warnings for policy version 3: `docs/PROJECT_CONTEXT.md` (US47).

## Staff shift schedule (US56)

Admins manage the schedule with `manage_staff_shifts`. No other role has it and
no staff grant adds it. A shift gives no access to any client: client records
still need the current care team and the client's consent.

| Shift | Nepal time |
|---|---|
| `morning` | 7:00 AM – 3:00 PM |
| `evening` | 3:00 PM – 10:00 PM |
| `night` | 10:00 PM – 6:00 AM the next day |

| Route | Purpose |
|---|---|
| `GET /admin/staff-shifts?from=&to=&staff_id=` | Scheduled shifts by start date, at most 31 days |
| `POST /admin/staff-shifts` | Create: `staff_id`, `date`, `shift_type`, `request_id`, optional `confirm_second_shift` |
| `PATCH /admin/staff-shifts/:id` | Edit: `staff_id`, `date`, `shift_type`, `revision`, optional `confirm_second_shift` |
| `POST /admin/staff-shifts/:id/cancel` | Remove: `revision` |
| `GET /staff/shifts?from=&to=` | Staff only, read-only team schedule, at most 31 days |

- `staff_shifts/{id}` holds one person's shift. `date` is the Nepal date it
  starts, and the server works out `starts_at` and `ends_at`.
- `staff_shift_slots/{date}_{type}_{staffId}` stops the same person having the
  same shift twice, also when two admins save at the same moment.
- Only active staff accounts can be scheduled. A finished shift cannot be
  created. From its start, a shift can no longer be edited or removed, and
  neither can one the staff member has already checked in to (early check-in).
- Shifts never overlap each other or an attendance exception for the same
  person. A second shift on the same Nepal date needs `confirm_second_shift:
  true`; without it the answer is 409 `second-shift-confirmation`. The shift
  stores `second_shift`, and its audit event has status `second_shift_confirmed`.
  An exception on that date is not a shift and needs no confirmation.
- `staff_schedule_locks/{staffId}` is read and written by every change that adds
  time to one person's schedule, so two admins cannot save overlapping time.
- Removing a shift marks it `cancelled`; the record is kept.
- Repeating a create with the same `request_id` saves one shift. An edit or
  removal needs the current `revision`.
- Conflicts are 409 with `shift-duplicate`, `shift-changed`, `shift-cancelled`,
  `shift-started`, `shift-ended`, `second-shift-confirmation`, `shift-overlap`,
  `attendance-started` or `request-conflict`. A missing shift is 404
  `shift-not-found`.
- In the app, admins use "Staff shifts" (`/admin/staff-shifts`), behind
  `manage_staff_shifts`. It offers a change only while the server says
  `can_change`, and picks staff from `GET /admin/users?role=staff`.
- Changes write `staff_shift.created`, `.updated` and `.cancelled` audit events
  with the admin, shift ID, revision and staff IDs.
- Apps cannot read or write these collections directly (Firestore rules).
- `GET /staff/shifts` needs `view_staff_dashboard`, which only staff have, so
  staff gained no permission. Each shift has only `id`, `staff_name`, `is_own`,
  `date`, `shift_type`, `starts_at` and `ends_at`. Removed shifts and people
  without an active staff account are left out.
- Both lists filter by the Nepal date a shift starts. To include a night shift
  still running after midnight, ask from the day before.
- 6:00–7:00 AM has no shift. An admin designates cover for it; the API has no
  way to record that yet.

## Staff attendance (US56)

Staff record their own attendance with `record_own_attendance`; admins review
everyone's with `review_staff_attendance`. Each permission belongs to one role
only, and no optional staff grant adds the admin one. Attendance gives no access
to any client. Every time is the database server's clock (the transaction's read
time); a time sent by the app is refused.

| Route | Who | Purpose |
|---|---|---|
| `GET /staff/attendance?from=&to=` | Staff | Own shifts, exceptions and attendance, at most 31 days, plus `open_attendance` |
| `POST /staff/attendance/check-in` | Staff | `shift_id` or `exception_id` (own only) |
| `POST /staff/attendance/:id/check-out` | Staff | Own open attendance, empty body |
| `GET /admin/staff-attendance?from=&to=&staff_id=&state=` | Admin | Every scheduled shift and held exception in the range, with its attendance |
| `GET /admin/staff-attendance/review` | Admin | Missing checkouts and extra hours awaiting a decision, at any date |
| `GET /admin/staff-attendance/:id/history` | Admin | One record (`attendance`) with every change made to it (`history`, oldest first). Read-only |
| `POST /admin/staff-attendance/:id/resolve-checkout` | Admin | `revision`, `staff_reason`, optional `internal_note`, and `finish_time` (with time zone) or `finish_unverified: true` |
| `POST /admin/staff-attendance/:id/extra-hours` | Admin | `revision`, `decision` (`approve` or `reject`), `staff_reason` (required to reject), optional `internal_note` |
| `GET /admin/attendance-exceptions?from=&to=&staff_id=` | Admin | Exceptions by start date |
| `POST /admin/attendance-exceptions` | Admin | `staff_id`, `starts_at`, `ends_at` (with time zone), `staff_reason`, optional `internal_note`, `request_id` |
| `POST /admin/attendance-exceptions/:id/revoke` | Admin | `revision` |

Rules:

- Check-in is allowed from 30 minutes before the scheduled start until the
  scheduled end, for the person's own scheduled shift or approved exception
  only. Someone else's is 404. Without either, nobody can check in.
- Arrival: before the start is `early`; from the start through 10:00 after it
  `on_time`; later `late` (with `late_seconds`). Times count in whole seconds.
- One open attendance per person (`staff_attendance_open/{staffId}`): a second
  check-in, also for a back-to-back shift, is 409 `attendance-open` until the
  first is checked out or resolved by an admin.
- Staff check out themselves until four hours after the scheduled end. After
  that the record is a missing checkout (`state: missing_checkout`, worked out
  when read; there is no background job) and only an admin can settle it. No
  checkout time is ever filled in by itself.
- Figures, in seconds: `scheduled`, `actual`, `early` (before the start),
  `within_shift`, `extra` (after the scheduled end), `late` and `left_early`.
  early + within + extra = actual. Early time never counts as extra.
- Every second of `extra` creates a pending extra-hours request
  (`extra_hours.status: pending`). An admin approves or rejects the whole
  amount; nothing is approved automatically.
- Resolving a missing checkout: either a verified finish time (after check-in,
  not in the future and not more than four hours after the scheduled end), or
  "could not be verified", which stores no time and counts no hours. A reason is
  always required. An admin may correct their own entry later; a staff
  check-out is never changed. Each correction cancels any extra-hours decision,
  and the new extra time waits again.
- `staff_attendance/{id}/history/{revision}` keeps every step (check-in,
  check-out, resolution, correction, decision) with the values it replaced, who
  made it (ID, name and role) and both reasons. Check-in times are never changed.
  Only admins can read it, one record at a time.
- Attendance IDs are `shift_<shiftId>` or `exception_<exceptionId>`, so the two
  sources never collide, and a repeated check-in or check-out returns the saved
  record.
- Exceptions (`staff_attendance_exceptions/{id}`) are approved before the work:
  for one active staff member, at most 12 hours, ending in the future and
  starting within 31 days, never overlapping their shifts or other exceptions.
  The same check-in, lateness, check-out, missing-checkout and extra-hours rules
  apply, measured from the exception's own times. An exception allows one
  check-in (`used`) and can be revoked only before that.
- Staff never see another person's attendance or staff IDs. Admin answers add
  staff names, decisions and notes.
- Two reasons, each up to 500 characters: `staff_reason` is shown to the staff
  member it concerns (on `extra_hours`, `resolution` and, for their own
  exception, the list item); `internal_note` is in admin answers only. Staff see
  what was decided and when, but not which admin decided.
- Records saved before the two were separated have one `reason`. It stays
  admin-only: staff get `staff_reason: null` and admins get it as
  `internal_note`. Those records are not rewritten. A request that still sends
  `reason` is refused (400), because its visibility would be unclear.
- The admin's name is saved with each decision (`decided_by_name`, `by_name`,
  `created_by_name`, `revoked_by_name`, `actor_name`), so a later rename does not
  change it. Older decisions use the account's current name, or null.
- Conflicts are 409: `check-in-not-open`, `check-in-closed`, `shift-cancelled`,
  `exception-unavailable`, `attendance-open`, `attendance-closed`,
  `check-out-closed`, `checkout-not-missing`, `attendance-changed`,
  `extra-hours-not-pending`, `attendance-exception-overlap`, `exception-used`,
  `exception-changed`, `request-conflict`. Missing records are 404
  `attendance-not-found`, `shift-not-found` or `exception-not-found`.
- Audit events (identifiers, revision, staff ID and an outcome status; never
  reasons): `attendance.checked_in` (arrival), `.checked_out`,
  `.checkout_resolved` (`finish_verified` or `finish_unverified`),
  `.extra_hours_approved`, `.extra_hours_rejected`,
  `attendance_exception.created`, `.revoked`.
- Apps cannot read or write these collections directly (the Firestore rules
  deny everything not listed).

## Verification

* `flutter analyze --no-pub`: clean.
* `flutter test --no-pub`: **136 passed**, including the admin-entry regression.
* Backend TypeScript production compilation and test typecheck: passed.
* Backend API/Firestore/workflow and real callable revocation regression suite:
  **67 passed**. This includes the **55** unit/API/policy tests and the live
  local emulator integrations; these counts must not be added twice.
* Dedicated Firebase RBAC, role-change, record-ownership, audit-redaction,
  migration and serverless-adapter integration suite: **16 passed**.
* Package catalog/payment activation emulator suite: **11 passed**.
* Real password-reset/callable revocation emulator regression: **1 passed**,
  included in the 67-test suite.
* Real Firebase Auth/Firestore emulator suites exercise unchanged-token role
  changes, record ownership, consent, direct security-rule attacks, serverless
  adapter parity and migration/first-admin safeguards.
* The earlier Android debug APK build succeeded; output:
  `build/app/outputs/flutter-apk/app-debug.apk`.
  Phase 1 did not rebuild/configure the device APK or perform a live rollout.
* Package tests run in their own Node process, as in the existing package test
  script. Combining them with suites that delete the default Firebase Admin app
  caused a fixture collision; the separate final runs all passed.

The standard emulator command is:
`firebase emulators:exec --only auth,firestore --project demo-fitnep --non-interactive "npm --prefix functions run test:rbac:emulator"`.
During this task, existing emulators were preserved and isolated ports were
configured in the ignored local file
`.dart_tool/rbac-emulators/firebase.json`.
Phase 1 compiled tests into the ignored
`functions/.test-build/phase1-authorization-20261122` without deleting earlier
output, and used `.dart_tool/rbac-emulators/functions.json` for local trigger and
callable checks. No emulators remained running after the checks.

Live host deployment, platform audit-log configuration, live account migration
and device sign-in validation remain deployment steps, not emulator results.

## Created files (23)

- `functions/scripts/migrate-rbac.cjs`
- `functions/src/account_service.ts`
- `functions/src/api_factory.ts`
- `functions/src/endpoint_access.ts`
- `functions/src/rbac_http.ts`
- `functions/test/rbac_emulator.test.ts`
- `functions/test/rbac_policy.test.ts`
- `lib/viewmodel/authorization/authorization_refresh.dart`
- `lib/model/authorization/role_permissions.dart`
- `lib/repo/admin/admin_datasource.dart`
- `lib/repo/admin/admin_remote_datasource.dart`
- `lib/repo/authorization/authorization_repository.dart`
- `lib/model/authorization/account.dart`
- `lib/viewmodel/authorization/account_session.dart`
- `lib/view/authorization/pages/assigned_clients_page.dart`
- `lib/view/authorization/pages/client_records_page.dart`
- `lib/view/authorization/pages/profile_page.dart`
- `lib/view/authorization/pages/user_management_page.dart`
- `test/support/denied_permission_repository.dart`
- `test/support/empty_notifications.dart`
- `test/widgets/role_authorization_test.dart`
- `docs/rbac.md`

## Modified files (43)

- `docs/signup.md` (Spark deployment/TTL guidance only)
- `firestore.rules`
- `functions/package.json`
- `functions/src/auth.ts`
- `functions/src/authorization_policy.ts`
- `functions/src/demo_server.ts`
- `functions/src/domain.ts`
- `functions/src/firestore_private_records_store.ts`
- `functions/src/http_app.ts`
- `functions/src/index.cjs`
- `functions/src/index.ts`
- `functions/src/notification_service.ts`
- `functions/src/nutrition_record_access_service.ts`
- `functions/src/package_membership_service.ts`
- `functions/src/package_service.ts`
- `functions/src/privacy_preferences_service.ts`
- `functions/src/purchase_service.ts`
- `functions/src/signup_email_codes.ts`
- `functions/test/firebase_emulator_security.test.ts`
- `functions/test/auth-emulator.test.cjs`
- `functions/test/notification_security.test.ts`
- `functions/test/package_emulator.test.ts`
- `lib/view/routes/app_router.dart`
- `lib/view/routes/app_routes.dart`
- `lib/view/routes/route_access_gate.dart`
- `lib/repo/shared/api_client.dart`
- `lib/repo/shared/api_client_provider.dart`
- `test/support/admin_local_datasource.dart` (sample data for tests only)
- `lib/model/admin/client_model.dart`
- `lib/repo/admin/admin_repository_impl.dart`
- `lib/model/admin/audit_log_entity.dart`
- `lib/model/admin/client_entity.dart`
- `lib/viewmodel/admin/client_list_controller.dart`
- `lib/viewmodel/admin/client_profile_controller.dart`
- `lib/view/admin/pages/audit_log_page.dart`
- `lib/view/admin/pages/client_profile_page.dart`
- `lib/view/admin/widgets/audit_log_tile.dart`
- `lib/view/authentication/widgets/password_reset_session_observer.dart`
- `lib/view/client/pages/client_home_page.dart`
- `test/app/routes/app_router_notification_test.dart`
- `test/features/admin/view/pages/client_list_page_test.dart`
- `test/widgets/authentication_flow_test.dart`
- `test/widgets/signup_flow_test.dart`

Generated build output and the ignored local emulator configuration are outside
this source/test/documentation manifest.
