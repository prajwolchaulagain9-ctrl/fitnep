import 'dart:async';

import 'package:fitnep/model/consultations/consultation.dart';
import 'package:fitnep/model/notifications/notification_destination_record.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/assigned_clients_page.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/authorization/pages/role_home_page.dart';
import 'package:fitnep/view/consultations/pages/dietitian_consultation_agenda_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_client_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_home_page.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_bottom_navigation.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_dashboard_app_bar.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_dashboard_summary.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_destination_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:fitnep/viewmodel/consultations/consultation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import 'dietitian_fakes.dart';

void main() {
  group('agenda summary', () {
    Consultation item(String id, DateTime at, [String status = 'scheduled']) =>
        Consultation.fromJson(consultationJson(id, at, status: status));

    test('counts today and the Sunday-to-Saturday Nepal week', () {
      // Wednesday 9 Dec 2026, 10:00 in Nepal.
      final now = nepalWallClockToUtc(DateTime(2026, 12, 9, 10));
      DateTime nepal(int day, int hour) =>
          nepalWallClockToUtc(DateTime(2026, 12, day, hour));
      final summary = summarizeDietitianAgenda([
        item('earlier-today', nepal(9, 8), 'completed'),
        item('later-today', nepal(9, 15)),
        item('cancelled-today', nepal(9, 11), 'cancelled'),
        item('sunday', nepal(6, 9)),
        item('saturday-late', nepal(12, 23)),
        item('previous-saturday', nepal(5, 12)),
        item('next-sunday', nepal(13, 6)),
      ], now);

      expect(summary.today.map((c) => c.id), ['earlier-today', 'later-today']);
      expect(summary.todayScheduled.map((c) => c.id), ['later-today']);
      expect(summary.thisWeekCount, 4);
      expect(summary.nextUpcoming?.id, 'later-today');
    });

    test('a late-evening UTC time counts on the next Nepal day', () {
      // 19:00 UTC on 8 Dec is 00:45 on 9 Dec in Nepal.
      final now = nepalWallClockToUtc(DateTime(2026, 12, 9, 9));
      final summary = summarizeDietitianAgenda([
        item('just-after-midnight', DateTime.utc(2026, 12, 8, 19)),
      ], now);
      expect(summary.today.single.id, 'just-after-midnight');
    });

    test('greeting name skips the Dt. title', () {
      expect(dietitianFirstName('Dt. Pratik Ojha'), 'Pratik');
      expect(dietitianFirstName('Anjana Gautam'), 'Anjana');
      expect(dietitianFirstName('  '), isNull);
    });
  });

  testWidgets(
    'dietitian tabs open every page and home never loads client lists',
    (tester) async {
      final api = DietitianApi(
        consultations: [
          consultationJson(
            'today',
            DateTime.now().add(const Duration(minutes: 30)),
          ),
        ],
      );
      final router = await _pumpRouter(tester, api, AppRoutes.dietitianHome);

      expect(find.byType(DietitianHomePage), findsOneWidget);
      expect(find.text('Hello, Pratik'), findsOneWidget);
      expect(find.byKey(const Key('dietitian_home_today_tile')), findsOne);
      expect(find.byKey(const Key('dietitian_home_week_tile')), findsOne);
      expect(api.paths, contains('dietitian/consultations'));
      expect(api.paths, isNot(contains('clients/assigned')));
      expect(
        api.paths.where((path) => path.startsWith('clients/')),
        isEmpty,
        reason: 'the home screen must not read client records',
      );

      final expectations = <DietitianTab, (String, Type)>{
        DietitianTab.clients: (AppRoutes.assignedClients, AssignedClientsPage),
        DietitianTab.agenda: (
          AppRoutes.dietitianConsultations,
          DietitianConsultationAgendaPage,
        ),
        DietitianTab.profile: (AppRoutes.ownProfile, ProfilePage),
        DietitianTab.home: (AppRoutes.dietitianHome, DietitianHomePage),
      };
      for (final MapEntry(key: tab, value: (path, page))
          in expectations.entries) {
        await tester.tap(find.byKey(ValueKey('dietitian_tab_${tab.name}')));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(find.byType(page), findsOneWidget, reason: tab.label);
        final bar = tester.widget<DietitianBottomNavigation>(
          find.byType(DietitianBottomNavigation),
        );
        expect(bar.current, tab);
        expect(tester.takeException(), isNull);
      }

      final shortcut = find.byKey(const Key('dietitian_home_clients_action'));
      await tester.scrollUntilVisible(
        shortcut,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(find.byType(AssignedClientsPage), findsOneWidget);
      expect(find.text('Package: Active'), findsOneWidget);
      expect(find.text('Plan: Returned'), findsOneWidget);
      expect(find.text('Intake: Pending information'), findsOneWidget);
    },
  );

  group('D1 top bar and navigation', () {
    const prefix = DietitianHomePage.keyPrefix;
    final bell = find.byKey(RoleDashboardAppBar.notificationsKey(prefix));
    final badge = find.byKey(RoleDashboardAppBar.notificationsBadgeKey(prefix));
    final avatar = find.byKey(RoleDashboardAppBar.profileKey(prefix));

    testWidgets('four tabs, no side menu or sign-out icon on Home', (
      tester,
    ) async {
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      expect(DietitianTab.values.map((tab) => tab.label), [
        'Home',
        'Clients',
        'Agenda',
        'Profile',
      ]);
      expect(
        find.byKey(const ValueKey('dietitian_tab_notifications')),
        findsNothing,
      );
      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(RoleNavigationDrawer), findsNothing);
      expect(find.byTooltip('Open navigation menu'), findsNothing);
      expect(find.byTooltip('Sign out'), findsNothing);
      expect(find.text('Dietitian dashboard'), findsOneWidget);
      expect(bell.hitTestable(), findsOneWidget);
      expect(avatar.hitTestable(), findsOneWidget);
      // Initials of the signed-in dietitian.
      expect(
        find.descendant(of: avatar, matching: find.byType(CircleAvatar)),
        findsOneWidget,
      );
    });

    testWidgets('the bell shows the unread count and opens Notifications', (
      tester,
    ) async {
      final router = await _pumpRouter(
        tester,
        DietitianApi(),
        AppRoutes.dietitianHome,
        unread: 3,
      );
      expect(badge, findsOneWidget);
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsOneWidget,
      );
      expect(find.byTooltip('Notifications, 3 unread'), findsOneWidget);

      await tester.tap(bell);
      await tester.pumpAndSettle();
      // The existing Notifications route, opened on top of Home (as the
      // client bell does), with the bar and no tab selected.
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        AppRoutes.notifications,
      );
      expect(find.byType(NotificationsPage), findsOneWidget);
      final bar = tester.widget<DietitianBottomNavigation>(
        find.byType(DietitianBottomNavigation),
      );
      expect(bar.current, isNull);
      // Every tab still works from there.
      await tester.tap(find.byKey(const ValueKey('dietitian_tab_agenda')));
      await tester.pumpAndSettle();
      expect(find.byType(DietitianConsultationAgendaPage), findsOneWidget);
    });

    testWidgets('no unread notifications: no badge, plain tooltip', (
      tester,
    ) async {
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      expect(badge, findsNothing);
      expect(find.byTooltip('Notifications'), findsOneWidget);
    });

    testWidgets('the avatar opens Profile with Appearance and confirmed '
        'sign-out', (tester) async {
      final router = await _pumpRouter(
        tester,
        DietitianApi(),
        AppRoutes.dietitianHome,
      );
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/account/profile',
      );
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(
        tester
            .widget<DietitianBottomNavigation>(
              find.byType(DietitianBottomNavigation),
            )
            .current,
        DietitianTab.profile,
      );
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('account_appearance')),
        200,
        scrollable: scrollable,
      );
      expect(find.byKey(const Key('account_appearance')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('account_sign_out')),
        200,
        scrollable: scrollable,
      );
      await tester.tap(find.byKey(const Key('account_sign_out')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsNothing);
      expect(find.byType(ProfilePage), findsOneWidget);
    });

    testWidgets('every former side-menu destination is still reachable', (
      tester,
    ) async {
      // What the removed side menu offered a dietitian.
      final menu = menusForRole(FitNepRole.dietitian);
      expect(menu, isNotEmpty);
      // What Home reaches in one tap: tabs, bell, avatar and shortcuts.
      final reachable = {
        for (final tab in DietitianTab.values) tab.path,
        AppRoutes.notifications,
        AppRoutes.ownProfile,
        AppRoutes.dietitianMealLibrary,
        AppRoutes.dietitianExchangeLists,
      };
      for (final item in menu) {
        expect(reachable, contains(item.path), reason: item.label);
      }
      // The Home actions and tools that back this list are still on Home
      // (D2a replaced the duplicate shortcut rows with quick actions).
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      for (final key in [
        'dietitian_home_clients_action',
        'dietitian_home_agenda_action',
        'dietitian_home_meal_library_shortcut',
        'dietitian_home_exchange_lists_shortcut',
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
    });
  });

  testWidgets('staff and admin keep their pages without dietitian tabs', (
    tester,
  ) async {
    await _pumpRouter(
      tester,
      DietitianApi(role: 'staff'),
      AppRoutes.assignedClients,
      role: FitNepRole.staff,
    );
    expect(find.byType(AssignedClientsPage), findsOneWidget);
    expect(find.byType(DietitianBottomNavigation), findsNothing);

    await _pumpRouter(
      tester,
      DietitianApi(role: 'admin'),
      AppRoutes.ownProfile,
      role: FitNepRole.admin,
    );
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.byType(DietitianBottomNavigation), findsNothing);
  });

  testWidgets('client overview shows the client and opens existing pages', (
    tester,
  ) async {
    final api = DietitianApi();
    await _pumpRouter(tester, api, '/dietitian/assigned-clients/client-1');

    expect(find.byType(DietitianClientPage), findsOneWidget);
    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('AS'), findsOneWidget);
    expect(find.text('asha@example.test'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Assigned at'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Assigned at'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Records and diet plans'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    final records = find.text('Records and diet plans');
    final intake = find.text('Open full intake form');
    expect(
      tester.getTopLeft(records).dy,
      lessThan(tester.getTopLeft(intake).dy),
    );
    expect(api.paths, contains('clients/client-1/onboarding'));
    expect(api.paths, contains('clients/client-1/consultations'));

    await tester.tap(records);
    await tester.pumpAndSettle();
    expect(find.byType(ClientRecordsPage), findsOneWidget);
    expect(api.paths, contains('clients/client-1/diet-plans'));
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('dietitian screens fit 320px at 2x text ($mode)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final soon = DateTime.now().add(const Duration(minutes: 20));
      final api = DietitianApi(
        consultations: [
          consultationJson(
            'a',
            soon,
            client: 'Asha Sharma Thapa Magar Bhandari',
          ),
          consultationJson(
            'b',
            DateTime.now().subtract(const Duration(days: 2)),
            status: 'completed',
          ),
          consultationJson(
            'c',
            DateTime.now().subtract(const Duration(days: 3)),
            status: 'cancelled',
          ),
        ],
      );
      for (final path in [
        AppRoutes.dietitianHome,
        AppRoutes.assignedClients,
        AppRoutes.dietitianConsultations,
        '/dietitian/assigned-clients/client-1',
      ]) {
        await _pumpRouter(tester, api, path, mode: mode, textScale: 2);
        expect(tester.takeException(), isNull, reason: path);
        if (path == AppRoutes.dietitianHome) {
          // The bell and avatar stay on screen next to the title.
          for (final key in [
            RoleDashboardAppBar.notificationsKey(DietitianHomePage.keyPrefix),
            RoleDashboardAppBar.profileKey(DietitianHomePage.keyPrefix),
          ]) {
            final rect = tester.getRect(find.byKey(key));
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(320));
            expect(find.byKey(key).hitTestable(), findsOneWidget);
          }
        }
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          await tester.fling(scrollable.first, const Offset(0, -2000), 3000);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$path scrolled');
        }
      }
    });
  }

  group('D2a workspace Home', () {
    Finder byKey(String key) => find.byKey(Key(key));
    Finder scrollable() => find.byType(Scrollable).first;

    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(finder, 200, scrollable: scrollable());
      await tester.pumpAndSettle();
    }

    String location(GoRouter router) =>
        router.routerDelegate.currentConfiguration.last.matchedLocation;

    testWidgets('real figures, quick actions, agenda and tools, in order', (
      tester,
    ) async {
      final api = DietitianApi(
        consultations: [
          consultationJson(
            'soon',
            DateTime.now().add(const Duration(minutes: 30)),
          ),
        ],
      );
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);

      final stats = byKey('dietitian_home_stats');
      expect(stats, findsOneWidget);
      Finder inStat(String key, String text) =>
          find.descendant(of: byKey(key), matching: find.text(text));
      expect(
        inStat('dietitian_home_today_tile', "Today's consultations"),
        findsOneWidget,
      );
      expect(
        inStat('dietitian_home_today_tile', '1 still scheduled'),
        findsOneWidget,
      );
      expect(inStat('dietitian_home_week_tile', 'This week'), findsOneWidget);
      // Only the two figures the agenda provides; no invented counts.
      for (final text in [
        'Assigned clients',
        'Pending plans',
        'New messages',
        'Plans',
        'Chat',
        'Shortcuts',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      for (final key in [
        'dietitian_home_clients_shortcut',
        'dietitian_home_agenda_shortcut',
        'dietitian_home_notifications_shortcut',
      ]) {
        expect(byKey(key), findsNothing, reason: key);
      }

      // Order: stats, quick actions, today's agenda, tools.
      final order = <double>[];
      for (final finder in [
        stats,
        find.widgetWithText(SectionHeader, 'Quick actions'),
        find.widgetWithText(SectionHeader, "Today's agenda"),
        find.widgetWithText(SectionHeader, 'Tools'),
      ]) {
        await reveal(tester, finder);
        order.add(
          tester.getTopLeft(finder).dy +
              tester.state<ScrollableState>(scrollable()).position.pixels,
        );
      }
      expect(order, [...order]..sort());
      expect(
        find.descendant(
          of: find.byType(DietitianHomePage),
          matching: find.text('Asha Sharma'),
        ),
        findsWidgets,
      );
      expect(api.paths.where((path) => path.startsWith('clients/')), isEmpty);
    });

    testWidgets('every action opens its existing destination', (tester) async {
      final cases = <(String, String)>[
        ('dietitian_home_today_tile', AppRoutes.dietitianConsultations),
        ('dietitian_home_week_tile', AppRoutes.dietitianConsultations),
        ('dietitian_home_clients_action', AppRoutes.assignedClients),
        ('dietitian_home_agenda_action', AppRoutes.dietitianConsultations),
        (
          'dietitian_home_meal_library_shortcut',
          AppRoutes.dietitianMealLibrary,
        ),
        (
          'dietitian_home_exchange_lists_shortcut',
          AppRoutes.dietitianExchangeLists,
        ),
      ];
      for (final (key, path) in cases) {
        final router = await _pumpRouter(
          tester,
          DietitianApi(),
          AppRoutes.dietitianHome,
        );
        await reveal(tester, byKey(key));
        await tester.tap(byKey(key));
        await tester.pumpAndSettle();
        expect(location(router), path, reason: key);
      }
      // Quick actions switch tabs, so the bar follows.
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      await tester.tap(byKey('dietitian_home_clients_action'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DietitianBottomNavigation>(
              find.byType(DietitianBottomNavigation),
            )
            .current,
        DietitianTab.clients,
      );
    });

    testWidgets('a failed agenda shows the shared error state and retries', (
      tester,
    ) async {
      final api = DietitianApi(
        failedAgendaLoads: 1,
        consultations: [
          consultationJson(
            'soon',
            DateTime.now().add(const Duration(minutes: 30)),
          ),
        ],
      );
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      final error = byKey('dietitian_home_agenda_error');
      expect(error, findsOneWidget);
      expect(
        find.descendant(of: error, matching: find.byType(FitErrorState)),
        findsOneWidget,
      );
      expect(find.text('Your agenda could not be loaded'), findsOneWidget);
      // No figures or agenda from a failed load; actions and tools remain.
      expect(byKey('dietitian_home_stats'), findsNothing);
      expect(find.text("Today's agenda"), findsNothing);
      await reveal(tester, byKey('dietitian_home_clients_action'));
      await reveal(tester, byKey('dietitian_home_meal_library_shortcut'));

      await tester.scrollUntilVisible(
        find.byKey(const Key('fit_error_retry')),
        -200,
        scrollable: scrollable(),
      );
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      await tester.fling(scrollable(), const Offset(0, 2000), 3000);
      await tester.pumpAndSettle();
      expect(byKey('dietitian_home_stats'), findsOneWidget);
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(2),
      );
    });

    testWidgets('shows the shared loading state while the agenda loads', (
      tester,
    ) async {
      final api = DietitianApi();
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          dietitianConsultationsProvider.overrideWith(
            (ref) => Completer<List<Consultation>>().future,
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const DietitianHomePage(),
          ),
        ),
      );
      await tester.pump();
      expect(byKey('dietitian_home_agenda_loading'), findsOneWidget);
      expect(find.byType(FitLoadingState), findsOneWidget);
      expect(byKey('dietitian_home_stats'), findsNothing);
      expect(api.paths, isEmpty);
    });

    testWidgets('no consultations today names the next one', (tester) async {
      await _pumpRouter(
        tester,
        DietitianApi(
          consultations: [
            consultationJson(
              'later',
              DateTime.now().add(const Duration(days: 3)),
              client: 'Maya Gurung',
            ),
          ],
        ),
        AppRoutes.dietitianHome,
      );
      expect(
        find.descendant(
          of: byKey('dietitian_home_today_tile'),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
      final empty = byKey('dietitian_home_no_consultations');
      await reveal(tester, empty);
      expect(
        find.descendant(
          of: empty,
          matching: find.text('No consultations today'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: empty,
          matching: find.textContaining('with Maya Gurung'),
        ),
        findsOneWidget,
      );
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('fits 320px at ${scale}x text (${mode.name})', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await _pumpRouter(
            tester,
            DietitianApi(
              consultations: [
                consultationJson(
                  'soon',
                  DateTime.now().add(const Duration(minutes: 20)),
                  client: 'Asha Sharma Thapa Magar Bhandari',
                ),
              ],
            ),
            AppRoutes.dietitianHome,
            mode: mode,
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          await reveal(tester, byKey('dietitian_home_stats'));
          expect(
            Theme.of(tester.element(byKey('dietitian_home_stats'))).brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
          Rect rect(String key) => tester.getRect(byKey(key));
          // Side by side with normal text, stacked with 2x text.
          final today = rect('dietitian_home_today_tile');
          final week = rect('dietitian_home_week_tile');
          if (scale == 1) {
            expect(week.top, today.top);
          } else {
            expect(week.top, greaterThanOrEqualTo(today.bottom));
          }
          for (final key in [
            'dietitian_home_today_tile',
            'dietitian_home_week_tile',
            'dietitian_home_clients_action',
            'dietitian_home_agenda_action',
            'dietitian_home_meal_library_shortcut',
            'dietitian_home_exchange_lists_shortcut',
          ]) {
            await reveal(tester, byKey(key));
            expect(tester.takeException(), isNull, reason: key);
            final box = rect(key);
            expect(box.left, greaterThanOrEqualTo(0), reason: key);
            expect(box.right, lessThanOrEqualTo(320), reason: key);
            if (key == 'dietitian_home_agenda_action') {
              // The two quick actions share a row and a height.
              final clients = rect('dietitian_home_clients_action');
              expect(clients.top, box.top);
              expect(clients.height, box.height);
              expect(clients.height, greaterThanOrEqualTo(48));
            }
          }
        });
      }
    }
  });
}

Future<GoRouter> _pumpRouter(
  WidgetTester tester,
  DietitianApi api,
  String location, {
  FitNepRole role = FitNepRole.dietitian,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  int? unread,
}) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      if (unread != null)
        unreadNotificationCountProvider.overrideWithValue(unread),
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'dietitian-1',
          role: role,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(dietitianAccount(role)),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      notificationDestinationProvider.overrideWith(
        (ref, request) async => const NotificationDestinationRecord(
          id: 'client-1',
          title: 'Asha Sharma',
          description: null,
          fields: [
            NotificationDestinationField(
              label: 'Email',
              value: 'asha@example.test',
            ),
            NotificationDestinationField(
              label: 'Assigned at',
              value: '1 Dec 2026',
            ),
          ],
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(location);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}
