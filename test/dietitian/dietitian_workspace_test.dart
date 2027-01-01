import 'dart:async';

import 'package:fitnep/shared/widgets/top_back_button.dart';
import 'package:fitnep/notifications/models/notification_destination_record.dart';
import 'package:fitnep/support_chat/models/support_chat_quick_reply.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/follow_ups/follow_up_repository.dart';
import 'package:fitnep/support_chat/data/support_chat_repository.dart';
import 'package:fitnep/shared/screens/assigned_clients_page.dart';
import 'package:fitnep/account/screens/profile_page.dart';
import 'package:fitnep/dietitian/screens/dietitian_client_page.dart';
import 'package:fitnep/dietitian/screens/dietitian_consultation_agenda_page.dart';
import 'package:fitnep/dietitian/screens/dietitian_home_page.dart';
import 'package:fitnep/dietitian/widgets/dietitian_bottom_navigation.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/widgets/role_dashboard_app_bar.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/dietitian/providers/dietitian_dashboard_summary.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/notifications/providers/notification_destination_controller.dart';
import 'package:fitnep/support_chat/providers/support_chat_quick_replies.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/offline_hosted_session.dart';
import 'dietitian_fakes.dart';
import '../support/each_case.dart';

// 23:57 in Nepal, near the boundary that exposed the CI failures.
final _dashboardNow = DateTime.utc(2026, 12, 9, 18, 12);

void main() {
  // Loading the client list records a health read for every client, so merely
  // opening Home must not do it.
  testWidgets(
    'Given dietitian tabs, when each page opens, then home never loads client lists',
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

  // Approvals decide what a client may swap, so the page must open for the
  // client the dietitian came from, never for everyone.
  testWidgets(
    'Given a client record, when Food alternatives opens, then approvals and history use the matching client',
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

  testWidgetsForEach(
    'Given both colour modes, when dietitian screens render at 320 pixels with 2x text, then content fits',
    bothModes,
    (tester, mode) async {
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
    },
  );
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
