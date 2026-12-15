import 'dart:async';

import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/notifications/weight_reminder_schedule.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/reminder_preferences_repository.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('weight updates follow the configured cadence and Nepal dates', () {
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

  test('age and first name helpers', () {
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 14)), 25);
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 15)), 26);
    expect(ageFromBirthDate('', DateTime(2026)), isNull);
    expect(ageFromBirthDate('2030-01-01', DateTime(2026)), isNull);
    expect(firstNameOf('  Asha  Kumari Rai '), 'Asha');
    expect(firstNameOf(' '), isNull);
    const snapshot = ClientHealthSnapshot(heightCm: 160, weightKg: 64, age: 30);
    expect(snapshot.bmi!.bmi, 25);
    const teen = ClientHealthSnapshot(heightCm: 160, weightKg: 56, age: 17);
    expect(teen.bmi!.category, isNull);
    expect(teen.bmi!.headline, 'Age-specific assessment needed');
    expect(const ClientHealthSnapshot(weightKg: 60).bmi, isNull);
  });

  test('a legacy weight uses the last valid submitted height or setup', () {
    final legacy = WeightEntry.fromJson(
      _record('legacy', 60, '2026-03-01T04:00:00Z', height: 0),
    )!;
    final previous = WeightEntry.fromJson(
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

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('wellness page shows BMI and history at 320px 2x ($mode)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _HistoryApi([
        _record('v2', 62.5, '2026-03-01T04:00:00Z', height: 175),
        _record('v1', 65, '2026-01-01T04:00:00Z', height: 165),
      ]);
      await tester.pumpWidget(_app(api, mode: mode, textScale: 2));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(api.paths, ['clients/wellness-client/weight-history']);
      expect(find.byKey(const Key('client_wellness_bmi_card')), findsOneWidget);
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
      expect(find.text('62.5 kg'), findsNWidgets(2));
      final localizations = MaterialLocalizations.of(
        tester.element(find.byType(ClientWellnessPage)),
      );
      expect(
        find.text(localizations.formatMediumDate(DateTime.utc(2026, 3, 1))),
        findsOneWidget,
      );
      expect(
        find.text(localizations.formatMediumDate(DateTime.utc(2026, 1, 1))),
        findsOneWidget,
      );
      expect(find.textContaining('since first record'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Update'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });
  }

  testWidgets('wellness page explains missing data without actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(_HistoryApi(const []), heightCm: null, weightKg: null),
    );
    await tester.pumpAndSettle();
    expect(find.text('BMI not available'), findsOneWidget);
    expect(find.textContaining('No weight history yet'), findsOneWidget);
    expect(find.text('No weight update schedule set.'), findsOneWidget);
    expect(
      find.text('Set a schedule in Notification Settings'),
      findsOneWidget,
    );
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('a saved completion advances the next date with reminders off', (
    tester,
  ) async {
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
    reminderPreferencesProvider('wellness-client')
        .overrideWith((ref) => preferences ?? Stream.value(_preferences())),
    clientOnboardingProgressProvider.overrideWith(
      (ref, uid) async => ClientOnboardingProgress(
        status: ClientOnboardingStatus.completed,
        heightCm: heightCm,
        weightKg: weightKg,
      ),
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

Map<String, dynamic> _record(String id, num weight, String at, {num? height}) =>
    {
      'id': id,
      'details': {'weight_kg': weight, 'height_cm': ?height},
      'recorded_at': at,
    };

class _HistoryApi extends Fake implements AuthorizationRepository {
  _HistoryApi(this.records);

  final List<Map<String, dynamic>> records;
  final paths = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    expect(method, 'GET');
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
    return records;
  }
}
