import 'package:fitnep/model/client/client_engagement.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/widgets/client_engagement_sections.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/shared/formats.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/fake_water_server.dart';

void main() {
  Future<GoRouter> open(
    WidgetTester tester,
    FakeWaterServer server, {
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
    Size size = const Size(400, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget page(String name) => Scaffold(body: Text(name));
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: ListView(
              children: const [ClientEngagementSections(clientId: 'client')],
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.clientMeals,
          builder: (_, _) => page('Meals page'),
        ),
        GoRoute(
          path: AppRoutes.clientWaterIntake,
          builder: (_, _) => page('Water page'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [authorizationRepositoryProvider.overrideWithValue(server)],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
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

  Finder inside(Key key, String text) =>
      find.descendant(of: find.byKey(key), matching: find.text(text));

  test('Given incomplete answers, when they are read, then they are refused instead of shown as zero', () {
    for (final json in [
      <String, dynamic>{},
      {...engagementJson(), 'streak': <String, dynamic>{}},
      engagementJson(percent: 101),
      engagementJson(recorded: -1),
    ]) {
      expect(() => ClientEngagement.fromJson(json), throwsFormatException);
    }
  });

  testWidgets(
    'Given a tracked week, when Home shows it, then badges, goals and streak are in order with the server’s figures',
    (tester) async {
      final earnedOn = FakeWaterServer.nepalDate(-2);
      final server = FakeWaterServer()
        ..engagement = engagementJson(
          planned: 4,
          recorded: 3,
          waterMl: 1250,
          targetMl: 2500,
          targetSource: 'dietitian',
          percent: 62,
          streak: 3,
          tracked: [false, false, false, true, true, true, false],
          earned: {'meal_champion': earnedOn},
        );
      await open(tester, server);
      final tops = [
        for (final title in [
          'Achievement badges',
          'Today’s goals',
          'Daily streak',
        ])
          tester.getTopLeft(find.text(title)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('62% done today'), findsOneWidget);
      expect(find.text('3 of 4 meals recorded'), findsOneWidget);
      expect(find.text('1.25 L of 2.5 L'), findsOneWidget);
      expect(
        inside(ClientEngagementSections.workoutGoalKey, 'Not assigned'),
        findsOneWidget,
      );
      expect(find.text('3 days'), findsOneWidget);
      expect(
        find.text('Record today’s meals and some water to keep your streak.'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ClientEngagementSections.streakKey),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNWidgets(3),
      );
      for (final badge in AchievementBadge.values) {
        expect(
          inside(ClientEngagementSections.badgeKey(badge), switch (badge) {
            AchievementBadge.mealChampion => 'Earned',
            AchievementBadge.workoutWarrior => 'Coming later',
            _ => 'Not earned yet',
          }),
          findsOneWidget,
          reason: badge.title,
        );
      }

      // The badge explains that it rewards tracking, not perfect meals.
      await tester.tap(
        find.byKey(
          ClientEngagementSections.badgeKey(AchievementBadge.mealChampion),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('not for eating perfectly'), findsOneWidget);
      expect(
        find.textContaining(
          formatDate(DateTime.parse('${earnedOn}T00:00:00Z')),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(server.requests, ['GET clients/client/engagement']);
    },
  );

  testWidgets(
    'Given today’s goals, when a goal is tapped, then meals and water open and the workout opens nothing',
    (tester) async {
      final router = await open(tester, FakeWaterServer());
      expect(find.text('No meals planned today'), findsOneWidget);
      expect(find.text('0 ml of 2 L (default target)'), findsOneWidget);
      expect(find.text('0 days'), findsOneWidget);
      expect(
        find.text('Add some water today to start a streak.'),
        findsOneWidget,
      );
      for (final (key, page) in [
        (ClientEngagementSections.waterGoalKey, 'Water page'),
        (ClientEngagementSections.mealsGoalKey, 'Meals page'),
      ]) {
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        expect(find.text(page), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(ClientEngagementSections.workoutGoalKey));
      await tester.pumpAndSettle();
      expect(find.text('Today’s goals'), findsOneWidget);
    },
  );

  testWidgets(
    'Given a failed load, when Home shows the sections, then there are no figures and Try again loads them',
    (tester) async {
      final server = FakeWaterServer()..nextError = FakeWaterServer.failure();
      await open(tester, server);
      expect(find.byKey(ClientEngagementSections.errorKey), findsOneWidget);
      expect(find.text('Daily streak'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Daily streak'), findsOneWidget);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when the sections open, then they fit with readable contrast',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await open(
          tester,
          FakeWaterServer()
            ..engagement = engagementJson(
              planned: 5,
              recorded: 5,
              waterMl: 6000,
              percent: 100,
              streak: 128,
              tracked: List.filled(7, true),
              earned: {
                for (final badge in AchievementBadge.values.take(4))
                  badge.id: FakeWaterServer.nepalDate(),
              },
            ),
          mode: mode,
          textScale: 2,
          size: const Size(320, 2400),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Today is tracked. Well done!'), findsOneWidget);
        expect(find.bySemanticsLabel('Today, tracked'), findsOneWidget);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      },
    );
  }

  test('Given a plan updated the same day, when meals load, then earlier records are kept apart from the new version’s', () {
    final day = clientMealDayFromJson({
      'plan': {
        'id': 'plan',
        'version': 2,
        'days': [
          {
            'meals': [
              {'title': 'Lunch', 'items': <Object>[]},
            ],
          },
        ],
      },
      'scheduled_date': '2026-12-26',
      'day': 1,
      'statuses': <String, dynamic>{},
      'carried_statuses': {'meal-0': 'logged'},
    })!;
    expect(day.statuses, isEmpty);
    expect(day.recordedBefore, {'meal-0'});
    expect(clientDailyMealsPath('a'), 'clients/a/daily-meals');
  });
}
