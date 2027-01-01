import 'package:fitnep/client/models/health_data_record.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/client/data/health_data_repository.dart';
import 'package:fitnep/client/widgets/step_goal_card.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/client/providers/client_health_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_water_server.dart' show FakeWaterServer;

void main() {
  group('Card', () {
    // Without step data, any percentage, even 0%, would claim something nobody
    // measured.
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
  });
}

final AsyncValue<HealthDataToday> _empty = AsyncData(
  HealthDataToday.fromRecords(const []),
);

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
