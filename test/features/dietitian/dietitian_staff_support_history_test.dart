import 'package:fitnep/model/shared/support_chat_text.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_staff_support_history_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_support_conversation_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/support_chat_server.dart';
import 'dietitian_fakes.dart';

/// Staff support history: only open concerns shared with this dietitian, read
/// and searched but never answered here.
void main() {
  testWidgets('lists only the open concerns and opens the read-only history', (
    tester,
  ) async {
    final server = _server();
    final api = await _open(tester, server);
    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('Needs a follow-up.'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
    // Neither the assigned clients nor the staff inbox is read.
    expect(server.requests.single.path, 'support-chat-escalations');
    expect(api.paths, isEmpty);

    await tester.tap(find.text('Asha Sharma'));
    await tester.pumpAndSettle();
    expect(find.byType(DietitianSupportConversationPage), findsOneWidget);
    expect(find.text('Breakfast makes me unwell'), findsOneWidget);
    expect(find.text('Support staff shared this concern'), findsOneWidget);
    expect(find.text('Dietitian opened this concern'), findsOneWidget);
    // Roles, never account IDs.
    expect(find.textContaining('staff-uid'), findsNothing);
    expect(find.textContaining('dietitian-1'), findsNothing);
    // Read only: no message box, reply, follow-up or deletion.
    expect(find.byKey(const Key('staff_chat_input')), findsNothing);
    expect(find.byTooltip('Add attachment'), findsNothing);
    expect(find.text('Checking escalation status…'), findsNothing);
    await tester.longPress(find.text('Breakfast makes me unwell'));
    await tester.pumpAndSettle();
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Reply'), findsNothing);
    expect(find.textContaining('Delete'), findsNothing);
    expect(server.sent, isEmpty);
    expect(api.paths, isEmpty);
  });

  testWidgets('says so when nothing is shared, and offers a retry on failure', (
    tester,
  ) async {
    final server = _server()..escalation = null;
    await _open(tester, server);
    expect(
      find.byKey(const Key('dietitian_staff_support_history_empty')),
      findsOneWidget,
    );
    server.historyStatus = 500;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('dietitian_staff_support_history_error')),
      findsOneWidget,
    );
    server
      ..historyStatus = 200
      ..escalation = _concern;
    await tester.tap(find.byKey(const Key('fit_error_retry')));
    await tester.pumpAndSettle();
    expect(find.text('Asha Sharma'), findsOneWidget);
  });

  testWidgets('a search covers older pages and keeps the server order', (
    tester,
  ) async {
    final server = _server()
      ..pages = {
        null: (
          [chatText('m3', 'Oats at noon'), chatText('m4', 'Something else')],
          'm3',
        ),
        'm3': (
          [chatText('m1', 'Oats at breakfast'), chatText('m2', 'Dinner')],
          null,
        ),
      };
    await _open(tester, server, page: _conversation);
    expect(find.text('Something else'), findsOneWidget);
    expect(find.text('Oats at breakfast'), findsNothing);
    expect(server.historyReads, 1);

    await tester.enterText(find.byType(TextField), 'OATS');
    await tester.pumpAndSettle();
    expect(server.historyReads, 2);
    expect(find.text('2 results'), findsOneWidget);
    expect(find.text('Something else'), findsNothing);
    expect(find.text('Dinner'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Oats at breakfast')).dy,
      lessThan(tester.getTopLeft(find.text('Oats at noon')).dy),
    );

    await tester.enterText(find.byType(TextField), 'nothing like this');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_search_empty')), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Something else'), findsOneWidget);
    expect(server.historyReads, 2);
  });

  testWidgets('a failed older page stops the search until it is retried', (
    tester,
  ) async {
    final server = _server()
      ..pages = {
        null: ([chatText('m2', 'Oats at noon')], 'm2'),
        'm2': ([chatText('m1', 'Oats at breakfast')], null),
      };
    await _open(tester, server, page: _conversation);
    server.historyStatus = 500;
    await tester.enterText(find.byType(TextField), 'oats');
    await tester.pumpAndSettle();
    expect(server.historyReads, 2);
    expect(find.textContaining('result'), findsNothing);
    server.historyStatus = 200;
    await tester.tap(find.text('Load older messages'));
    await tester.pumpAndSettle();
    expect(find.text('2 results'), findsOneWidget);
  });

  testWidgets('everything disappears, search included, when access ends', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server, page: _conversation);
    await tester.enterText(find.byType(TextField), 'breakfast');
    await tester.pumpAndSettle();
    expect(find.text('Breakfast makes me unwell'), findsOneWidget);
    // Consent withdrawn, dietitian changed or concern resolved elsewhere.
    server
      ..historyStatus = 403
      ..historyCode = 'permission-denied';
    await tester.tap(find.byTooltip('Refresh chat'));
    await tester.pumpAndSettle();
    expect(find.text('Breakfast makes me unwell'), findsNothing);
    expect(find.text('Needs a follow-up.'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text(SupportChatScreenText.concernUnavailable), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('both pages fit 320 px at 2x text in ${mode.name} mode', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _open(tester, _server(), mode: mode, textScale: 2);
      expect(tester.takeException(), isNull);
      await _open(
        tester,
        _server(),
        mode: mode,
        textScale: 2,
        page: _conversation,
      );
      await tester.enterText(find.byType(TextField), 'breakfast');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

final _conversation = AppRoutes.dietitianClientSupportPath('asha');

const _concern = <String, dynamic>{
  'client_id': 'asha',
  'client_name': 'Asha Sharma',
  'escalated_at': '2026-12-15T04:30:00.000Z',
  'status': 'in_progress',
  'reason': 'Needs a follow-up.',
};

Map<String, dynamic> _event(String id, String status, String reason) => {
  'id': id,
  'conversation_id': 'asha',
  'client_id': 'asha',
  'escalating_staff_uid': 'staff-uid',
  'dietitian_uid': 'dietitian-1',
  'reason': reason,
  'escalated_at': '2026-12-15T04:30:00.000Z',
  'escalation_status': status,
  if (status == 'in_progress') 'opened_at': '2026-12-15T05:30:00.000Z',
};

FakeSupportChatServer _server() =>
    FakeSupportChatServer(senderId: 'dietitian-1', senderRole: 'dietitian')
      ..pages = {
        null: ([chatText('m1', 'Breakfast makes me unwell')], null),
      }
      ..escalation = _concern
      ..escalationEvents = [
        _event('opened', 'in_progress', ''),
        _event('shared', 'escalated', 'Needs a follow-up.'),
      ];

Future<DietitianApi> _open(
  WidgetTester tester,
  FakeSupportChatServer server, {
  String page = AppRoutes.dietitianStaffSupport,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  final api = DietitianApi();
  final router = GoRouter(
    initialLocation: page,
    routes: [
      GoRoute(
        path: AppRoutes.dietitianStaffSupport,
        builder: (_, _) => const DietitianStaffSupportHistoryPage(),
      ),
      GoRoute(
        path: '${AppRoutes.dietitianClientSupport}/:clientId',
        builder: (_, state) => DietitianSupportConversationPage(
          clientId: state.pathParameters['clientId']!,
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(api),
        supportChatRepositoryProvider.overrideWithValue(server.repository),
        accountSessionProvider.overrideWith(
          (ref) => Stream.value(dietitianAccount(FitNepRole.dietitian)),
        ),
        routeSessionProvider.overrideWith(
          (ref) async => (
            uid: 'dietitian-1',
            role: FitNepRole.dietitian,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
      ],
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
  return api;
}
