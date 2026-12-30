import 'package:fitnep/model/client/health_data_record.dart';
import 'package:fitnep/model/client/step_goal.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/health_data_repository.dart';
import 'package:fitnep/view/client/pages/client_health_data_page.dart';
import 'package:fitnep/view/client/widgets/step_goal_card.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_water_server.dart' show FakeWaterServer;

HealthDataRecord _steps(int steps, DateTime at, {bool mock = false}) =>
    HealthDataRecord(
      steps: steps,
      activeMinutes: 10,
      recordedAt: at,
      source: 'test',
      isMock: mock,
    );

void main() {
  group('Progress', () {
    test('Given steps below, at and above the goal, when compared, then percent never says 100 early or more', () {
      (int, int, int, bool) of(int steps) {
        final p = StepGoalProgress(steps: steps, goalSteps: 8000);
        return (p.percent, p.remaining, p.extra, p.reached);
      }

      expect(of(0), (0, 8000, 0, false));
      expect(of(2000), (25, 6000, 0, false));
      expect(of(7999), (99, 1, 0, false));
      expect(of(8000), (100, 0, 0, true));
      expect(of(9500), (100, 0, 1500, true));
    });

    test('Given a server answer, when it is read, then a missing goal stays missing and an impossible one is refused', () {
      Map<String, dynamic> json(Object? goal) => {
        'today': '2026-12-29',
        'goal_steps': goal,
        'effective_from': null,
        'revision': 0,
      };
      expect(StepGoal.fromJson(json(null)).goalSteps, isNull);
      expect(StepGoal.fromJson(json(500)).goalSteps, 500);
      expect(() => StepGoal.fromJson(json(0)), throwsFormatException);
    });
  });

  group('Nepal day', () {
    // Midnight in Nepal is 18:15 UTC on every date of the year.
    for (final day in [
      DateTime.utc(2026, 1, 1),
      DateTime.utc(2026, 3, 29),
      DateTime.utc(2026, 7, 1),
      DateTime.utc(2026, 10, 25),
      DateTime.utc(2026, 12, 31),
    ]) {
      test(
        'Given records around Nepal midnight after $day, when today is added up, then each counts on its own day',
        () {
          final midnight = day.add(const Duration(hours: 18, minutes: 15));
          const tick = Duration(milliseconds: 1);
          final records = [
            _steps(1000, midnight.subtract(tick)),
            _steps(200, midnight),
            _steps(30, midnight.add(const Duration(days: 1)).subtract(tick)),
            _steps(4, midnight.add(const Duration(days: 1))),
          ];
          int? at(DateTime now) =>
              HealthDataToday.fromRecords(records, now: now).totalSteps;
          expect(at(midnight.subtract(tick)), 1000);
          expect(at(midnight), 230);
          // The same moment, however the phone's clock writes it.
          expect(at(midnight.toLocal()), 230);
          expect(at(midnight.add(const Duration(days: 1))), 4);
        },
      );
    }
  });

  group('Card', () {
    testWidgets(
      'Given no goal, when the client sets one, then it is checked, saved once and shown without a percentage',
      (tester) async {
        final api = _GoalApi();
        await _openCard(tester, api);
        expect(find.textContaining('not set a goal yet'), findsOneWidget);
        await tester.tap(find.text('Set goal'));
        await tester.pumpAndSettle();
        for (final bad in ['', '499', '50001']) {
          await _save(tester, bad);
          expect(
            find.text('Enter a goal between 500 and 50,000 steps.'),
            findsOneWidget,
          );
        }
        expect(api.saves, isEmpty);
        await _save(tester, '8000');
        expect(api.saves, [
          {'goal_steps': 8000, 'revision': 0},
        ]);
        expect(find.text('Step goal saved.'), findsOneWidget);
        expect(find.text('8,000 steps a day'), findsOneWidget);
        _expectNoProgress();
      },
    );

    testWidgets(
      'Given a goal, when the client changes it, then the form starts from it and sends its revision',
      (tester) async {
        final api = _GoalApi()
          ..goal = 8000
          ..revision = 3;
        await _openCard(tester, api);
        await tester.tap(find.text('Change goal'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(find.byKey(StepGoalCard.fieldKey))
              .controller!
              .text,
          '8000',
        );
        await _save(tester, '10000');
        expect(api.saves, [
          {'goal_steps': 10000, 'revision': 3},
        ]);
        expect(find.text('10,000 steps a day'), findsOneWidget);
      },
    );

    testWidgets(
      'Given step data, when it is below, at or above the goal, then percentage and remaining steps are clear',
      (tester) async {
        final api = _GoalApi()..goal = 8000;
        for (final (steps, percent, status) in [
          (0, '0%', '8,000 steps to go'),
          (6000, '75%', '2,000 steps to go'),
          (7999, '99%', '1 step to go'),
          (8000, '100%', 'Goal reached'),
          (9500, '100%', 'Goal reached, 1,500 extra'),
        ]) {
          await _openCard(tester, api, today: AsyncData(_today(steps)));
          expect(find.text(percent), findsOneWidget);
          expect(find.text(status), findsOneWidget);
          expect(find.text('Mock data'), findsNothing);
        }
      },
    );

    testWidgets(
      'Given mock steps, when progress shows, then it is labelled as mock data',
      (tester) async {
        await _openCard(
          tester,
          _GoalApi()..goal = 8000,
          today: AsyncData(_today(4000, mock: true)),
        );
        expect(find.text('50%'), findsOneWidget);
        expect(find.text('Mock data'), findsOneWidget);
      },
    );

    testWidgets(
      'Given steps are empty, loading or failed, when a goal is set, then there is no percentage, not even 0%',
      (tester) async {
        final api = _GoalApi()..goal = 8000;
        for (final (today, text) in <(AsyncValue<HealthDataToday>, String)>[
          (_empty, 'No step data yet'),
          (const AsyncLoading(), 'Loading your steps'),
          (AsyncError(StateError('x'), StackTrace.empty), 'could not be'),
        ]) {
          await _openCard(tester, api, today: today);
          expect(find.text('8,000 steps a day'), findsOneWidget);
          expect(find.textContaining(text), findsOneWidget);
          _expectNoProgress();
        }
      },
    );

    testWidgets(
      'Given the goal cannot be loaded, when Try again works, then the goal shows',
      (tester) async {
        final api = _GoalApi()
          ..goal = 8000
          ..error = FakeWaterServer.failure(500, null, 'Server problem.');
        await _openCard(tester, api);
        expect(find.byKey(StepGoalCard.editKey), findsNothing);
        api.error = null;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('8,000 steps a day'), findsOneWidget);
      },
    );

    testWidgets(
      'Given the goal changed on another phone, when this one saves, then nothing is overwritten and the new goal shows',
      (tester) async {
        final api = _GoalApi()
          ..goal = 8000
          ..revision = 1;
        await _openCard(tester, api);
        await tester.tap(find.byKey(StepGoalCard.editKey));
        await tester.pumpAndSettle();
        api
          ..goal = 9000
          ..revision = 2;
        await _save(tester, '6000');
        expect(find.textContaining('changed on another device'), findsOne);
        Navigator.of(tester.element(find.byKey(StepGoalCard.saveKey))).pop();
        await tester.pumpAndSettle();
        expect(find.text('9,000 steps a day'), findsOneWidget);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given a 320 px phone with 2x text in $mode, when the card and form show, then they fit and stay readable',
        (tester) async {
          final api = _GoalApi()..goal = 50000;
          await _openCard(
            tester,
            api,
            today: AsyncData(_today(12345, mock: true)),
            mode: mode,
            textScale: 2,
          );
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await tester.tap(find.byKey(StepGoalCard.editKey));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        },
      );
    }
  });

  group('Health Data page', () {
    testWidgets(
      'Given a phone that is not connected, when the page opens, then the goal works and nothing claims to have failed',
      (tester) async {
        await _openPage(
          tester,
          _GoalApi()..goal = 8000,
          const HealthDataResult(
            records: [],
            hasError: true,
            error: 'Not granted',
          ),
        );
        expect(find.text('8,000 steps a day'), findsOneWidget);
        expect(find.textContaining('No step data yet'), findsOneWidget);
        _expectNoProgress();
        await tester.scrollUntilVisible(
          find.text('Connection status'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(find.textContaining('Could not load'), findsNothing);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given a 320 px phone with 2x text in $mode, when the page scrolls, then everything fits',
        (tester) async {
          await _openPage(
            tester,
            _GoalApi()..goal = 8000,
            HealthDataResult(
              records: [_steps(12345, DateTime.now().toUtc(), mock: true)],
            ),
            mode: mode,
            textScale: 2,
          );
          for (var i = 0; i < 6; i++) {
            expect(tester.takeException(), isNull);
            await tester.drag(
              find.byType(Scrollable).first,
              const Offset(0, -600),
            );
            await tester.pumpAndSettle();
          }
        },
      );
    }

    testWidgets(
      'Given steps recorded now, when the page opens, then today is compared with the goal',
      (tester) async {
        await _openPage(
          tester,
          _GoalApi()..goal = 8000,
          HealthDataResult(records: [_steps(2000, DateTime.now().toUtc())]),
        );
        expect(find.text('25%'), findsOneWidget);
        expect(find.text('6,000 steps to go'), findsOneWidget);
      },
    );

    testWidgets(
      'Given the goal cannot be loaded, when the page opens, then steps still show',
      (tester) async {
        await _openPage(
          tester,
          _GoalApi()..error = FakeWaterServer.failure(500, null, 'Problem.'),
          HealthDataResult(records: [_steps(2000, DateTime.now().toUtc())]),
        );
        expect(find.text('2000'), findsWidgets);
        expect(find.text('Try again'), findsOneWidget);
      },
    );
  });
}

final AsyncValue<HealthDataToday> _empty = AsyncData(
  HealthDataToday.fromRecords(const []),
);

HealthDataToday _today(int steps, {bool mock = false}) {
  final now = DateTime.utc(2026, 12, 29, 6);
  return HealthDataToday.fromRecords([
    _steps(steps, now, mock: mock),
  ], now: now);
}

void _expectNoProgress() {
  expect(find.byKey(StepGoalCard.progressKey), findsNothing);
  expect(
    find.descendant(
      of: find.byKey(StepGoalCard.cardKey),
      matching: find.textContaining('%'),
    ),
    findsNothing,
  );
}

Future<void> _save(WidgetTester tester, String goal) async {
  await tester.enterText(find.byKey(StepGoalCard.fieldKey), goal);
  await tester.tap(find.byKey(StepGoalCard.saveKey));
  await tester.pumpAndSettle();
}

Future<void> _openCard(
  WidgetTester tester,
  _GoalApi api, {
  AsyncValue<HealthDataToday>? today,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => _open(
  tester,
  api,
  Scaffold(
    body: ListView(
      children: [StepGoalCard(clientId: 'client', today: today ?? _empty)],
    ),
  ),
  mode: mode,
  textScale: textScale,
);

Future<void> _openPage(
  WidgetTester tester,
  _GoalApi api,
  HealthDataResult result, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => _open(
  tester,
  api,
  const ClientHealthDataPage(clientId: 'client'),
  health: _Health(result),
  mode: mode,
  textScale: textScale,
);

Future<void> _open(
  WidgetTester tester,
  _GoalApi api,
  Widget page, {
  HealthDataRepository? health,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(320, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(api),
        healthDataRepositoryProvider.overrideWithValue(
          health ?? const _Health(HealthDataResult(records: [])),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Health implements HealthDataRepository {
  const _Health(this.result);

  final HealthDataResult result;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<HealthDataResult> getStepsAndActivity() async => result;
}

/// Answers like `functions/src/step_goals.ts`.
class _GoalApi extends Fake implements AuthorizationRepository {
  int? goal;
  int revision = 0;
  Object? error;
  final saves = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'clients/client/step-goal');
    if (error case final error?) throw error;
    if (method == 'PUT') {
      saves.add(data!);
      if (data['revision'] != revision) {
        throw FakeWaterServer.failure(409, 'goal-changed', 'Changed.');
      }
      goal = data['goal_steps'] as int;
      revision++;
    }
    return {
      'today': '2026-12-29',
      'goal_steps': goal,
      'effective_from': goal == null ? null : '2026-12-29',
      'revision': revision,
    };
  }
}
