import 'dart:async';

import 'package:fitnep/view/shared/top_back_button.dart';
import 'package:fitnep/model/consultations/consultation.dart';
import 'package:fitnep/model/notifications/notification_destination_record.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/model/support_chat/support_chat_quick_reply.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/follow_ups.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/authorization/pages/assigned_clients_page.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/consultations/pages/dietitian_consultation_agenda_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_client_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_escalated_requests_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_home_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_staff_support_history_page.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_bottom_navigation.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_dashboard_app_bar.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/account/own_profile_controller.dart'
    show greetingName;
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_dashboard_summary.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_destination_controller.dart';
import 'package:fitnep/viewmodel/support_chat/support_chat_quick_replies.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:fitnep/viewmodel/consultations/consultation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/support_chat_server.dart';
import 'dietitian_fakes.dart';

// 23:57 in Nepal, near the boundary that exposed the CI failures.
final _dashboardNow = DateTime.utc(2026, 12, 9, 18, 12);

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
      expect(greetingName('Dt. Pratik Ojha'), 'Pratik');
      expect(greetingName('Anjana Gautam'), 'Anjana');
      expect(greetingName('  '), isNull);
    });
  });

  testWidgets(
    'dietitian tabs open every page and home never loads client lists',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi(
        consultations: [consultationJson('today', _dashboardNow)],
      );
      final router = await _pumpRouter(tester, api, AppRoutes.dietitianHome);

      expect(find.byType(DietitianHomePage), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'^👋 Good \w+, Pratik$')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('dietitian_home_task_today')), findsOne);
      expect(find.byKey(const Key('dietitian_home_assigned_tile')), findsOne);
      expect(find.byKey(const Key('dietitian_home_review_tile')), findsOne);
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
        // Tabs are not deeper pages: no back arrow.
        expect(
          find.byKey(TopBackButton.buttonKey),
          findsNothing,
          reason: tab.label,
        );
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byKey(const ValueKey('dietitian_tab_clients')));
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
    final signOut = find.byKey(RoleDashboardAppBar.signOutKey(prefix));

    testWidgets('Home has four tabs and sign-out in the top bar', (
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
      expect(find.byTooltip('Open navigation menu'), findsNothing);
      expect(find.byTooltip('Sign out'), findsOneWidget);
      expect(find.text('Dietitian dashboard'), findsOneWidget);
      expect(bell.hitTestable(), findsOneWidget);
      expect(avatar.hitTestable(), findsOneWidget);
      expect(signOut.hitTestable(), findsOneWidget);
      // Initials of the signed-in dietitian.
      expect(
        find.descendant(of: avatar, matching: find.byType(CircleAvatar)),
        findsOneWidget,
      );
      await tester.tap(signOut);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(DietitianHomePage), findsOneWidget);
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
      // The back arrow at the top right returns to Home.
      final back = find.byKey(TopBackButton.buttonKey);
      expect(
        tester.getCenter(back).dx,
        greaterThan(tester.getSize(find.byType(NotificationsPage)).width / 2),
      );
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byType(DietitianHomePage), findsOneWidget);
      expect(back, findsNothing);
      router.push(AppRoutes.notifications);
      await tester.pumpAndSettle();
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
      // Sign out has its own button beside the avatar. It asks first, like
      // the one in Profile.
      await tester.tap(signOut);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsNothing);
      expect(router.routeInformationProvider.value.uri.path, '/dietitian/home');
      // The avatar opens Profile at once.
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/account/profile',
      );
      // Sign out also stays in Profile's top bar.
      expect(find.byTooltip('Sign out'), findsOneWidget);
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
      // Clients and Agenda are bottom tabs (the Home shortcuts were removed);
      // the tools stay on Home.
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      for (final tab in [DietitianTab.clients, DietitianTab.agenda]) {
        expect(
          find.byKey(ValueKey('dietitian_tab_${tab.name}')),
          findsOneWidget,
          reason: tab.label,
        );
      }
      for (final key in [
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

  testWidgets('dietitian Tools opens a private quick reply library', (
    tester,
  ) async {
    final loadedFor = <String>[];
    final api = DietitianApi();
    await _pumpRouter(
      tester,
      api,
      AppRoutes.dietitianHome,
      loadQuickReplies: (uid) {
        loadedFor.add(uid);
        return const [
          SupportChatQuickReply(
            id: 'personal',
            title: 'Consultation reminder',
            text: 'Please confirm whether you can attend.',
            revision: 1,
          ),
        ];
      },
    );
    expect(loadedFor, isEmpty);
    final tool = find.byKey(const Key('dietitian_home_quick_replies_shortcut'));
    await tester.scrollUntilVisible(
      tool,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: tool, matching: find.text('Quick replies')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close quick replies'), findsOneWidget);
    expect(loadedFor, ['dietitian-1']);
    expect(find.text('Consultation reminder'), findsOneWidget);
    expect(find.text('New reply'), findsOneWidget);
    expect(
      api.paths.where((path) => path.startsWith('support-chat/')),
      isEmpty,
    );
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
      find.text('Meal adherence'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Meal adherence'), findsOneWidget);
    expect(
      api.paths,
      contains('dietitian/assigned-clients/client-1/meal-adherence'),
    );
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

    await tester.ensureVisible(records);
    await tester.pumpAndSettle();
    await tester.tap(records);
    await tester.pumpAndSettle();
    expect(find.byType(ClientRecordsPage), findsOneWidget);
    expect(api.paths, contains('clients/client-1/diet-plans'));
  });

  testWidgets(
    'client Food alternatives opens approvals and the matching history context',
    (tester) async {
      final api = _ClientApprovalApi();
      await _pumpRouter(tester, api, '/dietitian/assigned-clients/client-1');
      final action = find.text('Food alternatives');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Food Alternatives'), findsOneWidget);
      expect(find.text('Asha Sharma'), findsOneWidget);
      expect(find.text('Add approval'), findsOneWidget);
      expect(api.approvalClient, 'client-1');
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Include general changes'), findsOneWidget);
      expect(api.historyClient, 'client-1');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(DietitianClientPage), findsOneWidget);
    },
  );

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
          // The account actions fit beside the title.
          for (final key in [
            RoleDashboardAppBar.notificationsKey(DietitianHomePage.keyPrefix),
            RoleDashboardAppBar.profileKey(DietitianHomePage.keyPrefix),
            RoleDashboardAppBar.signOutKey(DietitianHomePage.keyPrefix),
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

    testWidgets('real figures, Your Tasks and tools, in order', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi(
        consultations: [consultationJson('soon', _dashboardNow)],
      );
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);

      final stats = byKey('dietitian_home_stats');
      await reveal(tester, stats);
      Finder inStat(String key, String text) =>
          find.descendant(of: byKey(key), matching: find.text(text));
      expect(inStat('dietitian_home_assigned_tile', '4'), findsOneWidget);
      expect(
        inStat('dietitian_home_assigned_tile', 'Assigned clients'),
        findsOneWidget,
      );
      expect(inStat('dietitian_home_review_tile', '1'), findsOneWidget);
      expect(
        inStat('dietitian_home_review_tile', 'Waiting for staff'),
        findsOneWidget,
      );
      expect(
        inStat('dietitian_home_review_tile', 'Plans sent for review'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: stats, matching: find.byType(FitCard)),
        findsNWidgets(2),
      );
      expect(byKey('dietitian_home_week_tile'), findsNothing);
      for (final text in [
        'This week',
        'Awaiting review',
        'Pending plans',
        'Plans',
        'Chat',
        'Shortcuts',
        'Quick actions',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      for (final key in [
        'dietitian_home_clients_action',
        'dietitian_home_agenda_action',
        'dietitian_home_clients_shortcut',
        'dietitian_home_agenda_shortcut',
        'dietitian_home_notifications_shortcut',
      ]) {
        expect(byKey(key), findsNothing, reason: key);
      }

      // Your Tasks: rows with real counts from the summary and the agenda.
      final tasks = byKey('dietitian_home_tasks');
      await reveal(tester, tasks);
      Finder inTask(String key, String text) =>
          find.descendant(of: byKey(key), matching: find.text(text));
      for (final (key, title, description, count) in [
        (
          'dietitian_home_task_prepare',
          'Meal Plans to Prepare',
          'Assigned clients awaiting meal plans',
          '3',
        ),
        (
          'dietitian_home_task_revise',
          'Plans to Revise',
          'Meal plans requiring revision',
          '2',
        ),
        (
          'dietitian_home_task_today',
          "Today's consultations",
          'Still scheduled for today',
          '1',
        ),
      ]) {
        expect(inTask(key, title), findsOneWidget, reason: key);
        expect(inTask(key, description), findsOneWidget, reason: key);
        expect(inTask(key, count), findsOneWidget, reason: key);
        // The count sits at the right end of its row.
        expect(
          tester.getTopRight(inTask(key, count)).dx,
          greaterThan(tester.getTopRight(inTask(key, description)).dx),
          reason: key,
        );
      }
      expect(
        tester.getSemantics(byKey('dietitian_home_task_prepare')),
        matchesSemantics(
          label:
              'Meal Plans to Prepare, Assigned clients awaiting meal '
              'plans, 3',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(
        find.descendant(of: tasks, matching: find.byType(FitCard)),
        findsOneWidget,
      );
      // The agenda section is gone; its data feeds only Today's card.
      for (final text in [
        "Today's agenda",
        'No consultations today',
        'Your Tasks',
      ]) {
        expect(
          find.text(text),
          text == 'Your Tasks' ? findsOneWidget : findsNothing,
          reason: text,
        );
      }
      expect(byKey('dietitian_home_no_consultations'), findsNothing);

      // Most urgent first (measured from the top).
      tester.state<ScrollableState>(scrollable()).position.jumpTo(0);
      await tester.pumpAndSettle();
      final order = <double>[];
      for (final finder in [
        byKey('dietitian_home_intake_reviews'),
        byKey('dietitian_home_open_concerns'),
        byKey('dietitian_home_task_revise'),
        byKey('dietitian_home_task_today'),
        byKey('dietitian_home_task_prepare'),
        stats,
        byKey('dietitian_home_work_summary'),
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
        findsNothing,
      );
      expect(api.paths.where((path) => path.startsWith('clients/')), isEmpty);
      // One request per source.
      expect(
        api.paths.where((path) => path == 'dietitian/dashboard-summary'),
        hasLength(1),
      );
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(1),
      );
    });

    testWidgets('every action opens its existing destination', (tester) async {
      final cases = <(String, String)>[
        ('dietitian_home_intake_reviews', AppRoutes.dietitianIntakeReviews),
        ('dietitian_home_assigned_tile', AppRoutes.assignedClients),
        ('dietitian_home_review_tile', AppRoutes.assignedClients),
        ('dietitian_home_task_today', AppRoutes.dietitianConsultations),
        ('dietitian_home_task_prepare', AppRoutes.assignedClients),
        ('dietitian_home_task_revise', AppRoutes.assignedClients),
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
          DietitianApi(
            consultations: [consultationJson('soon', _dashboardNow)],
          ),
          AppRoutes.dietitianHome,
        );
        await reveal(tester, byKey(key));
        await tester.ensureVisible(byKey(key));
        await tester.pumpAndSettle();
        await tester.tap(byKey(key));
        await tester.pumpAndSettle();
        expect(location(router), path, reason: key);
      }
      // The figures switch tabs, so the bar follows.
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      await reveal(tester, byKey('dietitian_home_assigned_tile'));
      await tester.tap(byKey('dietitian_home_assigned_tile'));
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
      // Keep both the follow-up card and the sections below it in view.
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi(
        failedAgendaLoads: 1,
        consultations: [consultationJson('soon', _dashboardNow)],
      );
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      final error = byKey('dietitian_home_agenda_error');
      await tester.ensureVisible(error);
      expect(error, findsOneWidget);
      expect(
        find.descendant(of: error, matching: find.byType(FitErrorState)),
        findsOneWidget,
      );
      expect(find.text('Your agenda could not be loaded'), findsOneWidget);
      // No agenda figure or list from a failed load ("—", never a number);
      // the summary figures, actions and tools remain.
      Finder inToday(String text) => find.descendant(
        of: byKey('dietitian_home_task_today'),
        matching: find.text(text),
      );
      expect(inToday('—'), findsOneWidget);
      expect(inToday('0'), findsNothing);
      expect(
        find.descendant(
          of: byKey('dietitian_home_assigned_tile'),
          matching: find.text('4'),
        ),
        findsOneWidget,
      );
      expect(find.text("Today's agenda"), findsNothing);
      await reveal(tester, byKey('dietitian_home_meal_library_shortcut'));

      final retry = find.descendant(
        of: error,
        matching: find.byKey(const Key('fit_error_retry')),
      );
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      await tester.ensureVisible(byKey('dietitian_home_task_today'));
      await tester.pumpAndSettle();
      expect(inToday('1'), findsOneWidget);
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(2),
      );
      // Retrying the agenda does not reload the summary.
      expect(
        api.paths.where((path) => path == 'dietitian/dashboard-summary'),
        hasLength(1),
      );
    });

    testWidgets('Today waits for the agenda; Home shows no agenda list', (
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
      expect(byKey('dietitian_home_agenda_loading'), findsNothing);
      expect(find.byType(FitLoadingState), findsNothing);
      // The Today figure waits too, with no number.
      expect(
        find.descendant(
          of: byKey('dietitian_home_task_today'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(api.paths, isEmpty);
    });

    testWidgets('no consultations today leaves the row out', (tester) async {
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
      await reveal(tester, byKey('dietitian_home_tasks'));
      expect(byKey('dietitian_home_task_today'), findsNothing);
      expect(byKey('dietitian_home_no_consultations'), findsNothing);
      expect(find.text('No consultations today'), findsNothing);
      expect(find.textContaining('Maya Gurung'), findsNothing);
    });

    const nothingOpen = {
      'assigned_clients': 2,
      'intakes_to_review': 0,
      'plans_awaiting_review': 3,
      'plans_to_prepare': 0,
      'plans_returned': 0,
    };
    SupportChatRepository noConcerns() => FakeSupportChatServer(
      senderId: 'dietitian-1',
      senderRole: 'dietitian',
    ).repository;
    final allClear = byKey('dietitian_home_all_clear');

    testWidgets('with nothing open, Home says so and drops empty sections', (
      tester,
    ) async {
      await _pumpRouter(
        tester,
        DietitianApi(summary: nothingOpen),
        AppRoutes.dietitianHome,
        chat: noConcerns(),
      );
      expect(allClear, findsOneWidget);
      expect(find.text("You're all caught up"), findsOneWidget);
      expect(byKey('dietitian_home_attention'), findsNothing);
      expect(byKey('dietitian_home_tasks'), findsNothing);
      expect(find.text('Client follow-ups'), findsNothing);
      // Plans with staff stay visible and do not count as open work.
      await reveal(tester, byKey('dietitian_home_stats'));
      expect(
        find.descendant(
          of: byKey('dietitian_home_review_tile'),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      await reveal(tester, byKey('dietitian_home_open_tasks'));
      expect(
        find.descendant(
          of: byKey('dietitian_home_open_tasks'),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a missing or failed source never looks like no work', (
      tester,
    ) async {
      final cases = <(String, DietitianApi, SupportChatRepository?)>[
        ('concerns failed', DietitianApi(summary: nothingOpen), null),
        (
          'agenda failed',
          DietitianApi(summary: nothingOpen, failedAgendaLoads: 1),
          noConcerns(),
        ),
        (
          'summary failed',
          DietitianApi(summary: nothingOpen, failedSummaryLoads: 1),
          noConcerns(),
        ),
        (
          'older server without the intake count',
          DietitianApi(summary: {...nothingOpen}..remove('intakes_to_review')),
          noConcerns(),
        ),
      ];
      for (final (name, api, chat) in cases) {
        await _pumpRouter(tester, api, AppRoutes.dietitianHome, chat: chat);
        expect(allClear, findsNothing, reason: name);
        await reveal(tester, byKey('dietitian_home_open_tasks'));
        expect(
          find.descendant(
            of: byKey('dietitian_home_open_tasks'),
            matching: find.text('—'),
          ),
          findsOneWidget,
          reason: name,
        );
      }
      // One open task is enough.
      await _pumpRouter(
        tester,
        DietitianApi(summary: {...nothingOpen, 'plans_returned': 1}),
        AppRoutes.dietitianHome,
        chat: noConcerns(),
      );
      expect(allClear, findsNothing);
      expect(byKey('dietitian_home_attention'), findsNothing);
      expect(byKey('dietitian_home_task_revise'), findsOneWidget);
      expect(byKey('dietitian_home_task_prepare'), findsNothing);
    });

    testWidgets('Your work switches between today and this month', (
      tester,
    ) async {
      final api = DietitianApi()..failedTaskSummaries = 1;
      await _pumpRouter(
        tester,
        api,
        AppRoutes.dietitianHome,
        chat: noConcerns(),
      );
      Finder done(String key, String text) => find.descendant(
        of: byKey('dietitian_home_done_$key'),
        matching: find.text(text),
      );
      // A failure shows no numbers at all.
      final retry = byKey('dietitian_home_work_retry');
      await reveal(tester, retry);
      expect(byKey('dietitian_home_done_intakes'), findsNothing);
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      await reveal(tester, byKey('dietitian_home_open_tasks'));
      expect(done('intakes', '1'), findsOneWidget);
      expect(done('consultations', '2'), findsOneWidget);
      expect(done('follow_ups', '0'), findsOneWidget);
      expect(done('plans', '3'), findsOneWidget);
      // 5 intakes, 2 plans to revise and 3 to prepare.
      expect(
        find.descendant(
          of: byKey('dietitian_home_open_tasks'),
          matching: find.text('10'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('%'), findsNothing);
      await tester.ensureVisible(find.text('This month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('This month'));
      await tester.pumpAndSettle();
      expect(done('intakes', '11'), findsOneWidget);
      expect(done('follow_ups', '13'), findsOneWidget);
    });

    testWidgets('the summary loads on its own while the agenda shows', (
      tester,
    ) async {
      // Keep both the follow-up card and the sections below it in view.
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi(
        summaryGate: Completer<void>(),
        consultations: [consultationJson('soon', _dashboardNow)],
      );
      // The summary spinners keep animating, so the page cannot settle.
      await _pumpRouter(tester, api, AppRoutes.dietitianHome, settle: false);
      Finder inTile(String key, String text) =>
          find.descendant(of: byKey(key), matching: find.text(text));
      for (final key in [
        'dietitian_home_assigned_tile',
        'dietitian_home_review_tile',
      ]) {
        expect(inTile(key, 'Loading'), findsOneWidget, reason: key);
        expect(
          find.descendant(
            of: byKey(key),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
          reason: key,
        );
      }
      // Your Tasks waits with the summary: spinners, no numbers.
      for (final key in [
        'dietitian_home_task_prepare',
        'dietitian_home_task_revise',
      ]) {
        await tester.ensureVisible(byKey(key));
        expect(
          find.descendant(
            of: byKey(key),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
          reason: key,
        );
        expect(
          find.descendant(of: byKey(key), matching: find.text('—')),
          findsNothing,
          reason: key,
        );
      }
      // The agenda figure does not wait for the summary.
      expect(inTile('dietitian_home_task_today', '1'), findsOneWidget);
      expect(byKey('dietitian_home_agenda_loading'), findsNothing);
      expect(byKey('dietitian_home_agenda_error'), findsNothing);
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(1),
      );

      api.summaryGate!.complete();
      await tester.pumpAndSettle();
      expect(inTile('dietitian_home_assigned_tile', '4'), findsOneWidget);
      expect(inTile('dietitian_home_review_tile', '1'), findsOneWidget);
      expect(inTile('dietitian_home_task_prepare', '3'), findsOneWidget);
      expect(inTile('dietitian_home_task_revise', '2'), findsOneWidget);
      expect(byKey('dietitian_home_summary_error'), findsNothing);
    });

    testWidgets('a failed summary shows Try again and keeps the agenda', (
      tester,
    ) async {
      // A tall screen keeps Try again clear of the bottom tab bar.
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi(
        failedSummaryLoads: 1,
        summary: const {
          'assigned_clients': 9,
          'plans_awaiting_review': 2,
          'plans_to_prepare': 5,
          'plans_returned': 4,
        },
        consultations: [consultationJson('soon', _dashboardNow)],
      );
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      Finder inTile(String key, String text) =>
          find.descendant(of: byKey(key), matching: find.text(text));
      final error = byKey('dietitian_home_summary_error');
      expect(error, findsOneWidget);
      expect(
        find.descendant(of: error, matching: find.byType(FitErrorState)),
        findsOneWidget,
      );
      expect(
        find.text('Your client figures could not be loaded'),
        findsOneWidget,
      );
      for (final key in [
        'dietitian_home_assigned_tile',
        'dietitian_home_review_tile',
      ]) {
        expect(inTile(key, '—'), findsOneWidget, reason: key);
        expect(inTile(key, 'Not available'), findsOneWidget, reason: key);
        expect(inTile(key, '0'), findsNothing, reason: key);
      }
      // The agenda is unaffected.
      expect(inTile('dietitian_home_task_today', '1'), findsOneWidget);
      expect(byKey('dietitian_home_agenda_error'), findsNothing);
      // Your Tasks shows "—", never 0, and no second error card.
      await reveal(tester, byKey('dietitian_home_tasks'));
      for (final key in [
        'dietitian_home_task_prepare',
        'dietitian_home_task_revise',
      ]) {
        expect(inTile(key, '—'), findsOneWidget, reason: key);
        expect(inTile(key, '0'), findsNothing, reason: key);
      }
      expect(find.byType(FitErrorState), findsOneWidget);
      // Back to the error card without pulling past the top (that would
      // start pull-to-refresh instead of Try again).
      await tester.scrollUntilVisible(error, -200, scrollable: scrollable());
      await tester.pumpAndSettle();

      final retry = find.descendant(
        of: error,
        matching: find.byKey(const Key('fit_error_retry')),
      );
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      await tester.ensureVisible(byKey('dietitian_home_assigned_tile'));
      await tester.pumpAndSettle();
      expect(inTile('dietitian_home_assigned_tile', '9'), findsOneWidget);
      expect(inTile('dietitian_home_review_tile', '2'), findsOneWidget);
      expect(inTile('dietitian_home_task_prepare', '5'), findsOneWidget);
      expect(inTile('dietitian_home_task_revise', '4'), findsOneWidget);
      expect(
        api.paths.where((path) => path == 'dietitian/dashboard-summary'),
        hasLength(2),
      );
      // Try again for the summary does not reload the agenda.
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(1),
      );
    });

    testWidgets('the summary is not fetched again on return to Home', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi();
      final router = await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      router.go(AppRoutes.assignedClients);
      await tester.pumpAndSettle();
      router.go(AppRoutes.dietitianHome);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: byKey('dietitian_home_assigned_tile'),
          matching: find.text('4'),
        ),
        findsOneWidget,
      );
      expect(
        api.paths.where((path) => path == 'dietitian/dashboard-summary'),
        hasLength(1),
      );
    });

    testWidgets('pull to refresh reloads the agenda and the summary once', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi();
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      api.summary = const {
        'assigned_clients': 6,
        'plans_awaiting_review': 3,
        'plans_to_prepare': 7,
        'plans_returned': 0,
      };
      await tester.fling(scrollable(), const Offset(0, 1400), 3000);
      await tester.pumpAndSettle();
      expect(
        api.paths.where((path) => path == 'dietitian/dashboard-summary'),
        hasLength(2),
      );
      expect(
        api.paths.where((path) => path == 'dietitian/consultations'),
        hasLength(2),
      );
      expect(
        find.descendant(
          of: byKey('dietitian_home_assigned_tile'),
          matching: find.text('6'),
        ),
        findsOneWidget,
      );
      await reveal(tester, byKey('dietitian_home_tasks'));
      for (final (key, count) in [('dietitian_home_task_prepare', '7')]) {
        expect(
          find.descendant(of: byKey(key), matching: find.text(count)),
          findsOneWidget,
          reason: key,
        );
      }
      expect(byKey('dietitian_home_task_revise'), findsNothing);
    });

    testWidgets('a failed pull to refresh keeps the earlier counts', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = DietitianApi();
      await _pumpRouter(tester, api, AppRoutes.dietitianHome);
      api.failedSummaryLoads = 1;
      await tester.fling(scrollable(), const Offset(0, 1400), 3000);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: byKey('dietitian_home_assigned_tile'),
          matching: find.text('4'),
        ),
        findsOneWidget,
      );
      expect(byKey('dietitian_home_summary_error'), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('support concerns show counts only and open the list', (
      tester,
    ) async {
      final api = DietitianApi();
      final server =
          FakeSupportChatServer(
              senderId: 'dietitian-1',
              senderRole: 'dietitian',
            )
            ..escalation = {
              'client_id': 'client-1',
              'client_name': 'Asha Sharma',
              'escalated_at': DateTime.now()
                  .subtract(const Duration(days: 3))
                  .toUtc()
                  .toIso8601String(),
              'status': 'escalated',
              'reason': 'Private staff reason',
              'has_unread_reply': true,
            };
      await _pumpRouter(
        tester,
        api,
        AppRoutes.dietitianHome,
        chat: server.repository,
      );
      final row = byKey('dietitian_home_open_concerns');
      Finder inRow(String text) =>
          find.descendant(of: row, matching: find.text(text));
      expect(inRow('1'), findsOneWidget);
      expect(
        inRow('1 new · 1 with an unread reply · oldest shared 3 days ago'),
        findsOneWidget,
      );
      // Never who or why, and only the server's list of open concerns.
      expect(find.textContaining('Asha'), findsNothing);
      expect(find.textContaining('Private staff reason'), findsNothing);
      expect(server.requests.map((request) => request.path).toSet(), {
        'support-chat-escalations',
      });
      expect(api.paths, isNot(contains('clients/assigned')));

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(DietitianEscalatedRequestsPage), findsOneWidget);
      expect(find.text('New reply'), findsOneWidget);
      expect(find.textContaining('3 days ago'), findsOneWidget);
      // It ended while the list was open: Home counts it no more.
      server.escalation = null;
      await tester.tap(find.byKey(TopBackButton.buttonKey));
      await tester.pumpAndSettle();
      expect(row, findsNothing);

      // Returning to the app checks again.
      server.escalation = {
        'client_id': 'client-1',
        'client_name': 'Asha Sharma',
        'escalated_at': DateTime.now().toUtc().toIso8601String(),
        'status': 'in_progress',
        'reason': 'Private staff reason',
      };
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(inRow('1'), findsOneWidget);
      expect(inRow('oldest shared a moment ago'), findsOneWidget);
    });

    testWidgets('a failed concerns list shows no number, and Tools opens the '
        'read-only history', (tester) async {
      await _pumpRouter(tester, DietitianApi(), AppRoutes.dietitianHome);
      final row = byKey('dietitian_home_open_concerns');
      expect(
        find.descendant(of: row, matching: find.text('—')),
        findsOneWidget,
      );
      expect(find.descendant(of: row, matching: find.text('0')), findsNothing);
      final history = byKey('dietitian_home_staff_support_shortcut');
      await reveal(tester, history);
      await tester.ensureVisible(history);
      await tester.pumpAndSettle();
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.byType(DietitianStaffSupportHistoryPage), findsOneWidget);
    });

    testWidgets('sections keep 24px gaps in every state', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final states = <(String, DietitianApi)>[
        (
          'consultations today',
          DietitianApi(consultations: [consultationJson('a', _dashboardNow)]),
        ),
        ('no consultations today', DietitianApi()),
        ('agenda failed', DietitianApi(failedAgendaLoads: 1)),
        ('summary failed', DietitianApi(failedSummaryLoads: 1)),
      ];
      for (final (name, api) in states) {
        await _pumpRouter(tester, api, AppRoutes.dietitianHome);
        for (final (above, title) in [
          (byKey('dietitian_home_tasks'), 'Overview'),
          (byKey('dietitian_home_stats'), 'Your work'),
          (byKey('dietitian_home_work_summary'), 'Tools'),
        ]) {
          expect(
            tester.getTopLeft(find.widgetWithText(SectionHeader, title)).dy -
                tester.getBottomLeft(above).dy,
            24,
            reason: '$name: $title',
          );
        }
      }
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
                  _dashboardNow,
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
          // One row of two equal cards that scrolls sideways; each card
          // can be scrolled fully into view.
          final tiles = [
            'dietitian_home_assigned_tile',
            'dietitian_home_review_tile',
          ];
          final first = rect(tiles.first);
          for (final key in tiles) {
            await tester.ensureVisible(byKey(key));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: key);
            final box = rect(key);
            expect(box.top, first.top, reason: key);
            expect(box.height, first.height, reason: key);
            expect(box.width, first.width, reason: key);
            expect(box.left, greaterThanOrEqualTo(0), reason: key);
            expect(box.right, lessThanOrEqualTo(320), reason: key);
          }
          for (final key in [
            'dietitian_home_task_prepare',
            'dietitian_home_task_revise',
            'dietitian_home_task_today',
            'dietitian_home_open_tasks',
            'dietitian_home_staff_support_shortcut',
            'dietitian_home_meal_library_shortcut',
            'dietitian_home_exchange_lists_shortcut',
          ]) {
            // Some of these are above the cards just checked.
            tester.state<ScrollableState>(scrollable()).position.jumpTo(0);
            await tester.pumpAndSettle();
            await reveal(tester, byKey(key));
            expect(tester.takeException(), isNull, reason: key);
            final box = rect(key);
            expect(box.left, greaterThanOrEqualTo(0), reason: key);
            expect(box.right, lessThanOrEqualTo(320), reason: key);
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
  bool settle = true,
  List<SupportChatQuickReply> Function(String uid)? loadQuickReplies,
  SupportChatRepository? chat,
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
      dietitianDashboardClockProvider.overrideWithValue(() => _dashboardNow),
      if (chat != null) supportChatRepositoryProvider.overrideWithValue(chat),
      if (loadQuickReplies != null)
        supportChatQuickRepliesProvider.overrideWith(
          (ref, uid) async => loadQuickReplies(uid),
        ),
      followUpsProvider.overrideWith((ref, uid) async => const []),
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
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
  return router;
}

class _ClientApprovalApi extends DietitianApi {
  String? approvalClient;
  String? historyClient;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    switch (path) {
      case 'food-alternative-approvals':
        approvalClient = query?['client_id'] as String? ?? approvalClient;
        return {'approvals': [], 'next_cursor': null};
      case 'food-alternative-approvals/client-history':
        historyClient = query?['client_id'] as String?;
        return {'entries': [], 'next_cursor': null};
      case 'food-catalogue':
        return {'foods': []};
      case 'exchange-lists':
        return {
          'lists': [],
          'counts': {'active': 0, 'archived': 0},
          'limits': {'active_max': 100, 'archived_max': 100},
        };
      default:
        return super.request(
          path,
          method: method,
          data: data,
          query: query,
          extra: extra,
        );
    }
  }
}
