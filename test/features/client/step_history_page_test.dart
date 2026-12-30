import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authentication/pages/privacy_preferences_page.dart';
import 'package:fitnep/view/client/pages/client_step_history_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:fitnep/viewmodel/client/step_history.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/privacy_choices.dart';
import '../../support/step_history_server.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

Future<void> _open(
  WidgetTester tester,
  StepHistoryServer server, {
  DateTime Function()? clock,
  ActivitySharingChoice? sharing,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(320, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(
          AuthorizationRepository(server.client(), _Firestore()),
        ),
        privacyPreferencesRepositoryProvider.overrideWithValue(
          sharing ?? ActivitySharingChoice(),
        ),
        // Tuesday, December 29 in Nepal.
        stepHistoryClockProvider.overrideWithValue(
          clock ?? () => DateTime.utc(2026, 12, 29, 6),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        routerConfig: GoRouter(
          initialLocation: AppRoutes.clientStepHistory,
          routes: [
            GoRoute(
              path: AppRoutes.clientStepHistory,
              builder: (_, _) =>
                  const ClientStepHistoryPage(clientId: 'client'),
            ),
            GoRoute(
              path: AppRoutes.clientPrivacyPreferences,
              builder: (_, _) => const PrivacyPreferencesPage(),
            ),
          ],
        ),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

Finder _tile(String date) => find.widgetWithText(FitPanelTile, date);
Finder _in(String date, String text) =>
    find.descendant(of: _tile(date), matching: find.text(text));

void main() {
  testWidgets(
    'Given saved, zero, missing and unfinished days, when the page opens, then each is told apart, newest first',
    (tester) async {
      final server = StepHistoryServer()
        ..steps.addAll({'2026-12-27': 0, '2026-12-29': 1200});
      await _open(tester, server, settle: false);
      await tester.pump();
      expect(find.text('Loading your steps…'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Dec 27, 2026 – Jan 2, 2027'), findsOneWidget);
      expect(_in('Tue, Dec 29 (today)', '1,200 steps so far'), findsOneWidget);
      expect(_in('Mon, Dec 28', 'Not recorded'), findsOneWidget);
      expect(_in('Sun, Dec 27', '0 steps'), findsOneWidget);
      // Days that have not started are not listed.
      expect(find.byType(FitPanelTile), findsNWidgets(3));
      expect(
        tester.getTopLeft(_tile('Tue, Dec 29 (today)')).dy,
        lessThan(tester.getTopLeft(_tile('Sun, Dec 27')).dy),
      );
      expect(find.textContaining('incomplete'), findsNothing);

      server
        ..steps.addAll({'2026-12-28': 1})
        ..steps.remove('2026-12-29')
        ..unfinished.add('2026-12-28');
      await _open(tester, StepHistoryServer());
      await tester.pumpWidget(const SizedBox());
      await _open(tester, server);
      expect(_in('Mon, Dec 28', '1 step'), findsOneWidget);
      expect(find.textContaining('May be incomplete'), findsOneWidget);
      expect(
        _in('Tue, Dec 29 (today)', 'Nothing recorded yet'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Given no saved days, when the page opens, then it says so without a zero and explains where days come from',
    (tester) async {
      await _open(tester, StepHistoryServer());
      expect(find.text('No steps saved for this week'), findsOneWidget);
      expect(find.textContaining('once Health Connect is connected'), findsOne);
      expect(find.byType(FitPanelTile), findsNothing);
      expect(find.textContaining('0 steps'), findsNothing);
    },
  );

  testWidgets(
    'Given earlier weeks, when the client moves between them, then whole weeks load and never one after today',
    (tester) async {
      final server = StepHistoryServer()..steps['2026-12-26'] = 4321;
      await _open(tester, server);
      IconButton next() =>
          tester.widget(find.byKey(ClientStepHistoryPage.nextKey));
      expect(next().onPressed, isNull);
      expect(find.byKey(ClientStepHistoryPage.thisWeekKey), findsNothing);
      await tester.tap(find.byKey(ClientStepHistoryPage.previousKey));
      await tester.pumpAndSettle();
      expect(find.text('Dec 20 – 26, 2026'), findsOneWidget);
      expect(_in('Sat, Dec 26', '4,321 steps'), findsOneWidget);
      expect(find.byType(FitPanelTile), findsNWidgets(7));
      await tester.tap(find.byKey(ClientStepHistoryPage.previousKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ClientStepHistoryPage.thisWeekKey));
      await tester.pumpAndSettle();
      expect(next().onPressed, isNull);
      final asked = [
        for (final request in server.requests)
          '${request.uri.queryParameters['from']} ${request.uri.queryParameters['to']}',
      ];
      expect(asked, [
        '2026-12-27 2026-12-29',
        '2026-12-20 2026-12-26',
        '2026-12-13 2026-12-19',
        '2026-12-27 2026-12-29',
      ]);
    },
  );

  testWidgets(
    'Given a new Nepal week starts while the app is away, when it is opened again, then the new week shows',
    (tester) async {
      // One minute before midnight on Saturday in Nepal.
      var now = DateTime.utc(2026, 12, 26, 18, 14);
      final server = StepHistoryServer()..today = '2026-12-26';
      await _open(tester, server, clock: () => now);
      expect(find.text('Dec 20 – 26, 2026'), findsOneWidget);
      now = now.add(const Duration(minutes: 1));
      server.today = '2026-12-27';
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.text('Dec 27, 2026 – Jan 2, 2027'), findsOneWidget);
    },
  );

  testWidgets(
    'Given the history cannot be loaded, when Try again works, then the days show',
    (tester) async {
      final server = StepHistoryServer()
        ..steps['2026-12-28'] = 8150
        ..refusals.add((500, 'internal'));
      await _open(tester, server);
      expect(find.text('Could not load your steps'), findsOneWidget);
      expect(find.byType(FitPanelTile), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(_in('Mon, Dec 28', '8,150 steps'), findsOneWidget);
    },
  );

  testWidgets(
    'Given the server refuses access, when the page opens, then it offers no pointless retry',
    (tester) async {
      await _open(
        tester,
        StepHistoryServer()..refusals.add((403, 'permission-denied')),
      );
      expect(find.text('Could not load your steps'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    },
  );

  testWidgets(
    'Given an answer with internal fields, when the page shows, then none of them appear',
    (tester) async {
      final server = StepHistoryServer()
        ..nextAnswer = {
          'days': [
            for (final date in ['2026-12-27', '2026-12-28', '2026-12-29'])
              {
                'date': date,
                'steps': 500,
                'in_progress': false,
                'complete': true,
                'generation': 77001,
                'revision': 77002,
                'source': 'health_connect',
                'readings': {
                  'install_secret': {'steps': 77003},
                },
              },
          ],
        };
      await _open(tester, server);
      expect(find.text('500 steps'), findsNWidgets(3));
      for (final hidden in [
        '7700',
        'install',
        'health_connect',
        'generation',
      ]) {
        expect(find.textContaining(hidden), findsNothing);
      }
    },
  );

  testWidgets(
    'Given saved days, when sharing is turned off and on again, then only the choice changes and every day stays',
    (tester) async {
      final server = StepHistoryServer()..steps['2026-12-28'] = 8150;
      final sharing = ActivitySharingChoice(shared: true);
      await _open(tester, server, sharing: sharing);
      expect(find.text('Sharing is on'), findsOneWidget);
      expect(find.text(activitySharedDescription), findsOneWidget);
      for (final fact in [
        'including earlier ones',
        'It deletes nothing',
        'Admins can never see',
        'step goal is separate',
      ]) {
        expect(find.textContaining(fact), findsOneWidget);
      }
      for (final (label, description) in [
        ('Sharing is off', activityPrivateDescription),
        ('Sharing is on', activitySharedDescription),
      ]) {
        await tester.ensureVisible(
          find.byKey(ClientStepHistoryPage.sharingKey),
        );
        await tester.tap(find.byKey(ClientStepHistoryPage.sharingKey));
        await tester.pumpAndSettle();
        final option = find.widgetWithText(
          SwitchListTile,
          'Share device activity',
        );
        await tester.scrollUntilVisible(
          option,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: option, matching: find.byType(Switch)),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: option, matching: find.text(description)),
          findsOneWidget,
        );
        Navigator.of(tester.element(option)).pop();
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(_in('Mon, Dec 28', '8,150 steps'), findsOneWidget);
      }
      expect(sharing.changes.map((change) => change.$2), [false, true]);
      // Nothing was deleted, uploaded or loaded again.
      expect(server.log, ['GET /clients/client/activity-days']);
    },
  );

  testWidgets(
    'Given the sharing choice cannot be loaded, when the page opens, then it claims neither choice and the days still show',
    (tester) async {
      final server = StepHistoryServer()..steps['2026-12-28'] = 8150;
      await _open(
        tester,
        server,
        sharing: ActivitySharingChoice()..nextError = StateError('x'),
      );
      expect(find.textContaining('Sharing is'), findsNothing);
      expect(_in('Mon, Dec 28', '8,150 steps'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Sharing is off'), findsOneWidget);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when the page scrolls, then it fits and stays readable',
      (tester) async {
        await _open(
          tester,
          StepHistoryServer()
            ..steps.addAll({'2026-12-27': 123456, '2026-12-28': 5})
            ..unfinished.add('2026-12-28'),
          mode: mode,
          textScale: 2,
        );
        for (var i = 0; i < 4; i++) {
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -700),
          );
          await tester.pumpAndSettle();
        }
      },
    );
  }
}
