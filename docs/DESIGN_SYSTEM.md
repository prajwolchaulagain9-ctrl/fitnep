# FitNep design system

FitNep is one app with one look. Client, staff, dietitian and admin screens
use the same theme, the same components and the same layouts. This page says
what to use and when.

| What | Where |
| --- | --- |
| Colours, text styles, control styles | `lib/shared/theme/app_theme.dart` |
| Spacing, corners, widths, sizes, motion | `lib/shared/theme/app_tokens.dart` |
| Shared components | `lib/shared/widgets/ui/` (import `fitnep_ui.dart` only) |
| Shared app widgets (top bars, tabs, status colours); date and money formats | `lib/shared/widgets/`; `lib/shared/formats.dart` |
| Automatic checks | `test/shared/design_system_test.dart` |

The check reads the source of every screen and fails when one goes around the
system, for example with its own colour, corner or `Card`. Its message names
the component to use.

## Theme and tokens

**Colours.** "Linen & Olive" in light mode, "Charcoal & Soft Pastels" in dark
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
`lib/shared/widgets/status_badges.dart`. Never choose a status colour in a
screen, and always show the label as well as the colour. Text must reach a
contrast of 4.5:1 in both modes.

Light mode keeps its linen pages, plain cards and olive buttons. Soft pastels
are for icons, categories, statuses, chosen chips, charts and progress bars,
never for a whole card. They use the same colour family as dark mode:

| Colour | Text and icon | Tint | Chart | Use for |
| --- | --- | --- | --- | --- |
| Sage | `#276744` | `#DDF0E5` | `#3E8A5E` | `success`, progress bars |
| Blue | `#2F5C94` | `#E0EBFC` | `#4A7FCB` | `info`, water, trend lines |
| Purple | `#674D9A` | `#EBE4FA` | `#8669C9` | `review`, chosen chips, Explore |
| Amber | `#7A5212` | `#FAEECB` | `#BF7D1A` | `warning`, Workouts |
| Pink | `#93386A` | `#FBE5EF` | | Wellness products |
| Cyan | `#1F626C` | `#DCF1F3` | | Progress |

A chart colour is for large shapes only (3:1); text uses the darker shade. A
progress bar about one topic takes its colour from `fitToneChartColor`.

Dark mode surfaces, from back to front:

| Surface | Value | Use for |
| --- | --- | --- |
| Background | `#0B0C0F` | Pages, app bars |
| Card | `#17191E` | Cards, dialogs, sheets, the bottom bar |
| Featured | `#22252C` | Header panels, panels in a card, fields, menus and dropdowns, the active membership |
| Raised | `#2E323A` | Snack bars, chips, tracks; also dividers and other subtle borders |

A card is normal unless it must stand out from its surroundings:

- `FitPanelTile` and the meal nutrition summary are featured, so they do not
  blend into the card around them. The daily summary is sage green.
- The active membership card is featured. Pending, scheduled and expired ones
  stay on the card surface, and the status badge still says which is which.
- In the person's own blue chat bubble, files and quotes use the background
  colour, because the featured surface blends into the blue.

The Android, iOS and web launch screens use the same background, so the app does
not flash another colour when it opens.

Dark mode text, borders and sage:

| Role | Value | Use for |
| --- | --- | --- |
| Primary text | `#E9EAEE` | Titles, normal text, quick replies in the chat |
| Secondary text | `#A6ABB6` | Captions, helper text, chips that are not chosen |
| Card border | `#313540` | The edge of a card, and nothing else |
| Subtle border | `#2E323A` | Dividers, chip and header panel edges, chat bubbles |
| Control outline | `#848A96` | Fields, outlined buttons, the handle of a sheet |
| Accent | `#83C9A5` | Sage text, icons, charts, progress, counts |
| Filled button | `#6FB591` | The background of a filled or floating button, with `#10261A` text |
| Selection | `#25302C` | The selected tab, chosen chips and periods, selected rows |
| Selected content | `#9BD7B8` | Text and icons on the selected tab, chosen chips and periods |

- The card border is a little clearer than the other subtle borders, so a card
  separates from the page without a stronger line. `FitCard` has it already; a
  card with its own shape uses `fitCardBorder(context)`. It is too faint for a
  field or button.
- The accent is too bright on a large area, so filled buttons have a calmer
  sage. A button with its own style uses `AppTheme.filledButton(colors)`.
  Never use that sage for text, icons or charts.
- The title of a selected row is the accent on the selection colour.

Dark mode tones, as text on its tint:

| Colour | Text | Tint | Tone |
| --- | --- | --- | --- |
| Blue | `#91B9F5` | `#1D2634` | `info` |
| Purple | `#B9A2ED` | `#272338` | `review` |
| Amber | `#EBC875` | `#312A1B` | `warning` |
| Red | `#F2A0A6` | `#352327` | `danger` |
| Green | `#83C9A5` | `#1D2B25` | `success` |

Dark mode topics, for icons only. `IconBadge(topic: …)` takes a `FitTopic`,
which never says anything about a status:

| Colour | Icon | Tint | Topic |
| --- | --- | --- | --- |
| Pink | `#E9A0C1` | `#33242C` | Wellness products |
| Cyan | `#83CDD5` | `#1B2C30` | Progress |
| Amber | `#EBC875` | `#312A1B` | Workouts |
| Purple | `#B9A2ED` | `#272338` | Explore |

- Cards stay neutral. A pastel is for an icon, a chart, a progress bar, a
  category or a status, never for the surface of a card.
- The tones above always carry their meaning. Selections and controls such as the
  play button of a voice message are sage; purple is for diet plans and
  other `review` content.
- Light and dark values are separate. `theme_and_signin_boundary_test.dart`
  checks the contrast of both. No test compares the exact light values, so check
  light mode by eye after a dark mode change.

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
| `StatTile` | One figure on a dashboard; `compact` in a `FitSmartStack` |
| `FitCardStrip`, `FitTileGrid`, `FitCardColumn` | Dashboard cards in a scrolling row, two columns, one column |
| `FitSmartStack` | Dashboard cards on swipeable pages of two, with page dots and previous and next buttons; `equalCardHeights` makes all cards as tall as the tallest |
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

- `formatWater` (ml or litres), `formatMoney`, `formatDate`, `formatTime`,
  `formatDateRange`, `formatDateTime`, `formatSeconds` ("12 min 5 s", exact) and
  `formatMeasurement` in
  `lib/shared/formats.dart`.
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
  The avatar opens Profile at once, without a menu; Sign out is its own button.
- `RoleGreeting` is the same compact greeting for all four roles: the time of
  day in Nepal and the person's first name. Do not add a title or text to it.
- Public pages without an app bar (sign-in, About, Our dietitians) place
  `PublicPageBackButton` at the top right. A dietitian's profile page has a
  `FitAppBar`.
  There is no side menu.
- `FitAppBar` adds the back button (`TopBackButton`) as the last action when
  there is a page to go back to. Tab pages open with `context.go` and have
  none.
- Admin management pages are listed in `lib/shared/widgets/role_menu.dart`
  with the permission each one needs.

The roles differ in their tabs, pages and permissions, never in their look.

## Add a new screen

1. Look for a page that already does something similar, and reuse its parts.
2. Put the page in `lib/<feature>/screens/`, and its own widgets in
   `lib/<feature>/widgets/`.
3. Import `shared/widgets/ui/fitnep_ui.dart`.
4. Add the route to `app_router.dart` inside `RouteAccessGate`, and its
   permission to `permissionForRoute`.
5. Show loading, empty, error and content states.
6. Check it at 320 px width with text at 200 %, in light and dark mode.
7. Run `flutter analyze`, `dart format lib test` and
   `flutter test test/shared/design_system_test.dart`.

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
least two screens need it. Put it in `lib/shared/widgets/ui/`, export it from
`fitnep_ui.dart` and add it to this page. Test it in `test/shared/` when it has
behaviour of its own.

## Do not duplicate

- Another theme, palette, radius, spacing scale or text size.
- Another card, app bar, bottom bar, loading, empty or error widget.
- Another confirmation dialog, sign-out dialog or bottom-sheet style.
- Another status colour mapping or date and money format.
- A second page for a role when one page with a permission check is enough.
- Sample data in `lib/`. It belongs in `test/support/`.

The exceptions are listed, with the reason, in
`test/shared/design_system_test.dart`: the theme files, the shared components
themselves, the brand artwork, the white background of the payment QR code,
and the floating search bar of the admin client list.
