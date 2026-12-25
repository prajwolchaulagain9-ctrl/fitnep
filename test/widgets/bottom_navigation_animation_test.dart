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
    overrides: [unreadNotificationCountProvider.overrideWithValue(3)],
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

final _pill = find.byKey(fitTabIndicatorKey);

/// The pill lies exactly on [selected], and only that icon is larger.
void _expectSettledOn(
  WidgetTester tester,
  String prefix,
  List<WorkspaceTab> tabs,
  WorkspaceTab selected,
) {
  final reason = '$prefix ${selected.name}';
  final tab = tester.getRect(_tab(prefix, selected));
  final pill = tester.getRect(_pill);
  expect(pill.center.dx, moreOrLessEquals(tab.center.dx), reason: reason);
  // Two pixels on each side separate neighbouring tabs.
  expect(pill.width, moreOrLessEquals(tab.width - 4), reason: reason);
  for (final tab in tabs) {
    expect(
      _scale(tester, _tab(prefix, tab)),
      moreOrLessEquals(tab == selected ? fitTabSelectedIconScale : 1),
      reason: '$reason: ${tab.name}',
    );
    final item = tester.widget<Icon>(
      find.descendant(of: _tab(prefix, tab), matching: find.byType(Icon)),
    );
    expect(item.icon, tab == selected ? tab.selectedIcon : tab.icon);
  }
}

void main() {
  for (final role in _roles) {
    testWidgets('${role.name}: the pill moves between every pair of tabs', (
      tester,
    ) async {
      final router = _router(role);
      await tester.pumpWidget(_app(router: router));
      await tester.pumpAndSettle();
      _expectSettledOn(tester, role.prefix, role.tabs, role.tabs.first);

      for (final from in role.tabs) {
        for (final to in role.tabs) {
          if (from == to) continue;
          router.go(from.path);
          await tester.pumpAndSettle();
          final start = tester.getRect(_tab(role.prefix, from)).center.dx;
          final end = tester.getRect(_tab(role.prefix, to)).center.dx;
          await tester.tap(_tab(role.prefix, to));
          await tester.pump();
          await tester.pump();

          // The opened page's own bar starts where the tapped one was.
          final bar = find.ancestor(
            of: find.text('page ${to.name}'),
            matching: find.byType(Scaffold),
          );
          double place() {
            final tabs = find.descendant(
              of: bar,
              matching: find.byType(FitTabBar),
            );
            final pill = find.descendant(of: bar, matching: _pill);
            return tester.getRect(pill).center.dx - tester.getRect(tabs).left;
          }

          expect(place(), moreOrLessEquals(start, epsilon: .5));
          await tester.pump(const Duration(milliseconds: 150));
          final moved = AppMotion.tabBarCurve.transform(.5);
          expect(
            place(),
            moreOrLessEquals(start + (end - start) * moved, epsilon: .5),
          );
          // One icon grows while the other shrinks, in step with the pill.
          for (final (tab, grown) in [(from, 1 - moved), (to, moved)]) {
            expect(
              _scale(tester, _tab(role.prefix, tab, within: bar)),
              moreOrLessEquals(
                1 + (fitTabSelectedIconScale - 1) * grown,
                epsilon: .001,
              ),
            );
          }
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, to.path);
          _expectSettledOn(tester, role.prefix, role.tabs, to);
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
        await tester.tap(_tab(role.prefix, tab).last, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 40));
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

    testWidgets('${role.name}: the pill fits at 320px with 2x text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final router = _router(role);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_app(router: router, mode: mode, textScale: 2));
        await tester.pumpAndSettle();
        for (final tab in role.tabs.reversed) {
          await tester.tap(_tab(role.prefix, tab));
          await tester.pumpAndSettle();
          _expectSettledOn(tester, role.prefix, role.tabs, tab);
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('a page without a tab hides the pill, and back restores it', (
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
    expect(_pill, findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    _expectSettledOn(tester, role.prefix, role.tabs, ClientTab.plan);

    // From a page without a tab the pill fades in on the tab, without a slide.
    router.go('/other');
    await tester.pumpAndSettle();
    await tester.tap(_tab(role.prefix, ClientTab.consultations));
    await tester.pumpAndSettle();
    _expectSettledOn(tester, role.prefix, role.tabs, ClientTab.consultations);
  });

  testWidgets('a move that is interrupted continues from where it is', (
    tester,
  ) async {
    await tester.pumpWidget(_app(home: const _InPlace()));
    final tabs = [
      for (final tab in ClientTab.values)
        tester.getRect(_tab('client_tab', tab)),
    ];
    final bar = tester.getRect(find.byType(FitTabBar));
    double pill() => tester.getRect(_pill).center.dx;

    await tester.tap(_tab('client_tab', ClientTab.consultations));
    await tester.pump();
    var last = pill();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(pill(), greaterThan(last));
      last = pill();
    }
    // Turning around keeps the pill where it is on that frame.
    await tester.tap(_tab('client_tab', ClientTab.home));
    await tester.pump();
    expect(pill(), moreOrLessEquals(last));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(pill(), lessThanOrEqualTo(last));
      last = pill();
      // Only painting changes: no tab and not the bar moves or resizes.
      expect(tester.getRect(find.byType(FitTabBar)), bar);
      for (final tab in ClientTab.values) {
        expect(tester.getRect(_tab('client_tab', tab)), tabs[tab.index]);
      }
    }
    await tester.pumpAndSettle();
    _expectSettledOn(tester, 'client_tab', ClientTab.values, ClientTab.home);
  });

  testWidgets('a move takes 300 ms, and none with reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(_app(home: const _InPlace()));
    await tester.tap(_tab('client_tab', ClientTab.plan));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    final target = tester.getRect(_tab('client_tab', ClientTab.plan)).center.dx;
    expect(tester.getRect(_pill).center.dx, lessThan(target));
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.getRect(_pill).center.dx, moreOrLessEquals(target));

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

  testWidgets('the pill follows a right-to-left layout', (tester) async {
    await tester.pumpWidget(
      _app(home: const _InPlace(), direction: TextDirection.rtl),
    );
    for (final tab in ClientTab.values.reversed) {
      await tester.tap(_tab('client_tab', tab));
      await tester.pumpAndSettle();
      _expectSettledOn(tester, 'client_tab', ClientTab.values, tab);
    }
  });
}
