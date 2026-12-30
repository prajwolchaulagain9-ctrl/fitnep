import 'package:fitnep/view/admin/widgets/admin_bottom_navigation.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_bottom_navigation.dart';
import 'package:fitnep/view/shared/workspace_tabs.dart';
import 'package:fitnep/view/staff/widgets/staff_bottom_navigation.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/each_case.dart';

typedef _Role = ({
  String name,
  String prefix,
  List<WorkspaceTab> tabs,
  Widget Function(WorkspaceTab? tab, Widget child) page,
});

/// The four real bars, each drawn by its own page as in the app.
final _roles = <_Role>[
  (
    name: 'client',
    prefix: 'client_tab',
    tabs: ClientTab.values,
    page: (tab, child) =>
        ClientTabScaffold(current: tab as ClientTab?, child: child),
  ),
  (
    name: 'staff',
    prefix: 'staff_tab',
    tabs: StaffTab.values,
    page: (tab, child) =>
        StaffTabScaffold(current: tab as StaffTab?, child: child),
  ),
  (
    name: 'dietitian',
    prefix: 'dietitian_tab',
    tabs: DietitianTab.values,
    page: (tab, child) =>
        DietitianTabScaffold(current: tab as DietitianTab?, child: child),
  ),
  (
    name: 'admin',
    prefix: 'admin_tab',
    tabs: AdminTab.values,
    page: (tab, child) =>
        AdminTabScaffold(current: tab! as AdminTab, child: child),
  ),
];

Widget _app({
  GoRouter? router,
  Widget? home,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  bool reducedMotion = false,
  int unread = 3,
  TextDirection direction = TextDirection.ltr,
}) {
  Widget build(BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
      disableAnimations: reducedMotion,
    ),
    child: Directionality(textDirection: direction, child: child!),
  );
  return ProviderScope(
    overrides: [unreadNotificationCountProvider.overrideWithValue(unread)],
    child: router == null
        ? MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            builder: build,
            home: home,
          )
        : MaterialApp.router(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            builder: build,
            routerConfig: router,
          ),
  );
}

/// One page for each tab, and `/other`: a page with the bar and no tab.
GoRouter _router(_Role role) {
  final router = GoRouter(
    initialLocation: role.tabs.first.path,
    routes: [
      for (final tab in role.tabs)
        GoRoute(
          path: tab.path,
          builder: (_, _) => role.page(tab, Text('page ${tab.name}')),
        ),
      if (role.name != 'admin')
        GoRoute(
          path: '/other',
          builder: (_, _) => role.page(null, const Text('page other')),
        ),
    ],
  );
  addTearDown(router.dispose);
  return router;
}

/// A bar that stays on screen while its selection changes.
class _InPlace extends StatefulWidget {
  const _InPlace();

  @override
  State<_InPlace> createState() => _InPlaceState();
}

class _InPlaceState extends State<_InPlace> {
  ClientTab _tab = ClientTab.home;

  @override
  Widget build(BuildContext context) => Scaffold(
    bottomNavigationBar: ClientBottomNavigation(
      current: _tab,
      onNavigate: (tab) => setState(() => _tab = tab),
    ),
  );
}

Finder _tab(String prefix, WorkspaceTab tab, {Finder? within}) {
  final finder = find.byKey(WorkspaceTabBar.tabKey(prefix, tab));
  return within == null
      ? finder
      : find.descendant(of: within, matching: finder);
}

double _scale(WidgetTester tester, Finder tab) => tester
    .widget<Transform>(
      find.ancestor(
        of: find.descendant(of: tab, matching: find.byType(Icon)),
        matching: find.descendant(of: tab, matching: find.byType(Transform)),
      ),
    )
    .transform
    .storage[0];

/// The colour of the pill on [tab]; see-through when it is not selected.
Color _pill(WidgetTester tester, Finder tab) => tester
    .widget<TextButton>(
      find.descendant(of: tab, matching: find.byType(TextButton)),
    )
    .style!
    .backgroundColor!
    .resolve({})!;

double _width(WidgetTester tester, Finder tab) => tester.getSize(tab).width;

final _capsule = find.byKey(fitTabBarCapsuleKey);

/// Tabs touch but never cover each other, and fill the capsule at every moment.
void _expectNoOverlap(WidgetTester tester, List<Finder> tabs) {
  final capsule = tester.getRect(_capsule.last);
  final rects = [for (final tab in tabs) tester.getRect(tab)]
    ..sort((a, b) => a.left.compareTo(b.left));
  expect(rects.first.left, moreOrLessEquals(capsule.left + 6, epsilon: .01));
  expect(rects.last.right, moreOrLessEquals(capsule.right - 6, epsilon: .01));
  for (var i = 1; i < rects.length; i++) {
    expect(rects[i].left, moreOrLessEquals(rects[i - 1].right, epsilon: .01));
  }
  for (final tab in tabs) {
    final icon = tester.getRect(
      find.descendant(of: tab, matching: find.byType(Icon)),
    );
    final slot = tester.getRect(tab);
    expect(icon.left, greaterThanOrEqualTo(slot.left));
    expect(icon.right, lessThanOrEqualTo(slot.right));
  }
}

/// Only [selected] is a green pill with a label; the others are evenly spaced,
/// centred icons.
void _expectSettledOn(
  WidgetTester tester,
  String prefix,
  List<WorkspaceTab> tabs,
  WorkspaceTab? selected,
) {
  final iconOnly = <double>[];
  for (final tab in tabs) {
    final reason = '$prefix ${selected?.name}: ${tab.name}';
    final finder = _tab(prefix, tab);
    final rect = tester.getRect(finder);
    final iconFinder = find.descendant(of: finder, matching: find.byType(Icon));
    final icon = tester.getRect(iconFinder);
    final label = find.descendant(of: finder, matching: find.byType(Text));
    expect(rect.height, 48, reason: reason);
    expect(
      rect.width,
      greaterThanOrEqualTo(tabs.length > 4 ? 43.99 : 49.99),
      reason: reason,
    );
    expect(icon.center.dy, moreOrLessEquals(rect.center.dy), reason: reason);
    if (tab == selected) {
      final colors = _selectedColors(tester.element(finder));
      expect(_pill(tester, finder), colors.fill, reason: reason);
      expect(_scale(tester, finder), moreOrLessEquals(fitTabSelectedIconScale));
      expect(tester.widget<Icon>(iconFinder).icon, tab.selectedIcon);
      final text = find.descendant(of: finder, matching: find.text(tab.label));
      expect(tester.widget<Text>(text).style!.color, colors.ink);
      // The whole label is inside the pill and beside the icon.
      final place = tester.getRect(text);
      expect(place.left, greaterThanOrEqualTo(rect.left + 11), reason: reason);
      expect(place.right, lessThanOrEqualTo(rect.right - 11), reason: reason);
      expect(place.overlaps(icon), isFalse, reason: reason);
      final iconCentre = tester.getCenter(iconFinder).dx;
      final content = iconCentre < place.center.dx
          ? (iconCentre - 12 + place.right) / 2
          : (iconCentre + 12 + place.left) / 2;
      expect(content, moreOrLessEquals(rect.center.dx, epsilon: 1));
      expect(place.height, lessThanOrEqualTo(48), reason: reason);
    } else {
      expect(_pill(tester, finder).a, 0, reason: reason);
      expect(_scale(tester, finder), 1, reason: reason);
      expect(tester.widget<Icon>(iconFinder).icon, tab.icon);
      expect(icon.center.dx, moreOrLessEquals(rect.center.dx), reason: reason);
      // Only a badge may show text on an icon-only tab.
      expect(
        find.descendant(of: finder, matching: find.text(tab.label)),
        findsNothing,
      );
      if (label.evaluate().isNotEmpty) {
        expect(tab, AdminTab.notifications, reason: reason);
      }
      iconOnly.add(rect.width);
    }
  }
  for (final width in iconOnly) {
    expect(width, moreOrLessEquals(iconOnly.first, epsilon: .01));
    if (selected != null) {
      expect(width, lessThan(_width(tester, _tab(prefix, selected))));
    }
  }
  _expectNoOverlap(tester, [for (final tab in tabs) _tab(prefix, tab)]);
}

/// The approved pill and label colours of each mode.
({Color fill, Color ink}) _selectedColors(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? (fill: const Color(0xFF25302C), ink: const Color(0xFF9BD7B8))
    : (fill: const Color(0xFF52613B), ink: const Color(0xFFF9FAF3));

void main() {
  for (final role in _roles) {
    testWidgets('${role.name}: a tap expands the tab and contracts the last', (
      tester,
    ) async {
      final router = _router(role);
      await tester.pumpWidget(_app(router: router));
      await tester.pumpAndSettle();
      _expectSettledOn(tester, role.prefix, role.tabs, role.tabs.first);
      final capsule = tester.getRect(_capsule);
      expect(capsule.height, 60);

      for (final from in role.tabs) {
        for (final to in role.tabs) {
          if (from == to) continue;
          router.go(from.path);
          await tester.pumpAndSettle();
          final old = _tab(role.prefix, from);
          final next = _tab(role.prefix, to);
          final expanded = _width(tester, old);
          final contracted = _width(tester, next);
          await tester.tap(next);
          await tester.pump();
          await tester.pump();

          // The opened page's own bar starts where the tapped one was.
          final bar = find.ancestor(
            of: find.text('page ${to.name}'),
            matching: find.byType(Scaffold),
          );
          final oldNow = _tab(role.prefix, from, within: bar);
          final nextNow = _tab(role.prefix, to, within: bar);
          expect(_width(tester, oldNow), moreOrLessEquals(expanded));
          expect(_width(tester, nextNow), moreOrLessEquals(contracted));
          expect(_pill(tester, oldNow).a, 1);

          await tester.pump(AppMotion.tabBar * .5);
          final moved = AppMotion.tabBarCurve.transform(.5);
          expect(_width(tester, oldNow), lessThan(expanded));
          expect(_width(tester, nextNow), greaterThan(contracted));
          for (final (tab, share) in [(oldNow, 1 - moved), (nextNow, moved)]) {
            expect(_pill(tester, tab).a, moreOrLessEquals(share));
            expect(
              _scale(tester, tab),
              moreOrLessEquals(1 + (fitTabSelectedIconScale - 1) * share),
            );
          }
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, to.path);
          _expectSettledOn(tester, role.prefix, role.tabs, to);
          expect(tester.getRect(_capsule), capsule);
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('${role.name}: rapid taps end on the last tab', (tester) async {
      final router = _router(role);
      await tester.pumpWidget(_app(router: router));
      await tester.pumpAndSettle();
      final tabs = [...role.tabs.skip(1), ...role.tabs.reversed.skip(1)];
      for (final tab in [...tabs, ...tabs]) {
        await tester.tap(_tab(role.prefix, tab).last);
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.takeException(), isNull);
      }
      // Repeated taps on one tab change nothing.
      for (var i = 0; i < 5; i++) {
        await tester.tap(_tab(role.prefix, role.tabs[1]).last);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, role.tabs[1].path);
      _expectSettledOn(tester, role.prefix, role.tabs, role.tabs[1]);
      expect(tester.takeException(), isNull);
    });

    testWidgetsForEach(
      '${role.name}: fits every width in both modes',
      bothModes,
      (tester, mode) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        for (final (width, textScale) in [
          (320.0, 1.0),
          (320.0, 2.0),
          (390.0, 2.0),
          (1200.0, 1.0),
        ]) {
          tester.view.physicalSize = Size(width, 700);
          final router = _router(role);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            _app(
              router: router,
              mode: mode,
              textScale: textScale,
              unread: role.name == 'client' ? 120 : 3,
            ),
          );
          await tester.pumpAndSettle();
          if (role.name == 'client') {
            expect(role.tabs.map((tab) => tab.label), [
              'Home',
              'My Plan',
              'Support Chat',
              'Consultation',
            ]);
            // Unread notifications show on the Home bell, never on the bar.
            for (final absent in ['notifications', 'profile']) {
              expect(find.byKey(ValueKey('client_tab_$absent')), findsNothing);
            }
            expect(find.text('99+'), findsNothing);
          }
          final capsule = tester.getRect(_capsule);
          expect(capsule.height, 60);
          expect(capsule.center.dx, width / 2);
          expect(capsule.width, width == 1200 ? 480 : width - 24);
          expect(capsule.bottom, 700 - 12);
          for (final tab in role.tabs.reversed) {
            await tester.tap(_tab(role.prefix, tab));
            await tester.pump();
            for (var i = 0; i < 9; i++) {
              await tester.pump(const Duration(milliseconds: 40));
              expect(tester.takeException(), isNull);
            }
            await tester.pumpAndSettle();
            _expectSettledOn(tester, role.prefix, role.tabs, tab);
          }
        }
      },
    );

    testWidgets('${role.name}: screen readers get every tab as a button', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      String label(WorkspaceTab tab, int unread) =>
          tab == AdminTab.notifications && unread > 0
          ? 'Notifications, $unread unread'
          : tab.label;
      void expectButtons(WorkspaceTab selected, int unread) {
        for (final tab in role.tabs) {
          // One node per tab: the drawn label and count are not read again.
          final node = find.semantics
              .byLabel(RegExp('^${tab.label}'))
              .evaluate()
              .single;
          expect(node.childrenCount, 0, reason: tab.name);
          expect(
            node,
            matchesSemantics(
              label: label(tab, unread),
              isButton: true,
              hasSelectedState: true,
              isSelected: tab == selected,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasTapAction: true,
              hasFocusAction: true,
            ),
            reason: '${tab.name}, ${selected.name} selected, $unread unread',
          );
        }
        expect(find.semantics.byLabel('99+'), findsNothing);
      }

      // The real count is read, also where the badge shows "99+".
      for (final unread in [0, 3, 120]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_app(router: _router(role), unread: unread));
        await tester.pumpAndSettle();
        expectButtons(role.tabs.first, unread);
        for (final tab in role.tabs.reversed) {
          // Activated as a screen reader does, not by touch.
          tester.semantics.tap(find.semantics.byLabel(label(tab, unread)));
          await tester.pump();
          await tester.pump(AppMotion.tabBar * .5);
          expectButtons(tab, unread);
          await tester.pumpAndSettle();
          expectButtons(tab, unread);
        }
      }
      semantics.dispose();
    });
  }

  testWidgets('the capsule floats on the page, clear of insets and keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          home: const _InPlace(),
          mode: theme.brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
        ),
      );
      await tester.pumpAndSettle();
      final decoration =
          tester.widget<DecoratedBox>(_capsule).decoration as ShapeDecoration;
      expect(decoration.shape, const StadiumBorder());
      expect(decoration.color, theme.cardTheme.color);
      expect(decoration.shadows, hasLength(1));
    }
    final size = tester.getSize(_capsule);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    await tester.pumpAndSettle();
    expect(tester.getRect(_capsule).bottom, 800 - 34);
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getSize(_capsule), size);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page without a tab shows only icons, and back restores it', (
    tester,
  ) async {
    final role = _roles.first;
    final router = _router(role);
    await tester.pumpWidget(_app(router: router));
    await tester.pumpAndSettle();
    await tester.tap(_tab(role.prefix, ClientTab.plan));
    await tester.pumpAndSettle();

    router.push('/other');
    await tester.pumpAndSettle();
    expect(find.text('page other'), findsOneWidget);
    _expectSettledOn(tester, role.prefix, role.tabs, null);
    router.pop();
    await tester.pumpAndSettle();
    _expectSettledOn(tester, role.prefix, role.tabs, ClientTab.plan);

    router.go('/other');
    await tester.pumpAndSettle();
    await tester.tap(_tab(role.prefix, ClientTab.consultations));
    await tester.pumpAndSettle();
    _expectSettledOn(tester, role.prefix, role.tabs, ClientTab.consultations);
  });

  testWidgets('an interrupted change continues from what is shown', (
    tester,
  ) async {
    await tester.pumpWidget(_app(home: const _InPlace()));
    final tabs = [for (final tab in ClientTab.values) _tab('client_tab', tab)];
    final bar = tester.getRect(find.byType(FitTabBar));
    List<double> widths() => [for (final tab in tabs) _width(tester, tab)];
    double? labelOpacity(int index) {
      final label = find.descendant(
        of: tabs[index],
        matching: find.byType(Text),
      );
      return label.evaluate().isEmpty
          ? null
          : tester.widget<Text>(label).style!.color!.a;
    }

    await tester.tap(tabs[3]);
    await tester.pump();
    var last = widths();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final now = widths();
      expect(now[0], lessThan(last[0]));
      expect(now[3], greaterThan(last[3]));
      last = now;
    }
    // Two labels are never readable at the same time.
    expect(labelOpacity(0) ?? 0, lessThan(.2));
    expect(labelOpacity(3) ?? 0, lessThan(.2));

    // Turning to a third tab keeps every width on that frame.
    await tester.tap(tabs[1]);
    await tester.pump();
    for (final (index, width) in widths().indexed) {
      expect(width, moreOrLessEquals(last[index]));
    }
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final now = widths();
      for (final (index, width) in now.indexed) {
        // No frame jumps.
        expect((width - last[index]).abs(), lessThan(20));
      }
      last = now;
      // Only the tabs change: the bar keeps its place and size.
      expect(tester.getRect(find.byType(FitTabBar)), bar);
      _expectNoOverlap(tester, tabs);
    }
    await tester.pumpAndSettle();
    _expectSettledOn(tester, 'client_tab', ClientTab.values, ClientTab.plan);
  });

  testWidgets('a change takes 320 ms, and none with reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(_app(home: const _InPlace()));
    final plan = _tab('client_tab', ClientTab.plan);
    await tester.tap(plan);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_pill(tester, plan).a, lessThan(1));
    await tester.pump(const Duration(milliseconds: 20));
    _expectSettledOn(tester, 'client_tab', ClientTab.values, ClientTab.plan);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_app(home: const _InPlace(), reducedMotion: true));
    await tester.tap(_tab('client_tab', ClientTab.consultations));
    await tester.pump();
    _expectSettledOn(
      tester,
      'client_tab',
      ClientTab.values,
      ClientTab.consultations,
    );
  });

  testWidgets('a count stays readable and beside the label', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final role = _roles.last;
    for (final (mode, direction) in [
      (ThemeMode.light, TextDirection.ltr),
      (ThemeMode.dark, TextDirection.ltr),
      (ThemeMode.light, TextDirection.rtl),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          router: _router(role),
          mode: mode,
          direction: direction,
          textScale: 2,
          unread: 120,
        ),
      );
      await tester.pumpAndSettle();
      final key = WorkspaceTabBar.tabKey(role.prefix, AdminTab.notifications);
      double contrast() {
        final badge = tester.widget<Badge>(find.byKey(fitTabBadgeKey(key)));
        final values = [
          badge.backgroundColor!.computeLuminance(),
          badge.textColor!.computeLuminance(),
        ]..sort();
        return (values.last + .05) / (values.first + .05);
      }

      expect(contrast(), greaterThanOrEqualTo(4.5));
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      expect(contrast(), greaterThanOrEqualTo(4.5));
      expect(
        tester
            .getRect(find.text('99+'))
            .overlaps(tester.getRect(find.text('Notifications'))),
        isFalse,
      );
    }
  });

  testWidgets('a right-to-left bar is mirrored', (tester) async {
    await tester.pumpWidget(
      _app(home: const _InPlace(), direction: TextDirection.rtl),
    );
    for (final tab in ClientTab.values.reversed) {
      await tester.tap(_tab('client_tab', tab));
      await tester.pumpAndSettle();
      _expectSettledOn(tester, 'client_tab', ClientTab.values, tab);
      final finder = _tab('client_tab', tab);
      expect(
        tester.getRect(find.text(tab.label)).right,
        lessThan(
          tester
              .getRect(find.descendant(of: finder, matching: find.byType(Icon)))
              .left,
        ),
      );
    }
    expect(
      tester.getRect(_tab('client_tab', ClientTab.home)).left,
      greaterThan(tester.getRect(_tab('client_tab', ClientTab.plan)).left),
    );
  });
}
