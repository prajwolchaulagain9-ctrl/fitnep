import 'package:flutter/material.dart';

/// FitNep's layout tokens: the one place that defines spacing, corners, page
/// widths, sizes and motion for Android and iOS. Colours and text styles are
/// in `app_theme.dart`.
///
/// `docs/DESIGN_SYSTEM.md` says when to use each one, and
/// `test/widgets/design_system_test.dart` fails when a screen goes around
/// them.

/// The spacing scale. Every gap and inset in the app is one of these steps.
abstract final class AppSpacing {
  static const double hairline = 2;
  static const double xxs = 4;
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;

  /// Compact spacing used between grouped messages and follow-up details.
  static const double grouped = 3;
  static const double compactVertical = 5;
  static const double statusHorizontal = 9;
  static const double compactInset = 10;
  static const double detailInset = 14;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// Space above a section header on dashboards and detail pages.
  static const double section = xxl;

  /// All steps, smallest first.
  static const scale = [hairline, xxs, xs, sm, md, lg, xl, xxl, xxxl];
}

/// Corner radii, named after what they are for. Buttons and chips are
/// pill-shaped (`StadiumBorder`, set by the theme) and need no radius.
abstract final class AppRadius {
  /// Thin bars such as progress indicators and checkboxes.
  static const bar = BorderRadius.all(Radius.circular(4));

  static const chatBubbleCorner = Radius.circular(18);
  static const chatBubbleTail = Radius.circular(5);

  static const compactField = BorderRadius.all(Radius.circular(15));
  static const followUpPanel = BorderRadius.all(Radius.circular(22));
  static const followUpStatus = BorderRadius.all(Radius.circular(10));
  static const followUpSheet = BorderRadius.vertical(top: Radius.circular(28));

  static BorderRadius badgeTile(double size) =>
      BorderRadius.circular(size * .34);

  /// Small boxes inside a card: quotes, reference tags.
  static const small = BorderRadius.all(Radius.circular(8));

  /// Notices and panels inside a page or card, icon tiles, snack bars.
  static const medium = BorderRadius.all(Radius.circular(12));

  /// Text fields and dropdowns.
  static const field = BorderRadius.all(Radius.circular(14));
  static const verificationDigit = BorderRadius.all(Radius.circular(13));

  /// Bottom tabs, menus, selectable tiles and images.
  static const large = BorderRadius.all(Radius.circular(16));

  /// Cards and dialogs.
  static const card = BorderRadius.all(Radius.circular(20));

  /// Greeting and hero panels.
  static const hero = BorderRadius.all(Radius.circular(24));

  /// The top corners of a bottom sheet.
  static const sheet = BorderRadius.vertical(top: Radius.circular(24));
}

/// Page widths and paddings. Phones use the full width; tablets and large
/// windows keep content centred at a readable width.
abstract final class AppLayout {
  /// Dashboards, lists and detail pages.
  static const double contentWidth = 720;

  /// Sign-in, onboarding, checkout and other single-column form pages.
  static const double formWidth = 480;

  /// Editors that show a side panel next to the form.
  static const double editorWidth = 1100;

  /// From this width an editor shows its side panel.
  static const double twoPaneBreakpoint = 860;

  /// Width of the second pane beside an editor.
  static const double sidePaneWidth = 300;

  /// Centred empty, error and access messages.
  static const double messageWidth = 420;

  /// Dialogs with their own layout (lists, pickers, small forms).
  static const double dialogWidth = 440;

  /// Bottom sheets on wide screens.
  static const double sheetWidth = 480;

  /// The floating bottom bar on wide screens.
  static const double tabBarWidth = 480;

  /// Around the content of a page with an app bar.
  static const pagePadding = EdgeInsets.fromLTRB(16, 12, 16, 24);

  /// Around a single-column form page (see `AppPage`).
  static const formPagePadding = EdgeInsets.symmetric(
    horizontal: 24,
    vertical: 32,
  );

  /// Inside a card.
  static const cardPadding = EdgeInsets.all(16);

  /// Inside a notice or a panel within a card.
  static const panelPadding = EdgeInsets.all(12);

  /// Extra space under a list that has a floating action button.
  static const double fabClearance = 72;
}

/// Control and icon sizes.
abstract final class AppSizes {
  /// The smallest comfortable tap target on both platforms.
  static const double tapTarget = 48;

  /// Filled and outlined buttons.
  static const double button = 52;

  /// Icons inside buttons, chips and dense rows.
  static const double iconSmall = 18;

  /// Icons in rows, fields and app bars.
  static const double icon = 22;

  /// The profile avatar in the top bar.
  static const double avatarSmall = 32;

  /// `IconBadge` in the compact cards of a dashboard stack.
  static const double badgeCompact = 30;

  /// `IconBadge` in tiles and compact rows.
  static const double badgeSmall = 36;

  /// `IconBadge` in list rows and cards.
  static const double badge = 40;

  /// `IconBadge` above empty and error messages.
  static const double badgeLarge = 56;
}

/// Animation lengths. Skip animations when
/// `MediaQuery.disableAnimationsOf(context)` is true.
abstract final class AppMotion {
  static const press = Duration(milliseconds: 100);
  static const fast = Duration(milliseconds: 160);
  static const medium = Duration(milliseconds: 240);
  static const standard = Duration(milliseconds: 280);
  static const screen = Duration(milliseconds: 320);
  static const theme = Duration(milliseconds: 360);
  static const entrance = Duration(milliseconds: 420);
  static const success = Duration(milliseconds: 480);
  static const stagger = Duration(milliseconds: 50);
  static const easeOut = Curves.easeOutCubic;
  static const easeInOut = Curves.easeInOutCubic;

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  /// The bottom bar's expanding tab, and its curve.
  static const tabBar = Duration(milliseconds: 320);
  static const Curve tabBarCurve = Curves.easeInOutCubic;
}
