# FitNEP project context

Last updated: 2026-12-07

## Repository state

- Branch `barsha`, HEAD `d73c146`, 39 commits ahead of `origin/barsha`
  (not pushed). Three stashes exist and must be kept.
- Large uncommitted body of work (backend onboarding gate, intake UX, meal
  types, connection handling, demo tooling) plus Phase 1–4 UI changes.
- **No commits until all development is finished.** A verified nine-group
  commit plan was prepared on 2026-12-07 and is kept for reference only; it
  will be regenerated at the end.
- Do not commit: `.scratch_emulators/`, the two `firebase-export-*` folders,
  `US-20-reference/`.

## Product

| Role | Main features |
|---|---|
| Client | Sign-up and email verification, packages and manual payment proof, onboarding tracker, health intake (drafts, versions), consultations (view), diet plans, notifications, privacy preferences |
| Dietitian | Assigned clients, client records, intake review, catalogue and 15-day plan editors, plan history, consultation scheduling |
| Admin | Staff accounts, users and roles, client accounts, packages, payment approvals, audit logs, plan approval and publishing |
| Staff | Generic staff workspace |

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
| 5 | Whole-app hardening, split into 5A–5F | 5A and 5B done and owner-approved (tested on Android). **5C done** (2026-12-08), awaiting the owner's review and phone testing. 5D starts only when approved; 5E/5F need separate scope approval |

Backend-dependent features that need separate approval (not in Phases 2–5
unless approved): chat, steps/water/sleep tracking, client self-booking of
consultations, PDF download of plans (owner declined for now), a client
"update weight" action, and full dietitian profiles (only the three
approved names are shown until profile content is supplied).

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

## Phase 5C (remaining screens and status badges) summary

- Owner decisions D1–D6 (2026-12-08): unread badges on the client,
  dietitian and admin Notifications tabs; backend source marker so only
  real payment records open from admin payment history; confirmed
  sign-out on the admin Clients tab (shortcuts kept); status colour rules
  (inactive account danger, switched-off package neutral, draft plan
  neutral, role chips brand); staff dashboard left for 5D; sentence-case
  wording.
- Shared: `lib/view/shared/status_badges.dart` (one tone per status),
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

- Staff have no tab bar or badge yet (5D).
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
- Staff keep the plain profile layout without a tab bar until Phase 5D.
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
  `lib/view/admin/widgets/admin_bottom_navigation.dart`): Home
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

- No cross-client queue of plans awaiting review (D3); admins still open
  plan review from each client profile, or from a plan notification when
  they are on the care team.
- No admin-wide consultation agenda (no backend endpoint); consultations
  are managed on each client profile.
- The client list header still shows "x of y clients" from the existing
  client loader (pre-existing behaviour, unchanged).
- Staff accounts and package management pages were not added to the
  320 px / 2× text layout test (they need extra repository fakes).

## Phase 3 (dietitian) summary

- Five dietitian tabs (`DietitianTab` in
  `lib/view/dietitian/widgets/dietitian_bottom_navigation.dart`): Home
  `/dietitian/home`, Clients `/dietitian/assigned-clients`, Agenda
  `/dietitian/consultations`, Notifications `/notifications`, Profile
  `/account/profile`. The bar appears only for the dietitian role; staff
  and admin pages are unchanged.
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

## Verification baseline (2026-12-08, after Phase 5C)

- `flutter analyze`: no issues. `flutter test`: 440 passed, 0 failed.
- Backend unit tests: 164 passed, 0 failed.
- CI format check: passes (333 files, 0 changed).
