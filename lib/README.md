# Flutter code

The code is grouped by feature. To find something, open the folder of the role or
topic it belongs to.

| Folder | What is in it |
| --- | --- |
| `admin/`, `client/`, `dietitian/`, `staff/` | What belongs to one role: its Home, tabs, pages and data |
| `account/`, `authentication/`, `onboarding/` | Profile, roles and session; sign-in and privacy; first steps and public pages |
| `consultations/`, `follow_ups/`, `health_assessment/`, `notifications/`, `nutrition/`, `packages/`, `support_chat/` | Features that several roles use |
| `shared/` | Used by many features: widgets, theme, the API client, dates and formats |
| `routes/` | App routes and the access check around them |
| `constants/` | Asset paths and other constants |

`main.dart` starts the app and `app.dart` sets up the theme and routes. Pictures and
fonts are in `assets/` at the top of the project.

A feature folder can have these subfolders. They only sort files by kind:

| Subfolder | Files |
| --- | --- |
| `screens/` | Full pages |
| `widgets/` | Parts of a page |
| `models/` | Data classes, validation and calculations |
| `data/` | Requests, Firebase, phone storage and device features |
| `providers/` | Riverpod providers and controllers |

Make a subfolder only when there are files for it. A small feature such as
`consultations/` or `follow_ups/` keeps its files directly in its folder.

## Writing code

FitNep follows no formal architecture, and there are no rules about which folder may
import which. Keep it simple:

- Put new code in the feature it belongs to. Move it to `shared/` when a second
  feature really needs it.
- Start with the least code that is easy to read. Add a class, repository, service or
  provider when it does real work, not to pass a call on.
- Use a repository or service for requests, Firebase, storage and device features, so
  that tests can replace it. A screen may call it directly for one simple save.
- Use a Riverpod provider or controller for data that is loaded, shared or changes in
  several steps. Local state of one screen can stay in the screen.
- Keep rules that must be right everywhere (validation, limits, totals, dates,
  permissions) out of large screens, in a small file that is easy to test.
- Follow [docs/DESIGN_SYSTEM.md](../docs/DESIGN_SYSTEM.md) for screens and widgets.

## Tests

Tests are in the folder with the same feature name: `test/client/`, `test/admin/` and so
on. Name a file after what it tests. Fakes used by several files are in `test/support/`.

- Test what the app does: actions, rules, validation and error handling.
- **Always test** permissions, privacy and sharing, payments, sign-in, anything that could
  be sent twice, health figures (missing is never 0), and every fixed bug.
- Test each behaviour once. Put similar inputs in a list, and use `testWidgetsForEach`
  (`test/support/each_case.dart`) for both colour modes or several sizes.
- Do not write a test only because a class exists.
- Keep the suite small (team leader's decision, 2026-12-31). It was cut to 235 tests and has
  330 since the food alternatives merge of 2027-01-01. Extend a test before adding one, and do not bring back removed tests from
  old branches or stashes.

| When | Command |
| --- | --- |
| While working | `flutter test test/<feature>` |
| Before a pull request | `flutter analyze`, `dart format --output=none --set-exit-if-changed lib test integration_test`, `flutter test`, `npm --prefix functions test` |
| Server changes, or a full check | also `npm --prefix functions run test:emulator:all` (stop the demo first) |

`integration_test/` holds only what needs a real device; it is not part of CI. Backend
code and tests are in `functions/`: see [functions/README.md](../functions/README.md).
Firebase rules and indexes are in `firestore.rules` and `firestore.indexes.json`.
