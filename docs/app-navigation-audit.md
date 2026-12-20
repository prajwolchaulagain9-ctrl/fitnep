# Current app pages and unused UI — updated 20 December 2026

This inventory follows the normal live app (`USE_FIREBASE_EMULATORS=false`),
the router registrations, the bottom tabs and Home pages of each role, and
notification destinations. There is no navigation drawer.
Unrelated work has been retained.

## Not used in the normal app

| File or UI | Current status |
| --- | --- |
| `PrivacyPolicyPage.review` and its private acceptance screen in `privacy_policy_page.dart` | Legacy age/guardian review UI has no current caller. Normal signup and consent use explicit agreement and public policy links; the legacy implementation is retained. |
| `staff_enter_weight_page.dart`, `staff_request_weight_update_page.dart` and their two controllers in `lib/viewmodel/staff/` | No route opens them and the weight workflow has no backend. Kept until the owner decides. |

## Public navigation

| Page | Path | How users reach it |
| --- | --- | --- |
| Welcome | `/` | Initial launch and sign-out |
| About | `/about` | Learn about FitNEP |
| Login | `/login` | Welcome, signup, expired session |
| Signup | `/signup` | Welcome and login |
| Forgot password | `/forgot-password` | Login |
| Reset password | `/reset-password` | Recovery confirmation or supported reset deep link |
| Terms and Conditions | `/terms-and-conditions` | Shared legal links |
| Privacy Policy | `/privacy-policy` | Shared legal links and privacy screens |

Email verification (`/verify-email`) and temporary password change
(`/change-staff-password`, shared by staff and Google-created accounts) are
account-dependent steps, not unused pages. Expired Google password recovery
uses `/change-staff-password?recover=google` after a recent Google sign-in.
The consent screen is mounted by `RegistrationPrivacyGate` when required;
it deliberately has no independent route.

## Client navigation

| Page | Path | Entry |
| --- | --- | --- |
| Package selection (`lib/view/packages/pages/packages_page.dart`) | `/client/packages` | Client onboarding and My membership |
| Client Home | `/client/home` | Home tab, saved package selection, empty-catalog continue action |
| Membership | `/client/membership` | Home and Profile |
| Notifications | `/client/notifications`, `/notifications` | Home bell |
| Privacy preferences | `/client/privacy-preferences` | Profile |
| Own profile | `/account/profile` | Avatar menu on Home |
| Own records | `/client/records` | My Plan tab |

## Admin, staff and dietitian navigation

| Page | Path | Allowed role and entry |
| --- | --- | --- |
| Role dashboard | `/admin/home`, `/staff/home`, `/dietitian/home` | Matching role login and Home tab |
| Staff accounts and history | `/admin/staff-accounts`, `/admin/staff-accounts/history` | Admin Home |
| Users and roles | `/admin/users` | Admin Home |
| Client list and profile | `/admin/clients`, `/admin/clients/:id` | Admin Home, then selected client |
| Audit log | `/admin/audit-log` | Admin Home |
| Package management | `/admin/packages` | Admin Home |
| Create package | `/admin/packages/create` | Create package action |
| Edit package | `/admin/packages/:packageId/edit` | Selected package. A direct link without the selected object returns an instruction to use the list. |
| Package history | `/admin/packages/history` | Package management and admin Home |
| Payment approvals | `/admin/package-approvals` | Admin Home. Manual verification is disabled in the hosted runner until enabled through the existing workflow. |
| Assigned clients | `/care/clients` | Clients tab |
| Assigned client records | `/care/clients/:id/records` | Assigned client selection, with current assignment and privacy authorization |

## Requires real records or notifications

`/diet-plans/:id`, `/messages/:id`, `/tasks/:id`, `/payments/:id`, and
`/dietitian/assigned-clients/:id` are reachable through matching notification
types. They need a valid reference and permitted real data. An empty mailbox
does not make their implementation unused. Unknown notification types have no
destination and show the existing explanatory error.

No age/goal onboarding page is wired into the current journey. That process is
deferred at the user's request.
