# FitNep design system

FitNep is one app with one look. Client, staff, dietitian and admin screens
use the same theme, the same components and the same layouts. This page says
what to use and when.

| What | Where |
| --- | --- |
| Colours, text styles, control styles | `lib/view/theme/app_theme.dart` |
| Spacing, corners, widths, sizes, motion | `lib/view/theme/app_tokens.dart` |
| Shared components | `lib/widgets/ui/` (import `fitnep_ui.dart` only) |
| Shared app widgets (top bars, tabs, dates, status colours) | `lib/view/shared/` |
| Automatic checks | `test/widgets/design_system_test.dart` |

The check reads the source of every screen and fails when one goes around the
system, for example with its own colour, corner or `Card`. Its message names
the component to use.

## Theme and tokens

**Colours.** "Linen & Olive" in light mode, "Neutral Charcoal & Soft Sage" in dark
mode. A screen reads `Theme.of(context).colorScheme`. It never uses `AppColors`,
`Colors.x` or `Color(0x…)`. A status uses a `FitTone`:

| Tone | Use for |
| --- | --- |
| `brand` | Roles, neutral highlights, completed steps |
| `success` | Active, approved, published, completed |
| `warning` | Waiting, pending, needs attention |
| `danger` | Rejected, inactive, errors, allergies |
| `info` | Explanations, photos, schedules |
| `review` | Plan reviews and follow-ups |
| `neutral` | Drafts, switched off, not started |

Which status has which tone is decided in one place,
`lib/view/shared/status_badges.dart`. Never choose a status colour in a
screen, and always show the label as well as the colour. Text must reach a
contrast of 4.5:1 in both modes.

Dark mode surfaces, from back to front:

| Surface | Value | Use for |
| --- | --- | --- |
| Background | `#141615` | Pages, app bars |
| Card | `#1E2120` | Cards, dialogs, sheets, the bottom bar |
| Featured | `#262B29` | Header panels, panels in a card, fields, menus |
| Raised | `#2F3533` | Snack bars, chips, tracks; also card borders and dividers |

- Field and button outlines are `#7C8682`; the card border is too faint for them.
- Chosen chips and periods are sage green in dark mode. Purple is for diet plans
  and other `review` content.
- Light and dark values are separate. `light_theme_lock_test.dart` fails when a
  dark mode change alters light mode; `dark_theme_test.dart` holds the dark
  palette.

**Text.** Inter, from `Theme.of(context).textTheme`. Never set `fontSize`.

| Style | Use for |
| --- | --- |
| `headlineMedium`, `headlineSmall` | Title of a narrow page, big figures |
| `titleLarge` | App bar and section titles |
| `titleMedium` | Card titles |
| `titleSmall` | Small headings inside a card |
| `bodyMedium` | Normal text |
| `bodySmall` | Captions, dates, helper text |

**Spacing.** Every gap is a step of `AppSpacing`: 2, 4, 6, 8, 12, 16, 20, 24
or 32. Between cards: 12 (`md`). Above a section: 24 (`section`).

**Corners.** Use `AppRadius`, named after its purpose: `bar`, `small`,
`medium`, `field`, `large`, `card`, `hero`, `sheet`. Buttons and chips are
pills and need no radius.

**Widths.** `AppLayout.contentWidth` (720) for workspace pages,
`formWidth` (480) for single-column forms, `editorWidth` (1100) for editors.
The page components apply them.

**Motion.** `AppMotion.fast` or `medium`; `tabBar` with `tabBarCurve` only for the
bottom bar. Skip it when
`MediaQuery.disableAnimationsOf(context)` is true.

## Page layout

| Page | Use |
| --- | --- |
| Role Home | `RoleHomeScaffold` with `RoleDashboardAppBar` and `RoleGreeting` |
| Workspace page with a list or much content | `Scaffold` + `FitAppBar` + `FitPageList` (`.builder` for long lists) |
| Form or short details page | `Scaffold` + `FitAppBar` + `FitPageScroll` |
| Page with a fixed header or footer | `FitPageBody` around your own column |
| Before sign-in, set-up, legal text, one message | `AppPage` |

These components handle safe areas, the keyboard, page padding, the maximum
width and pull to refresh. Do not add another `SafeArea`, `ListView` padding
or `ConstrainedBox` around them. `FitPageScroll` builds all its children at
once, so a form in it also validates fields that are off screen.

A page reads from top to bottom like this: notice (if any), main content,
then sections. A section is 24 px of space, a `SectionHeader`, 12 px, and its
cards.

## Components

### Cards and rows

| Component | Use for |
| --- | --- |
| `FitCard` | Every card, with `onTap` when the whole card opens something |
| `FitActionCard` | A card that opens another page: icon, title, subtitle, arrow |
| `FitSection` | A titled card with details or controls |
| `FitDetailRow` | One label and value |
| `FitSettingsGroup`, `FitSettingsTile` | Settings and account rows |
| `FitPanelTile` | A filled row inside a card or dialog |
| `StatTile` | One figure on a dashboard |
| `FitCardStrip`, `FitTileGrid`, `FitCardColumn` | Dashboard cards in a scrolling row, two columns, one column |
| `PersonHeader`, `FitAvatar` | The person a page is about |
| `GradientHeader`, `SuccessHero` | Greeting and success panels |
| `RingMetric`, `TrendLineChart`, `RangeScaleBar` | Charts. Segment colours come from `fitToneChartColor`, never for text |

Never put a `FitCard` in a `FitCard`. Use `FitPanelTile` or `FitNotice`.

### Buttons

| Button | Use for |
| --- | --- |
| `FilledButton` | The one main action of a page, card or dialog |
| `OutlinedButton` | Other actions, and an action repeated in every row |
| `TextButton` | Cancel, links, small actions |
| `FilledButton` with `destructiveButtonStyle(context)` | Removing or switching off |
| `IconButton` | App bar and row tools. Always with a `tooltip` |

Use `FitButtonRow` for buttons side by side: it stacks them when they do not
fit. A button that is working shows `FitSpinner` and is disabled, so a write
is never sent twice.

### Forms

- The theme styles `TextField`, `TextFormField` and dropdowns. Set the label,
  hint and helper text, never the border or fill.
- One choice of a few: `FitChoiceChips`. Several choices: `FilterChip`. A long
  list: a dropdown. Two or three modes of the same view: `SegmentedButton`.
- Search: `FitSearchField`. Password: `PasswordFormField`.
- A field's own error belongs to the field. An error of the whole form is a
  `FitErrorText` above the main button.

### States and messages

| Situation | Use |
| --- | --- |
| Page is loading | `FitLoadingState` |
| Nothing to show yet | `FitEmptyState` |
| Page failed to load | `FitErrorState` with `onRetry` |
| No permission | `FitErrorState.noAccess` |
| One part of a page failed | `FitInlineError` |
| More pages of a list | `FitLoadMore` |
| Information inside a page | `FitNotice` with a tone |
| Result of an action | `ScaffoldMessenger.of(context).showMessage(…, tone:)` |

Error text comes from `friendlyErrorMessage(error, action: '…')`, never from
`error.toString()`.

### Dialogs and sheets

- Ask before an action: `confirmAction`. The confirm button names the action
  ("Publish", not "OK"). Set `destructive` when something is removed.
- Explain something: `explainInDialog`.
- Pickers and small forms: `showFitSheet` with `FitSheetBody`, or an
  `AlertDialog` with `scrollable: true`.

### Money, dates and icons

- `formatMoney`, `formatDate`, `formatTime`, `formatDateRange`,
  `formatDateTime`, `formatSeconds` ("12 min 5 s", exact) and
  `formatMeasurement` in
  `lib/view/shared/formats.dart`.
- Icons are the `_rounded` version for actions and arrows and the `_outlined`
  version for objects. Refresh is always `Icons.refresh_rounded`.
- Labels are in sentence case: "Try again", not "Try Again".

## Navigation

- Each role lists its tabs in one enum (`ClientTab`, `StaffTab`,
  `DietitianTab`, `AdminTab`) that implements `WorkspaceTab`. The bar itself
  is the shared `WorkspaceTabBar`.
- The bar (`FitTabBar`) is a floating capsule: the card surface, fully rounded,
  a soft shadow, 60 px high, at most `AppLayout.tabBarWidth` wide.
- The selected tab is a brand-green pill with a white icon and label in light
  mode, and deep sage with sage content in dark mode (`AppTheme.selectedTab`).
  Every other tab shows only its muted icon; screen readers still get its full name.
- On a change the new tab expands and its label fades and slides in, while the
  previous tab contracts: 320 ms, `Curves.easeInOutCubic`, selected icon 1.07×,
  immediate with reduced motion. The tabs always share the capsule's width, so
  nothing overlaps.
- Every tab page draws its own bar, so the tapped bar hands over what it shows
  to the next one. Pages do not animate.
- A label that does not fit is drawn smaller. Tabs are 48 px high and never
  narrower than 50 px (44 px with five tabs).
- The router adds the role's tab scaffold, inside `RouteAccessGate`. A page
  does not draw its own bottom bar.
- Notifications, Profile and Sign out are at the top right of every Home.
  The avatar menu holds only Profile; Sign out is its own button.
- Public pages without an app bar (sign-in, About, Our dietitians) place
  `PublicPageBackButton` at the top right.
  There is no side menu.
- `FitAppBar` adds the back button (`TopBackButton`) as the last action when
  there is a page to go back to. Tab pages open with `context.go` and have
  none.
- Admin management pages are listed in `lib/view/shared/role_menu.dart`
  with the permission each one needs.

The roles differ in their tabs, pages and permissions, never in their look.

## Add a new screen

1. Look for a page that already does something similar, and reuse its parts.
2. Put the page in `lib/view/<feature>/pages/`, and its own widgets in
   `lib/view/<feature>/widgets/`.
3. Import `widgets/ui/fitnep_ui.dart`.
4. Add the route to `app_router.dart` inside `RouteAccessGate`, and its
   permission to `permissionForRoute`.
5. Show loading, empty, error and content states.
6. Check it at 320 px width with text at 200 %, in light and dark mode.
7. Run `flutter analyze`, `dart format lib test` and
   `flutter test test/widgets/design_system_test.dart`.

```dart
class NotesPage extends ConsumerWidget {
  const NotesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: const FitAppBar(title: 'Notes'),
    body: ref.watch(notesProvider).when(
      loading: () => const FitLoadingState(label: 'Loading notes'),
      error: (error, _) => FitErrorState(
        message: friendlyErrorMessage(error, action: 'load your notes'),
        onRetry: () => ref.invalidate(notesProvider),
      ),
      data: (notes) => notes.isEmpty
          ? const FitEmptyState(
              icon: Icons.notes_rounded,
              title: 'No notes yet',
            )
          : FitPageList.builder(
              itemCount: notes.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: FitActionCard(
                  icon: Icons.description_outlined,
                  title: notes[index].title,
                  onTap: () => context.push('/notes/${notes[index].id}'),
                ),
              ),
            ),
    ),
  );
}
```

`NotesPage` is only an example; there is no such page.

## Change or add a component

Change the shared component when every screen should change. Add an option to
it when one more screen needs a variation. Add a new component only when at
least two screens need it. Put it in `lib/widgets/ui/`, export it from
`fitnep_ui.dart`, test it in `test/widgets/fitnep_ui_test.dart` and add it to
this page.

## Do not duplicate

- Another theme, palette, radius, spacing scale or text size.
- Another card, app bar, bottom bar, loading, empty or error widget.
- Another confirmation dialog, sign-out dialog or bottom-sheet style.
- Another status colour mapping or date and money format.
- A second page for a role when one page with a permission check is enough.
- Sample data in `lib/`. It belongs in `test/support/`.

The exceptions are listed, with the reason, in
`test/widgets/design_system_test.dart`: the theme files, the shared components
themselves, the brand artwork, the white background of the payment QR code,
and the floating search bar of the admin client list.
