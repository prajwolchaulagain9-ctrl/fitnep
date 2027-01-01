import 'dart:async';

import 'package:fitnep/client/models/queued_weight_record.dart';
import 'package:fitnep/client/models/weight_record.dart';
import 'package:fitnep/client/models/weight_progress.dart';
import 'package:fitnep/onboarding/client_onboarding_status.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/notifications/data/reminder_preferences_repository.dart';
import 'package:fitnep/client/screens/client_wellness_page.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/shared/widgets/ui/fitnep_ui.dart';
import 'package:fitnep/client/providers/meal_adherence_provider.dart';
import 'package:fitnep/onboarding/client_onboarding_providers.dart';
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
  group('weight chart periods', () {
    final records = [
      _daysAgo('v5', 1, 70.2),
      _daysAgo('v4', 3, 70.8),
      _daysAgo('v3', 20, 71.5),
      _daysAgo('v2', 100, 73),
      // Two weights on one Nepal day: only the later one is plotted.
      _daysAgo('v1', 100, 74, earlier: true),
    ];

    // Reading weight history is an audited health read, so changing the period
    // must not read it again.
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
  });

  group('meal adherence', () {
    // The server calculates the percentages; the app only shows them. Meals
    // that are not due yet must not look missed.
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
  });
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
  _HistoryApi(this.records, {this.adherence});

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
  int adherenceFailures = 0;

  /// When set, meal-adherence requests wait for it.
  Completer<void>? adherenceHold;

  /// How many history requests fail before one succeeds.
  int failures = 0;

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
