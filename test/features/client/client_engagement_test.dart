import 'dart:async';

import 'package:fitnep/model/client/client_engagement.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/widgets/client_engagement_sections.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/shared/formats.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:fitnep/viewmodel/client/client_engagement.dart';
import 'package:fitnep/viewmodel/client/water_intake.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/fake_water_server.dart';

/// The approved wording, colour and icon of every badge. These are written out
/// here on purpose: a change to a badge must also be a change to this list.
const _badges = [
  (
    badge: AchievementBadge.hydrationHero,
    id: 'hydration_hero',
    title: 'Hydration Hero',
    rule: 'Reach the daily water target your dietitian set for you.',
    icon: Icons.water_drop_rounded,
    tone: FitTone.info,
  ),
  (
    badge: AchievementBadge.mealChampion,
    id: 'meal_champion',
    title: 'Meal Champion',
    rule:
        'Record every planned meal in one day. Meals you changed or skipped '
        'count too: this badge is for keeping track, not for eating perfectly.',
    icon: Icons.restaurant_rounded,
    tone: FitTone.success,
  ),
  (
    badge: AchievementBadge.consistencyStar,
    id: 'consistency_star',
    title: 'Consistency Star',
    rule: 'Track your meals and water 7 days in a row.',
    icon: Icons.star_rounded,
    tone: FitTone.warning,
  ),
  (
    badge: AchievementBadge.comebackChampion,
    id: 'comeback_champion',
    title: 'Comeback Champion',
    rule: 'Start tracking again after 3 or more missed days.',
    icon: Icons.replay_rounded,
    tone: FitTone.review,
  ),
  (
    badge: AchievementBadge.workoutWarrior,
    id: 'workout_warrior',
    title: 'Workout Warrior',
    rule:
        'FitNep does not track workouts yet, so this badge cannot be earned '
        'yet.',
    icon: Icons.fitness_center_rounded,
    tone: FitTone.neutral,
  ),
];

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

  test('Given the five badges, when they are listed, then their IDs, titles, rules and order are the approved ones', () {
    expect(
      [
        for (final badge in AchievementBadge.values)
          (badge, badge.id, badge.title, badge.rule),
      ],
      [for (final it in _badges) (it.badge, it.id, it.title, it.rule)],
    );
  });

  test('Given badges in any order, reversed, unknown or missing, when they are read, then only what the server confirms is earned', () {
    final json = engagementJson(
      earned: {
        'comeback_champion': '2026-12-20',
        'meal_champion': '2026-12-01',
      },
    );
    final sent = (json['badges'] as List).cast<Map<String, dynamic>>();
    json['badges'] = [
      {
        'id': 'future_badge',
        'available': true,
        'earned': true,
        'earned_on': '2026-12-02',
      },
      // Consistency Star is left out, as an older server might.
      ...sent.reversed.where((badge) => badge['id'] != 'consistency_star'),
    ];
    expect(ClientEngagement.fromJson(json).badges, <BadgeProgress>[
      (
        badge: AchievementBadge.hydrationHero,
        available: true,
        earned: false,
        earnedOn: null,
      ),
      (
        badge: AchievementBadge.mealChampion,
        available: true,
        earned: true,
        earnedOn: '2026-12-01',
      ),
      (
        badge: AchievementBadge.consistencyStar,
        available: false,
        earned: false,
        earnedOn: null,
      ),
      (
        badge: AchievementBadge.comebackChampion,
        available: true,
        earned: true,
        earnedOn: '2026-12-20',
      ),
      (
        badge: AchievementBadge.workoutWarrior,
        available: false,
        earned: false,
        earnedOn: null,
      ),
    ]);
  });

  testWidgets(
    'Given each badge earned and not earned, when Home shows them and one is tapped, then icon, status, dialog and date are right',
    (tester) async {
      const dates = {
        'hydration_hero': '2026-12-01',
        'meal_champion': '2026-12-02',
        'consistency_star': '2026-12-03',
        'comeback_champion': '2026-12-04',
      };
      final semantics = tester.ensureSemantics();
      final server = FakeWaterServer();
      for (final earned in [true, false]) {
        server.engagement = engagementJson(earned: earned ? dates : const {});
        await open(tester, server, size: const Size(800, 1400));
        final lefts = <double>[];
        for (final it in _badges) {
          final date = earned ? dates[it.id] : null;
          final card = find.byKey(ClientEngagementSections.badgeKey(it.badge));
          final status = it.id == 'workout_warrior'
              ? 'Coming later'
              : earned
              ? 'Earned'
              : 'Not earned yet';
          lefts.add(tester.getTopLeft(card).dx);
          expect(
            find.descendant(of: card, matching: find.text(it.title)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: card, matching: find.text(status)),
            findsOneWidget,
            reason: it.title,
          );
          expect(find.bySemanticsLabel('${it.title}, $status'), findsOneWidget);
          final icon = tester.widget<IconBadge>(
            find.descendant(of: card, matching: find.byType(IconBadge)),
          );
          expect(
            (icon.icon, icon.tone),
            date == null
                ? (Icons.lock_outline_rounded, FitTone.neutral)
                : (it.icon, it.tone),
            reason: it.title,
          );

          await tester.tap(card);
          await tester.pumpAndSettle();
          final dialog = find.byType(AlertDialog);
          expect(
            find.descendant(of: dialog, matching: find.text(it.title)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: dialog,
              matching: find.text(
                date == null
                    ? it.rule
                    : '${it.rule}\n\nYou earned it on '
                          '${formatDate(DateTime.parse('${date}T00:00:00Z'))}.',
              ),
            ),
            findsOneWidget,
            reason: '${it.title} dialog',
          );
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
        }
        expect(lefts, [...lefts]..sort(), reason: 'badge order');
        // A new scope for the next answer.
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    },
  );

  testWidgets(
    'Given a narrow phone, when the badges are swiped, then the last one can be reached and opened',
    (tester) async {
      await open(tester, FakeWaterServer(), size: const Size(320, 1400));
      final last = find.byKey(
        ClientEngagementSections.badgeKey(AchievementBadge.workoutWarrior),
      );
      final first = find.byKey(
        ClientEngagementSections.badgeKey(AchievementBadge.hydrationHero),
      );
      expect(tester.getTopLeft(last).dx, greaterThan(320));
      await tester.drag(first, const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopRight(last).dx, lessThanOrEqualTo(320));
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    },
  );

  testWidgets(
    'Given different streaks, when Home shows them, then the count, advice and week follow the server',
    (tester) async {
      final semantics = tester.ensureSemantics();
      const none = [false, false, false, false, false, false];
      for (final (:streak, :planned, :tracked, :count, :advice) in [
        (
          streak: 1,
          planned: 0,
          tracked: [...none, true],
          count: '1 day',
          advice: 'Today is tracked. Well done!',
        ),
        (
          streak: 6,
          planned: 0,
          tracked: [true, true, true, true, true, true, false],
          count: '6 days',
          advice: 'Add some water today to keep your streak.',
        ),
        (
          streak: 0,
          planned: 3,
          tracked: [true, ...none],
          count: '0 days',
          advice: 'Record today’s meals and some water to start a streak.',
        ),
      ]) {
        await open(
          tester,
          FakeWaterServer()
            ..engagement = engagementJson(
              streak: streak,
              planned: planned,
              tracked: tracked,
            ),
        );
        const key = ClientEngagementSections.streakKey;
        expect(inside(key, count), findsOneWidget);
        expect(inside(key, advice), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(key),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsNWidgets(tracked.where((day) => day).length),
        );
        expect(
          find.bySemanticsLabel(
            tracked.last ? 'Today, tracked' : 'Today, not tracked yet',
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp(r'^\w+day, tracked$')),
          findsNWidgets(tracked.where((day) => day).length),
        );
        expect(
          find.bySemanticsLabel(RegExp(r'^\w+day, not tracked$')),
          findsNWidgets(tracked.take(6).where((day) => !day).length),
        );
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    },
  );

  testWidgets(
    'Given a slow answer, when Home opens, then no badge, goal or streak is shown before it arrives',
    (tester) async {
      final server = FakeWaterServer()..gate = Completer<void>();
      await open(tester, server);
      expect(find.text('Loading your badges and goals…'), findsOneWidget);
      expect(find.text('Achievement badges'), findsNothing);
      expect(find.byKey(ClientEngagementSections.streakKey), findsNothing);
      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Loading your badges and goals…'), findsNothing);
      expect(find.text('Achievement badges'), findsOneWidget);
      expect(find.byKey(ClientEngagementSections.streakKey), findsOneWidget);
    },
  );

  testWidgets(
    'Given an earned badge, when the app returns after it was reversed, then Home shows it as not earned',
    (tester) async {
      final server = FakeWaterServer()
        ..engagement = engagementJson(
          streak: 7,
          tracked: List.filled(7, true),
          earned: {'consistency_star': FakeWaterServer.nepalDate()},
        );
      await open(tester, server);
      final star = ClientEngagementSections.badgeKey(
        AchievementBadge.consistencyStar,
      );
      expect(inside(star, 'Earned'), findsOneWidget);
      server.engagement = engagementJson(
        streak: 6,
        tracked: [true, true, true, true, true, true, false],
      );
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(inside(star, 'Not earned yet'), findsOneWidget);
      expect(find.text('6 days'), findsOneWidget);
      expect(server.requests, List.filled(2, 'GET clients/client/engagement'));
    },
  );

  test('Given Home is open, when water is added, undone or refused, then badges are read again only after a saved change', () async {
    final server = FakeWaterServer();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [authorizationRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    container
      ..listen(clientEngagementProvider('client'), (_, _) {})
      ..listen(waterTrackerProvider('client'), (_, _) {});
    int reads() => server.requests
        .where((request) => request == 'GET clients/client/engagement')
        .length;
    Future<int> waterShown() async =>
        (await container.read(clientEngagementProvider('client').future))
            .waterMl;
    expect(await waterShown(), 0);
    await container.read(waterTrackerProvider('client').future);
    final tracker = container.read(waterTrackerProvider('client').notifier);

    await tracker.add(250);
    expect((await waterShown(), reads()), (250, 2));
    await tracker.undoLatest();
    expect((await waterShown(), reads()), (0, 3));
    server.nextError = FakeWaterServer.failure(400);
    await tracker.add(330);
    expect((await waterShown(), reads()), (0, 3));
  });

  test('Given Home is open, when a meal is saved or fails, then badges are read again only after the save', () async {
    final server = _MealServer();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [authorizationRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    container.listen(clientEngagementProvider('client'), (_, _) {});
    Future<bool> champion() async =>
        (await container.read(clientEngagementProvider('client').future))
            .badges[AchievementBadge.mealChampion.index]
            .earned;
    expect(await champion(), isFalse);
    final ClientMealDay day = (
      planId: 'plan',
      version: 1,
      date: FakeWaterServer.nepalDate(),
      meals: const [],
      statuses: const {},
      records: const {},
      recordedBefore: const {},
    );
    final save = container.read(saveClientMealStatusProvider);
    server.nextError = FakeWaterServer.failure(503);
    await expectLater(
      save('client', day, 'meal-0', ClientMealStatus.logged),
      throwsA(isA<AuthorizationRequestFailure>()),
    );
    expect(await champion(), isFalse);
    await save('client', day, 'meal-0', ClientMealStatus.logged);
    expect(await champion(), isTrue);
    expect(server.requests, [
      'GET clients/client/engagement',
      'PUT clients/client/daily-meals',
      'PUT clients/client/daily-meals',
      'GET clients/client/engagement',
    ]);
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

/// Also saves one planned meal, after which Meal Champion is earned.
class _MealServer extends FakeWaterServer {
  @override
  Future<Map<String, dynamic>> answer(
    String path,
    String method,
    Map<String, dynamic>? data,
  ) async {
    if (method != 'PUT') return super.answer(path, method, data);
    requests.add('$method $path');
    if (nextError case final error?) {
      nextError = null;
      throw error;
    }
    engagement = engagementJson(
      planned: 1,
      recorded: 1,
      earned: {'meal_champion': FakeWaterServer.nepalDate()},
    );
    return {'status': data!['status'], 'already_recorded': false};
  }
}
