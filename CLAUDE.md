# FitNEP — guidance for Claude

FitNEP is a nutrition-coaching app: a Flutter client (`lib/`) and a TypeScript
Express backend on Firebase (`functions/`). Roles: client, staff, dietitian,
admin. Current state and plans: [docs/PROJECT_CONTEXT.md](docs/PROJECT_CONTEXT.md).
History of work sessions: [docs/DEVELOPMENT_LOG.md](docs/DEVELOPMENT_LOG.md).

## Working rules (set by the project owner)

- **No Git write operations.** Never stage, commit, push, pull, merge, rebase,
  reset, stash, clean, switch branches or discard changes. The owner creates
  all commits after development is complete. Read-only Git commands are fine.
- Preserve all uncommitted work, untracked files and stashes.
- Work one UI phase at a time; wait for approval before starting the next.
- Do not change backend logic, Firebase configuration, database structures,
  APIs, authentication or business workflows unless explicitly approved.
- Update `docs/PROJECT_CONTEXT.md` and `docs/DEVELOPMENT_LOG.md` (and this
  file when rules change) after significant work.

## Architecture

- MVVM: `lib/model`, `lib/repo` (API/Firebase access), `lib/viewmodel`
  (Riverpod 3 providers/notifiers), `lib/view` (pages and widgets).
- Routing: go_router in `lib/view/routes/app_router.dart`; every protected
  route is wrapped in `RouteAccessGate` with a permission from
  `permissionForRoute` (`lib/model/authorization/role_permissions.dart`).
- HTTP: Dio `ApiClient` (`lib/repo/shared/api_client.dart`) to the backend.
- Backend routes: `functions/src/http_app.ts`, `functions/src/rbac_http.ts`.

## Design system (Phase 1)

- Theme and colour tokens: `lib/view/theme/app_theme.dart` (`AppColors`,
  `AppTheme`). Keep token names stable; change values, not call sites.
- Shared components: `lib/widgets/ui/` — import `fitnep_ui.dart`.
  `FitCard`, `StatTile`, `IconBadge`, `RingMetric`, `TrendLineChart`,
  `RangeScaleBar`, `StatusChip`/`FitTone`, `SectionHeader`, `GradientHeader`,
  `SuccessHero`.
- All colour pairs must meet WCAG AA (4.5:1 text); enforced by
  `test/widgets/theme_and_signin_boundary_test.dart` and
  `test/widgets/fitnep_ui_test.dart`.
- Layouts must survive 320 px width at 2× text scale, in light and dark mode.

## Client UI (Phase 2)

- Five bottom tabs (`ClientTab` in
  `lib/view/client/widgets/client_bottom_navigation.dart`): Home
  `/client/home`, My Plan `/client/records`, Consultations
  `/client/consultations`, Notifications `/client/notifications`, Profile
  `/account/profile` (tabs only for the client role). The router wraps these
  pages in `ClientTabScaffold`; the home page draws its own bar so a second
  tap on Home scrolls to the top.
- `/client/wellness` (BMI and weight history) is read-only; there is no
  "update weight" action because no safe weight-update workflow exists.
- `/dietitians` is public. Only the three approved names are shown; do not
  add qualifications, biographies, experience or photos until the owner
  supplies approved content (`lib/model/dietitians/dietitian_profile.dart`).
- Clients see published plans through `ClientPlanCard` (Overview / Meals /
  Tips); staff, dietitians and admins keep the full plan card.

## Dietitian UI (Phase 3)

- Five dietitian tabs (`DietitianTab` in
  `lib/view/dietitian/widgets/dietitian_bottom_navigation.dart`, built on
  the shared `FitTabBar`): Home `/dietitian/home`, Clients
  `/dietitian/assigned-clients`, Agenda `/dietitian/consultations`,
  Notifications, Profile. The router adds `DietitianTabScaffold` only for
  the dietitian role; staff and admin keep their pages.
- The dietitian home must not call `clients/assigned` (it writes
  health-read audit entries per client). It uses only the consultation
  agenda (`lib/viewmodel/dietitian/dietitian_dashboard.dart`).
- `/dietitian/assigned-clients/:id` is `DietitianClientPage`; keep
  "Records and diet plans" above "Open full intake form".
- Plan editors are visual-only territory: never change their editing,
  validation, nutrition, warning, saving or approval logic in UI work.

## Admin UI (Phase 4)

- Five admin tabs (`AdminTab` in
  `lib/view/admin/widgets/admin_bottom_navigation.dart`): Home
  `/admin/home`, Clients `/admin/clients`, Payments
  `/admin/package-approvals`, Notifications, Profile. The router adds
  `AdminTabScaffold` only for the admin role; staff who can verify
  payments open the same payment page without the admin bar.
- The admin home shows only complete figures (pending payments from the
  unpaged queue, active packages). Never load the paged client list or
  `clients/assigned` there, and never show partial client totals.
- There is no cross-client "plans awaiting review" endpoint; adding one is
  backend work that needs the owner's approval.
- Admin pages use `StatusChip`/`FitTone`, `FitCard` and `IconBadge`; avoid
  raw `AppColors` status colours, which are not dark-mode aware.

## Reliability (Phase 5A)

- `ApiClient` retries failed reads (`GET`/`HEAD`) at most twice, after
  400 ms and 1.6 s (`readRetryDelays`), and only for connection failures or
  502/503/504 (`isRetryableReadFailure`). Never retry writes automatically:
  payments, submissions and saves must not be sent twice. The final failure
  is reported with the original request's options.
- Show errors with `friendlyErrorMessage(error, action: '...')`
  (`lib/repo/shared/friendly_error.dart`), never `error.toString()`. App
  failure types keep their own messages; technical text becomes a generic
  sentence.
- Screen states: `FitLoadingState`, `FitEmptyState`, `FitErrorState`
  (Try again button keyed `fit_error_retry`) in `lib/widgets/ui/`.
- `connectionStatusProvider` (`lib/viewmodel/shared/connection_status.dart`)
  is fed by `ConnectionStatusInterceptor` in `apiClientProvider`; `app.dart`
  shows one `connection_banner` with Try again (a bounded health check via
  `connectionProbeProvider`, overridden in tests) and Dismiss. It never
  repeats requests or touches sign-in or permissions.
- Every `IconButton` must have a `tooltip`.
- The whole tree is `dart format`-clean (owner-approved formatting of the
  last five files on 2026-12-07); keep the CI format check passing.

## Account hub (Phase 5B)

- `/account/profile` (`ProfilePage`) is the Profile & Account Hub for all
  four roles: `AccountHeader` (initials, name, email, role, member since),
  inline Personal details form, client-only Health and Membership and
  privacy groups, Account and security (status, sign-in method; staff
  permission rows are display only), App (appearance, About, Privacy
  Policy, Terms) and Sign out. Settings rows use `FitSettingsGroup` /
  `FitSettingsTile` from `lib/widgets/ui/`.
- Keep the profile save payload, guardian consent and date-of-birth rules
  as they are; the backend lets non-clients change only `full_name`.
- Every sign-out from the hub or the Home drawer goes through
  `confirmAndSignOut` (`lib/view/authentication/confirm_sign_out.dart`):
  a confirmation dialog, the existing controller sign-out (server session
  cleanup, offline fallback), then the login page.
- `ownProfileProvider` (`lib/viewmodel/account/own_profile.dart`) is kept
  alive per signed-in account; the hub refreshes it when opened and
  replaces it after a save, and the dietitian and admin Home greetings read
  it through `ownDisplayName`. Do not widen `accountSessionProvider`'s
  update rule for profile fields.
- Not in scope without owner approval: password change (B7), account
  deletion (B2), notification settings, profile photos, support contacts.

## Status badges and remaining screens (Phase 5C)

- One status mapping: `lib/view/shared/status_badges.dart`
  (`planStatusTone`, `membershipStatusTone`, `packageStatusLabelTone`,
  `intakeStatusTone`, `consultationStatusTone`, `paymentStatusTone`,
  `paymentHistoryTone`, `accountStatusTone`, `catalogueStatusTone`,
  `roleTone`). Use these with `StatusChip`; never pick a status colour
  inline. Owner rules: inactive account = danger, switched-off package =
  neutral, draft plan = neutral, every role chip = brand. Labels always
  stay visible.
- Wording is sentence case ("Mark all as read", "Try again", "Submitted
  for review", "Pending information").
- `FitTabItem.badgeCount` draws the unread badge (hidden at 0, "99+" above
  99, read as "Notifications, N unread"). The client, dietitian and admin
  bars read `unreadNotificationCountProvider`; the list loads once per
  signed-in session and the router invalidates it on account change. No
  polling. Staff get badges in 5D.
- `EmptyStateWidget` and `LoadingMessage` now draw `FitEmptyState` /
  `FitLoadingState`; new code should use the `Fit*` states directly.
- Admin client payment history: only entries with `source: "payment"`
  (real payment records, added by `mergePaymentHistory` in
  `functions/src/rbac_http.ts`) are tappable and open `/payments/:id`;
  older client-profile entries stay display-only.
- The admin Clients tab sign-out (icon and menu) uses `confirmAndSignOut`.

## Protected behaviour (do not break)

- Onboarding order: payment verified → intake → consultation completed →
  plan published (backend-enforced; "locked" states in the app).
- Intake drafts, version conflicts and the payment gate on submission.
- Manual payment proof and admin verification (NPR, no payment gateway).
- Diet plan submit → approve → publish, plan versions and restore.
- Privacy sharing redaction and role permissions for all four roles.

## Tests

- Flutter: `flutter analyze`, `flutter test` (≈440 tests). 897 assertions use
  `find.text`, so copy changes need matching test updates in the same change;
  keep existing widget `Key`s.
- Backend: `npm --prefix functions test`.
- Emulator suites (Auth 9099, Firestore 18080, Functions 5001 — check the
  ports are free first): `FITNEP_RUN_TRIGGER_TESTS=true firebase emulators:exec
  --config firebase.json --only auth,functions,firestore --project demo-fitnep
  --non-interactive "npm --prefix functions run test:emulator"`.
