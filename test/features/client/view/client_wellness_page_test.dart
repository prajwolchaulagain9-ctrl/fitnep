import 'dart:async';

import 'package:fitnep/model/client/client_bmi_check_in.dart';
import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/queued_weight_record.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/model/client/weight_progress.dart';
import 'package:fitnep/model/notifications/weight_reminder_schedule.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/notifications/reminder_preferences_repository.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:fitnep/viewmodel/account/own_profile_controller.dart'
    show greetingName;
import 'package:fitnep/viewmodel/client/meal_adherence_provider.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockWeightStore extends WeightQueueStore {
  @override
  Future<List<QueuedWeightRecord>> read(String uid) async =>
      <QueuedWeightRecord>[];

  @override
  Future<List<QueuedWeightRecord>> update(
    String uid,
    List<QueuedWeightRecord> Function(List<QueuedWeightRecord>) change,
  ) async => change(<QueuedWeightRecord>[]);
}

class _MockWeightRepository extends WeightRepository {
  @override
  Future<List<WeightRecord>> getWeightHistory(String clientId) async =>
      <WeightRecord>[];

  @override
  Future<WeightRecord?> getWeightForDate(String clientId, String date) async =>
      null;

  @override
  Future<bool> weightRecordExists(String clientId, String date) async => false;

  @override
  Future<void> addWeightRecord(WeightRecord record) async {}

  @override
  Future<void> updateWeightRecord(WeightRecord record) async {}

  @override
  Future<void> replaceWeightRecord(WeightRecord record) async {}
}

void main() {
  test("Given weight updates, when they save, then they follow the configured cadence and Nepal dates", () {
    final firstDue = DateTime.utc(2026, 12, 9, 20, 15);
    final firstPeriod = DateTime.utc(2026, 12, 9, 18, 15);
    const interval = Duration(days: 14);
    final schedule = (everyDays: interval.inDays, firstDueAt: firstDue);
    final nextDue = firstDue.add(interval);
    expect(schedule.firstPeriodAt, firstPeriod);

    final upcoming = schedule.periodAt(
      firstPeriod.subtract(const Duration(minutes: 1)),
    );
    expect(upcoming.status, WeightUpdateStatus.upcoming);
    expect(upcoming.nextDueAt, firstDue);
    expect(schedule.periodAt(firstPeriod).status, WeightUpdateStatus.due);

    final late = firstPeriod.add(const Duration(days: 3));
    final overdue = schedule.periodAt(late);
    expect(overdue.status, WeightUpdateStatus.overdue);
    expect(overdue.dueAt, firstDue);
    expect(overdue.nextDueAt, nextDue);

    final completed = schedule.periodAt(late, completedPeriod: firstPeriod);
    expect(completed.status, WeightUpdateStatus.completed);
    expect(completed.nextDueAt, nextDue);

    final nextPeriod = schedule.periodAt(
      firstPeriod.add(interval),
      completedPeriod: firstPeriod,
    );
    expect(nextPeriod.status, WeightUpdateStatus.due);
    expect(nextPeriod.nextDueAt, nextDue);
  });

  test("Given a BMI cycle, when midnight arrives in Nepal, then BMI moves to the next cycle", () {
    final checkIn = ClientBmiCheckIn.fromJson({
      'schedule': {'every_days': 15, 'first_due_date': '2026-12-15'},
      'current_check_in': {
        'cycle_start_date': '2026-12-15',
        'recorded_at': '2026-12-15T03:00:00Z',
        'bmi': 22.9,
      },
    })!;
    final start = DateTime.utc(2026, 12, 14, 18, 15);
    final next = start.add(const Duration(days: 15));
    expect(
      checkIn.periodAt(start.subtract(const Duration(seconds: 1))).status,
      WeightUpdateStatus.upcoming,
    );
    expect(
      checkIn.periodAt(next.subtract(const Duration(seconds: 1))).status,
      WeightUpdateStatus.completed,
    );
    expect(checkIn.periodAt(next).dueAt, next);
    expect(checkIn.isDueAt(next), isTrue);
    expect(
      checkIn.periodAt(next.add(const Duration(days: 1))).status,
      WeightUpdateStatus.overdue,
    );
  });

  test("Given client profile data, when the age and first-name helpers run, then they return the expected values", () {
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 14)), 25);
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 15)), 26);
    expect(ageFromBirthDate('', DateTime(2026)), isNull);
    expect(ageFromBirthDate('2030-01-01', DateTime(2026)), isNull);
    expect(greetingName('  Asha  Kumari Rai '), 'Asha');
    expect(greetingName(' '), isNull);
    const snapshot = ClientHealthSnapshot(heightCm: 160, weightKg: 64, age: 30);
    expect(snapshot.bmi!.bmi, 25);
    const teen = ClientHealthSnapshot(heightCm: 160, weightKg: 56, age: 17);
    expect(teen.bmi!.category, isNull);
    expect(teen.bmi!.headline, 'Age-specific assessment needed');
    expect(const ClientHealthSnapshot(weightKg: 60).bmi, isNull);
  });

  test("Given a legacy weight, when it is read, then it uses the last valid submitted height or setup", () {
    final legacy = MeasurementEntry.fromJson(
      _record('legacy', 60, '2026-03-01T04:00:00Z', height: 0),
    )!;
    final previous = MeasurementEntry.fromJson(
      _record('previous', 65, '2026-02-01T04:00:00Z', height: 170),
    )!;
    const setup = ClientOnboardingProgress(
      status: ClientOnboardingStatus.completed,
      heightCm: 160,
      weightKg: 64,
    );
    expect(legacy.heightCm, isNull);
    final withPrevious = ClientHealthSnapshot.fromSaved(
      history: [previous, legacy],
      setup: setup,
    );
    expect(withPrevious.heightCm, 170);
    expect(withPrevious.weightKg, 60);
    final withSetup = ClientHealthSnapshot.fromSaved(
      history: [legacy],
      setup: setup,
    );
    expect(withSetup.heightCm, 160);
    expect(withSetup.weightKg, 60);
  });

  test("Given submitted records with partial measurements, when history is built, then partial measurements are kept and records are sorted", () async {
    const clientId = 'wellness-client';
    final api = _HistoryApi([
      {
        'recorded_at': '2026-03-01T09:45:00+05:45',
        'details': {'height_cm': 172},
      },
      _record('older', 65, '2026-02-01T04:00:00Z'),
      _record('invalid', 0, '2026-04-01T04:00:00Z'),
    ]);
    final container = ProviderContainer(
      overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final weights = container.listen(
      clientWeightHistoryProvider(clientId),
      (_, _) {},
    );
    addTearDown(weights.close);

    final history = await container.read(
      clientMeasurementHistoryProvider(clientId).future,
    );
    expect(history.map((entry) => entry.recordedAt), [
      DateTime.utc(2026, 2, 1, 4),
      DateTime.utc(2026, 3, 1, 4),
    ]);
    expect(history.first.heightCm, isNull);
    expect(history.last.weightKg, isNull);
    final snapshot = ClientHealthSnapshot.fromSaved(history: history);
    expect(snapshot.heightCm, 172);
    expect(snapshot.weightKg, 65);
    expect(
      (await container.read(clientWeightHistoryProvider(clientId).future))
          .single
          .weightKg,
      65,
    );
    expect(api.paths, ['clients/wellness-client/weight-history']);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the wellness page in $mode at 320px and 2x text, when it shows BMI and history, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = _HistoryApi([
          _record('v2', 62.5, '2026-03-01T04:00:00Z', height: 175),
          _record('v1', 65, '2026-01-01T04:00:00Z'),
          {
            'recorded_at': '2026-02-01T04:00:00Z',
            'details': {'height_cm': 170.18},
          },
        ]);
        await tester.pumpWidget(_app(api, mode: mode, textScale: 2));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(api.paths, ['clients/wellness-client/weight-history']);
        expect(
          find.byKey(const Key('client_wellness_bmi_card')),
          findsOneWidget,
        );
        // Latest intake has both 62.5 kg and 175 cm.
        expect(find.text('20.4 kg/m²'), findsOneWidget);
        expect(find.text('Normal weight'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('client_wellness_weight_history')),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Latest recorded weight'), findsOneWidget);
        expect(find.text('62.5 kg'), findsOneWidget);
        Finder row(String date) => find.ancestor(
          of: find.textContaining('$date 1, 2026'),
          matching: find.byType(ListTile),
        );
        expect(
          find.descendant(
            of: row('Mar'),
            matching: find.text('Height · 175 cm'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row('Mar'),
            matching: find.text('Weight · 62.5 kg'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row('Feb'),
            matching: find.text('Height · 170.18 cm'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row('Feb'),
            matching: find.textContaining('Weight'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: row('Jan'),
            matching: find.text('Weight · 65 kg'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row('Jan'),
            matching: find.textContaining('Height'),
          ),
          findsNothing,
        );
        expect(
          tester.getTopLeft(row('Mar')).dy,
          lessThan(tester.getTopLeft(row('Feb')).dy),
        );
        expect(
          tester.getTopLeft(row('Feb')).dy,
          lessThan(tester.getTopLeft(row('Jan')).dy),
        );
        expect(find.textContaining('since first record'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Update measurements'),
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Update measurements'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('View photo history'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Add progress photo'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('weight chart periods', () {
    final records = [
      _daysAgo('v5', 1, 70.2),
      _daysAgo('v4', 3, 70.8),
      _daysAgo('v3', 20, 71.5),
      _daysAgo('v2', 100, 73),
      // Two weights on one Nepal day: only the later one is plotted.
      _daysAgo('v1', 100, 74, earlier: true),
    ];

    testWidgets(
      "Given the wellness page, when it opens, then it defaults to 7 days and switches periods without reloading",
      (tester) async {
        final semantics = tester.ensureSemantics();
        final api = _HistoryApi(records);
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        await _showMeasurement(tester, _chart);
        await tester.pumpAndSettle();

        expect(_selectedPeriod(tester), WeightPeriod.week);
        expect(_chartDates(tester), [_dayAgo(3), _dayAgo(1)]);
        expect(_chartValues(tester), [70.8, 70.2]);
        final chart = tester.widget<TrendLineChart>(_chart);
        expect(chart.showValueAxis, isTrue);
        expect(chart.interactive, isTrue);
        expect(chart.unit, ' kg');
        expect(
          tester.getSemantics(_chart).label,
          startsWith('Weight trend, last 7 days. 2 entries from '),
        );

        await _choose(tester, WeightPeriod.month);
        expect(_selectedPeriod(tester), WeightPeriod.month);
        expect(_chartDates(tester), [_dayAgo(20), _dayAgo(3), _dayAgo(1)]);

        await _choose(tester, WeightPeriod.allTime);
        expect(_selectedPeriod(tester), WeightPeriod.allTime);
        expect(_chartDates(tester), [
          _dayAgo(100),
          _dayAgo(20),
          _dayAgo(3),
          _dayAgo(1),
        ]);
        expect(_chartValues(tester), [73, 71.5, 70.8, 70.2]);

        await _choose(tester, WeightPeriod.week);
        expect(_chartDates(tester), hasLength(2));
        await _showMeasurement(tester, find.text('Weight · 74 kg'));
        expect(find.byIcon(Icons.straighten_outlined), findsNWidgets(5));
        expect(api.paths, hasLength(1), reason: 'periods never reload');
        semantics.dispose();
      },
    );

    testWidgets(
      "Given one recent weight and enough older weights, when periods are chosen, then All time is suggested",
      (tester) async {
        await tester.pumpWidget(
          _app(_HistoryApi([_daysAgo('v2', 2, 70), _daysAgo('v1', 45, 72)])),
        );
        await tester.pumpAndSettle();
        expect(_chart, findsNothing);
        await _showMeasurement(
          tester,
          find.text('Add at least two weights to see a trend.'),
        );
        expect(
          find.text('Add at least two weights to see a trend.'),
          findsOneWidget,
        );
        expect(find.textContaining('your full history has'), findsOneWidget);
        await _choose(tester, WeightPeriod.month);
        expect(_chart, findsNothing);
        expect(_showAllTime, findsOneWidget);
        await tester.ensureVisible(_showAllTime);
        await tester.tap(_showAllTime);
        await tester.pumpAndSettle();
        expect(_selectedPeriod(tester), WeightPeriod.allTime);
        expect(_chartDates(tester), [_dayAgo(45), _dayAgo(2)]);
      },
    );

    testWidgets(
      "Given fewer than two days of weights, when any period is chosen, then every period explains why it is shown",
      (tester) async {
        await tester.pumpWidget(
          _app(
            _HistoryApi([
              _daysAgo('v2', 1, 70),
              _daysAgo('v1', 1, 71, earlier: true),
            ]),
          ),
        );
        await tester.pumpAndSettle();
        for (final period in WeightPeriod.values) {
          await _choose(tester, period);
          expect(_chart, findsNothing, reason: period.label);
          expect(
            find.text('Add at least two weights to see a trend.'),
            findsOneWidget,
          );
          expect(
            find.textContaining('More weight updates are needed'),
            findsOneWidget,
          );
          expect(_showAllTime, findsNothing);
        }
        // The history list keeps both entries.
        await _showMeasurement(tester, find.text('Weight · 71 kg'));
        expect(find.text('Weight · 70 kg'), findsOneWidget);
      },
    );

    testWidgets(
      "Given weight history loads and then fails, when the error shows, then loading shows no empty state and errors can be retried",
      (tester) async {
        final api = _HistoryApi(records, failures: 1)..hold = Completer<void>();
        await tester.pumpWidget(_app(api));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        expect(find.textContaining('No weight history yet'), findsNothing);
        expect(
          find.text('Add at least two weights to see a trend.'),
          findsNothing,
        );
        expect(_chart, findsNothing);

        api.hold!.complete();
        await tester.pumpAndSettle();
        await _showMeasurement(
          tester,
          find.text('Your measurement history could not be loaded.'),
        );
        expect(
          find.text('Your measurement history could not be loaded.'),
          findsOneWidget,
        );
        expect(_chart, findsNothing);
        await tester.scrollUntilVisible(
          find.widgetWithText(OutlinedButton, 'Try again').last,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, 'Try again').last);
        await tester.pumpAndSettle();
        expect(api.paths, hasLength(2));
        expect(
          find.text('Your measurement history could not be loaded.'),
          findsNothing,
        );
        expect(_selectedPeriod(tester), WeightPeriod.week);
        expect(_chartDates(tester), hasLength(2));
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given the weight chart in ${mode.name} mode at 320px and 2x text, when it opens, then it fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 2400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            _app(_HistoryApi(records), mode: mode, textScale: 2),
          );
          await tester.pumpAndSettle();
          for (final period in WeightPeriod.values) {
            await _choose(tester, period);
            expect(tester.takeException(), isNull, reason: period.label);
            expect(_chart, findsOneWidget);
            final chartBox = tester.getRect(_chart);
            expect(chartBox.left, greaterThanOrEqualTo(0));
            expect(chartBox.right, lessThanOrEqualTo(320));
          }
        },
      );
    }
  });

  group('meal adherence', () {
    testWidgets(
      "Given meal adherence, when it shows, then it shows today so far, upcoming meals, and past days",
      (tester) async {
        final semantics = tester.ensureSemantics();
        final api = _HistoryApi(const [], adherence: _weekWithPlan);
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        expect(api.adherenceQueries, [
          {'from': '2026-12-12', 'to': '2026-12-18'},
        ]);
        await _showAdherence(tester, _adherence);
        final card = find.descendant(
          of: _adherence,
          matching: find.byType(Text),
        );
        String texts() => tester
            .widgetList<Text>(card)
            .map((text) => text.data ?? '')
            .join(' | ');

        // Today is provisional and labelled so.
        expect(find.text('So far today'), findsOneWidget);
        expect(find.text('In progress'), findsOneWidget);
        expect(find.text('50%'), findsOneWidget);
        expect(
          find.text(
            '1 meal is not due yet. It is not counted until its time has '
            'passed or you record it.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .getSemantics(
                find.byKey(const Key('client_wellness_adherence_today')),
              )
              .label,
          'So far today, 50 percent. 1 logged, 0 skipped, 1 not recorded, '
          '1 upcoming.',
        );
        // Past days use the server's percentages, newest first.
        expect(find.text('67%'), findsOneWidget);
        expect(find.text('0%'), findsOneWidget);
        expect(find.text('No plan'), findsNWidgets(4));
        expect(find.text('Upcoming 1'), findsOneWidget);
        expect(find.text('Upcoming 0'), findsNothing);
        expect(find.text('Logged 2'), findsOneWidget);
        expect(find.text('Skipped 1'), findsOneWidget);
        final localizations = MaterialLocalizations.of(
          tester.element(find.byType(ClientWellnessPage)),
        );
        final dec17 = localizations.formatMediumDate(
          DateTime.utc(2026, 12, 17),
        );
        final dec12 = localizations.formatMediumDate(
          DateTime.utc(2026, 12, 12),
        );
        expect(
          tester
              .getSemantics(
                find.byKey(
                  const ValueKey('client_wellness_adherence_day_2026-12-17'),
                ),
              )
              .label,
          '$dec17, 67 percent. 2 logged, 1 skipped, 0 not recorded.',
        );
        expect(texts().indexOf(dec17), lessThan(texts().indexOf(dec12)));
        expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
        semantics.dispose();
      },
    );

    testWidgets(
      "Given nothing is due today, when adherence shows, then no percentage is shown, never 0%",
      (tester) async {
        final api = _HistoryApi(
          const [],
          adherence: (from, to) => _adherenceResponse(from, to, {
            to: _planDay(to, planned: 2, upcoming: 2, today: true),
          }),
        );
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        await _showAdherence(tester, _adherence);
        expect(find.text('So far today'), findsOneWidget);
        expect(find.text('Nothing due yet'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);
        expect(find.textContaining('2 meals are not due yet'), findsOneWidget);
      },
    );

    testWidgets(
      "Given no planned meals, when adherence shows, then an empty state is shown",
      (tester) async {
        final api = _HistoryApi(const []);
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        final empty = find.byKey(const Key('client_wellness_adherence_empty'));
        await _showAdherence(tester, empty);
        expect(
          find.textContaining('No meals were planned for you in the last 7'),
          findsOneWidget,
        );
        expect(_adherence, findsNothing);
        expect(find.text('So far today'), findsNothing);
        expect(find.textContaining('%'), findsNothing);
      },
    );

    testWidgets(
      "Given a past-only plan, when today's meals show, then the page says today has no meals",
      (tester) async {
        final api = _HistoryApi(
          const [],
          adherence: (from, to) => _adherenceResponse(from, to, {
            '2026-12-15': _planDay(
              '2026-12-15',
              planned: 2,
              logged: 2,
              percent: 100,
            ),
          }),
        );
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        await _showAdherence(tester, _adherence);
        expect(find.text('No meals are planned for today.'), findsOneWidget);
        expect(find.text('So far today'), findsNothing);
        expect(find.text('100%'), findsOneWidget);
      },
    );

    testWidgets(
      "Given meal adherence loads and then fails, when the error shows, then it can be retried",
      (tester) async {
        final api = _HistoryApi(
          const [],
          adherence: _weekWithPlan,
          adherenceFailures: 1,
        )..adherenceHold = Completer<void>();
        await tester.pumpWidget(_app(api));
        await tester.pump();
        await tester.pump();
        // Still loading: the spinner keeps animating, so no pumpAndSettle here.
        await tester.scrollUntilVisible(
          find.text('Meal plan adherence'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        expect(
          find.byKey(const Key('client_wellness_adherence_empty')),
          findsNothing,
        );
        expect(find.textContaining('%'), findsNothing);

        api.adherenceHold!.complete();
        await tester.pumpAndSettle();
        final retry = find.byKey(const Key('client_wellness_adherence_retry'));
        await _showAdherence(tester, retry);
        expect(
          find.text('Your meal adherence could not be loaded.'),
          findsOneWidget,
        );
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(api.adherenceQueries, hasLength(2));
        await _showAdherence(tester, _adherence);
        expect(find.text('So far today'), findsOneWidget);
        expect(
          find.text('Your meal adherence could not be loaded.'),
          findsNothing,
        );
      },
    );

    for (final (name, broken)
        in <(String, Map<String, dynamic> Function(String, String))>[
          (
            'a missing day',
            (from, to) {
              final response = _weekWithPlan(from, to);
              (response['days'] as List).removeAt(2);
              return response;
            },
          ),
          (
            'counts that do not add up',
            (from, to) => _adherenceResponse(from, to, {
              to: {
                ..._planDay(
                  to,
                  planned: 3,
                  logged: 1,
                  percent: 33,
                  today: true,
                ),
                'not_recorded': 5,
              },
            }),
          ),
          (
            'a percentage over 100',
            (from, to) => _adherenceResponse(from, to, {
              '2026-12-16': _planDay(
                '2026-12-16',
                planned: 1,
                logged: 1,
                percent: 140,
              ),
            }),
          ),
          (
            'a different range',
            (from, to) => _adherenceResponse('2026-12-11', to),
          ),
          ('no days list', (from, to) => {'from': from, 'to': to, 'today': to}),
        ]) {
      testWidgets(
        "Given an unexpected response ($name), when adherence loads, then the error is shown",
        (tester) async {
          await tester.pumpWidget(
            _app(_HistoryApi(const [], adherence: broken)),
          );
          await tester.pumpAndSettle();
          await _showAdherence(
            tester,
            find.byKey(const Key('client_wellness_adherence_error')),
          );
          expect(
            find.text('Your meal adherence could not be loaded.'),
            findsOneWidget,
          );
          expect(_adherence, findsNothing);
          expect(find.textContaining('%'), findsNothing);
        },
      );
    }

    testWidgets(
      "Given meal adherence fails, when the error shows, then the weight chart and its periods are unaffected",
      (tester) async {
        final api = _HistoryApi(
          [_daysAgo('v2', 1, 70.2), _daysAgo('v1', 3, 70.8)],
          adherence: _weekWithPlan,
          adherenceFailures: 1,
        );
        await tester.pumpWidget(_app(api));
        await tester.pumpAndSettle();
        // The adherence failure leaves the weight chart working.
        await _showMeasurement(tester, _chart);
        await tester.pumpAndSettle();
        expect(_selectedPeriod(tester), WeightPeriod.week);
        expect(_chartDates(tester), [_dayAgo(3), _dayAgo(1)]);
        await _choose(tester, WeightPeriod.allTime);
        expect(_chartDates(tester), hasLength(2));
        expect(api.paths, hasLength(1));
        expect(
          api.adherenceQueries,
          hasLength(1),
          reason: 'periods never reload',
        );
        expect(
          find.text('Your meal adherence could not be loaded.'),
          findsOneWidget,
        );
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given the wellness page in ${mode.name} mode at 320px and 2x text, when it opens, then it fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 2400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            _app(
              _HistoryApi(const [], adherence: _weekWithPlan),
              mode: mode,
              textScale: 2,
            ),
          );
          await tester.pumpAndSettle();
          await _showAdherence(tester, find.text('So far today'));
          await _showAdherence(tester, find.text('67%'));
          expect(tester.takeException(), isNull);
          final box = tester.getRect(_adherence);
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(320));
        },
      );
    }
  });

  testWidgets(
    "Given missing measurements, when the wellness page opens, then it explains the missing measurements",
    (tester) async {
      await tester.pumpWidget(
        _app(_HistoryApi(const []), heightCm: null, weightKg: null),
      );
      await tester.pumpAndSettle();
      expect(find.text('BMI not available'), findsOneWidget);
      expect(find.textContaining('Check-ins start 15 days'), findsOneWidget);
      expect(find.textContaining('No measurements yet'), findsOneWidget);
      expect(find.text('No weight update schedule set.'), findsOneWidget);
      expect(
        find.text('Set a schedule in Notification settings'),
        findsOneWidget,
      );
      expect(find.byType(FilledButton), findsNothing);
    },
  );

  for (final (minor, mode, size, scale) in [
    (false, ThemeMode.light, const Size(800, 750), 1.0),
    (true, ThemeMode.dark, const Size(320, 600), 1.5),
  ]) {
    testWidgets('BMI check-in saves measurements in ${mode.name} mode', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final today = nepalWallClock(DateTime.now())
          .toIso8601String()
          .substring(0, 10);
      final api = _HistoryApi([])
        ..bmiSchedule = {'every_days': 15, 'first_due_date': today}
        ..bmiHeightRequired = minor;
      await tester.pumpWidget(_app(api, mode: mode, textScale: scale));
      await tester.pumpAndSettle();

      final open = find.text('Record check-in');
      await tester.scrollUntilVisible(
        open,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();

      final dialog = find.byType(AlertDialog);
      final fields = find.descendant(
        of: dialog,
        matching: find.byType(TextFormField),
      );
      final save = find.text('Save check-in');
      expect(dialog, findsOneWidget);
      expect(fields, findsNWidgets(minor ? 2 : 1));
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Weight (kg) is required.'), findsOneWidget);
      expect(api.bmiSaves, isEmpty);
      await tester.ensureVisible(fields.first);
      await tester.enterText(fields.first, '68.5');
      if (minor) {
        await tester.ensureVisible(fields.last);
        await tester.enterText(fields.last, '172.5');
      }
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(api.bmiSaves, [
        {'weight_kg': 68.5, if (minor) 'height_cm': 172.5},
      ]);
      expect(api.paths.length, greaterThan(1));
      expect(dialog, findsNothing);
      expect(find.text('Recorded'), findsOneWidget);
      expect(find.textContaining('Next check-in'), findsOneWidget);
      expect(open, findsNothing);
      final savedWeight = find.text('Weight · 68.5 kg');
      await tester.scrollUntilVisible(
        savedWeight,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(savedWeight, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    "Given a saved BMI completion and reminders off, when the next date is set, then the next date advances",
    (tester) async {
      final preferences = StreamController<ReminderPreferences>();
      addTearDown(preferences.close);
      final today = nepalWallClock(DateTime.now());
      final firstDue = nepalWallClockToUtc(
        DateTime.utc(today.year, today.month, today.day, 9),
      );
      final schedule = (everyDays: 14, firstDueAt: firstDue);
      await tester.pumpWidget(
        _app(
          _HistoryApi(const []),
          heightCm: null,
          weightKg: null,
          preferences: preferences.stream,
        ),
      );
      preferences.add(_preferences(schedule: schedule));
      await tester.pumpAndSettle();
      final localizations = MaterialLocalizations.of(
        tester.element(find.byType(ClientWellnessPage)),
      );
      final currentDate = localizations.formatShortDate(today);
      final nextDate = localizations.formatShortDate(
        today.add(const Duration(days: 14)),
      );
      expect(find.text('Due today'), findsOneWidget);
      expect(find.text('Next scheduled update: $currentDate'), findsOneWidget);

      preferences.add(
        _preferences(schedule: schedule, completed: schedule.firstPeriodAt),
      );
      await tester.pumpAndSettle();
      expect(find.text('Due today'), findsNothing);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Every 14 days'), findsOneWidget);
      expect(find.text('Next scheduled update: $nextDate'), findsOneWidget);
    },
  );
}

Widget _app(
  _HistoryApi api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  num? heightCm = 160,
  num? weightKg = 64,
  Stream<ReminderPreferences>? preferences,
}) => ProviderScope(
  retry: (_, _) => null,
  overrides: [
    authorizationRepositoryProvider.overrideWithValue(api),
    // 10:00 in Nepal on 2026-12-18: the last seven days are Dec 12 to 18.
    mealAdherenceClockProvider.overrideWithValue(() => _adherenceNow),
    reminderPreferencesProvider('wellness-client')
        .overrideWith((ref) => preferences ?? Stream.value(_preferences())),
    clientOnboardingProgressProvider.overrideWith(
      (ref, uid) async => ClientOnboardingProgress(
        status: ClientOnboardingStatus.completed,
        heightCm: heightCm,
        weightKg: weightKg,
      ),
    ),
    weightQueueStoreProvider.overrideWithValue(_MockWeightStore()),
    weightRepositoryProvider.overrideWithValue(_MockWeightRepository()),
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
    home: const ClientWellnessPage(clientId: 'wellness-client'),
  ),
);

ReminderPreferences _preferences({
  WeightReminderSchedule? schedule,
  DateTime? completed,
}) => (
  mealEnabled: false,
  weightEnabled: false,
  mealMinutesBefore: 15,
  mealRevision: 0,
  weightSchedule: schedule,
  weightCompletedPeriod: completed,
  isSaving: false,
);

final _chart = find.byKey(const Key('client_wellness_weight_chart'));
final _showAllTime = find.byKey(const Key('client_wellness_show_all_time'));

/// The same time of day [days] days ago, so its Nepal date is [days] back.
final _now = DateTime.now().toUtc();

Map<String, dynamic> _daysAgo(
  String id,
  int days,
  num weight, {
  bool earlier = false,
}) => _record(
  id,
  weight,
  _now
      .subtract(Duration(days: days, minutes: earlier ? 1 : 0))
      .toIso8601String(),
);

DateTime _dayAgo(int days) => nepalDate(_now.subtract(Duration(days: days)));

WeightPeriod _selectedPeriod(WidgetTester tester) =>
    WeightPeriod.values.singleWhere(
      (period) => tester
          .widget<ChoiceChip>(
            find.byKey(ValueKey('client_wellness_period_${period.name}')),
          )
          .selected,
    );

Future<void> _showMeasurement(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, WeightPeriod period) async {
  final chip = find.byKey(ValueKey('client_wellness_period_${period.name}'));
  // The page list builds lazily: scroll until the chip exists.
  await tester.scrollUntilVisible(
    chip,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

List<DateTime> _chartDates(WidgetTester tester) => [
  for (final point in tester.widget<TrendLineChart>(_chart).points) point.date!,
];

List<double> _chartValues(WidgetTester tester) => [
  for (final point in tester.widget<TrendLineChart>(_chart).points) point.value,
];

Map<String, dynamic> _record(String id, num weight, String at, {num? height}) =>
    {
      'id': id,
      'details': {'weight_kg': weight, 'height_cm': ?height},
      'recorded_at': at,
    };

class _HistoryApi extends Fake implements AuthorizationRepository {
  _HistoryApi(
    this.records, {
    this.failures = 0,
    this.adherence,
    this.adherenceFailures = 0,
  });

  final List<Map<String, dynamic>> records;
  final paths = <String>[];
  Map<String, dynamic>? bmiSchedule;
  Map<String, dynamic>? currentCheckIn;
  bool bmiHeightRequired = false;
  final bmiSaves = <Map<String, dynamic>>[];

  /// The meal-adherence `data` for a request; by default no plan on any day.
  final Map<String, dynamic> Function(String from, String to)? adherence;

  /// The query of every meal-adherence request.
  final adherenceQueries = <Map<String, dynamic>?>[];

  /// How many meal-adherence requests fail before one succeeds.
  int adherenceFailures;

  /// When set, meal-adherence requests wait for it.
  Completer<void>? adherenceHold;

  /// How many history requests fail before one succeeds.
  int failures;

  /// When set, history requests wait for it.
  Completer<void>? hold;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path.startsWith('clients/wellness-client/bmi-check-ins/')) {
      expect(method, 'PUT');
      final cycle = path.split('/').last;
      expect(cycle, bmiSchedule!['first_due_date']);
      final recordedAt = DateTime.now().toUtc().toIso8601String();
      bmiSaves.add(data!);
      currentCheckIn = {
        'cycle_start_date': cycle,
        'recorded_at': recordedAt,
        'bmi': 23.0,
      };
      records.add({
        'id': 'bmi-$cycle',
        'recorded_at': recordedAt,
        'details': data,
      });
      return {'saved': true};
    }
    expect(method, 'GET');
    if (path == 'clients/wellness-client/bmi-check-in-schedule') {
      return {
        'schedule': bmiSchedule,
        'current_check_in': currentCheckIn,
        'height_required': bmiHeightRequired,
      };
    }
    if (path == 'clients/wellness-client/meal-adherence') {
      adherenceQueries.add(query);
      await adherenceHold?.future;
      if (adherenceFailures > 0) {
        adherenceFailures--;
        throw StateError('meal adherence unavailable');
      }
      final from = query!['from'] as String, to = query['to'] as String;
      return (adherence ?? _adherenceResponse)(from, to);
    }
    expect(path, 'profile/me');
    return {
      'account': {
        'id': 'wellness-client',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'full_name': 'Wellness Client',
        'date_of_birth': '1990-01-01',
      },
    };
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    expect(key, 'records');
    paths.add(path);
    await hold?.future;
    if (failures > 0) {
      failures--;
      throw StateError('weight history unavailable');
    }
    return records;
  }
}

final _adherenceNow = DateTime.parse('2026-12-18T04:15:00Z');

Map<String, dynamic> _noPlanDay(String date, String today) => {
  'date': date,
  'has_plan': false,
  'in_progress': date == today,
  'planned': 0,
  'logged': 0,
  'skipped': 0,
  'not_recorded': 0,
  'upcoming': 0,
  'adherence_percent': null,
};

/// A response for the range: no plan on any day unless [days] gives one.
Map<String, dynamic> _adherenceResponse(
  String from,
  String to, [
  Map<String, Map<String, dynamic>> days = const {},
]) {
  final first = DateTime.parse('${from}T00:00:00Z');
  final last = DateTime.parse('${to}T00:00:00Z');
  return {
    'from': from,
    'to': to,
    'today': to,
    'time_zone': 'Asia/Kathmandu',
    'days': [
      for (
        var day = first;
        !day.isAfter(last);
        day = day.add(const Duration(days: 1))
      )
        days[day.toIso8601String().substring(0, 10)] ??
            _noPlanDay(day.toIso8601String().substring(0, 10), to),
    ],
  };
}

Map<String, dynamic> _planDay(
  String date, {
  required int planned,
  int logged = 0,
  int skipped = 0,
  int upcoming = 0,
  int? percent,
  bool today = false,
}) => {
  'date': date,
  'has_plan': true,
  'in_progress': today,
  'planned': planned,
  'logged': logged,
  'skipped': skipped,
  'not_recorded': planned - logged - skipped - upcoming,
  'upcoming': upcoming,
  'adherence_percent': percent,
};

/// Today: 1 logged, 1 not recorded, 1 upcoming (50% so far); two past days
/// with plans and the rest without.
Map<String, dynamic> _weekWithPlan(String from, String to) =>
    _adherenceResponse(from, to, {
      '2026-12-18': _planDay(
        '2026-12-18',
        planned: 3,
        logged: 1,
        upcoming: 1,
        percent: 50,
        today: true,
      ),
      '2026-12-17': _planDay(
        '2026-12-17',
        planned: 3,
        logged: 2,
        skipped: 1,
        percent: 67,
      ),
      '2026-12-16': _planDay('2026-12-16', planned: 3, percent: 0),
    });

final _adherence = find.byKey(const Key('client_wellness_adherence'));

Future<void> _showAdherence(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}
