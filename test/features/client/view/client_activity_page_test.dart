import 'package:fitnep/model/client/health_data_record.dart';
import 'package:fitnep/view/client/pages/client_activity_page.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ClientActivityPage renders real device data', () {
    testWidgets(
      'Given health data today with all four measurements, when the page '
      'builds, then it shows steps, distance, active minutes and calories '
      'with the Health Connect source label',
      (tester) async {
        final now = DateTime.utc(2026, 12, 29, 10, 0);
        final todayData = HealthDataToday(
          totalSteps: 5_000,
          totalActiveMinutes: 30,
          totalDistanceMeters: 2_500.0,
          totalActiveCaloriesKcal: 200.0,
          latestRecordedAt: now,
          sourceDisplayLabel: 'HEALTH CONNECT',
          isMock: false,
          hasData: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthDataTodayProvider.overrideWithValue(AsyncData(todayData)),
              healthDataRecordsProvider.overrideWith(
                (ref) async => const HealthDataResult(records: []),
              ),
            ],
            child: MaterialApp(home: ClientActivityPage()),
          ),
        );

        expect(find.text('Daily Activity'), findsOneWidget);
        expect(find.text('Synced from Health Connect'), findsOneWidget);
        expect(find.text('5000'), findsOneWidget);
        expect(find.text('2.5 km'), findsOneWidget);
        expect(find.text('30'), findsOneWidget);
        expect(find.text('200 kcal'), findsOneWidget);
        expect(find.text('HEALTH CONNECT'), findsOneWidget);
      },
    );
  });

  group('ClientActivityPage renders mock data', () {
    testWidgets(
      'Given health data today from mock fixtures, when the page builds, '
      'then it shows the demo data label and not the Health Connect label',
      (tester) async {
        final now = DateTime.utc(2026, 12, 29, 10, 0);
        final todayData = HealthDataToday(
          totalSteps: 7_342,
          totalActiveMinutes: 45,
          totalDistanceMeters: 5_200.0,
          totalActiveCaloriesKcal: 320.0,
          latestRecordedAt: now,
          sourceDisplayLabel: 'MOCK DATA',
          isMock: true,
          hasData: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthDataTodayProvider.overrideWithValue(AsyncData(todayData)),
              healthDataRecordsProvider.overrideWith(
                (ref) async => const HealthDataResult(records: []),
              ),
            ],
            child: MaterialApp(home: ClientActivityPage()),
          ),
        );

        expect(find.text('DEMO DATA — NOT FROM YOUR DEVICE'), findsOneWidget);
        expect(find.text('MOCK DATA'), findsOneWidget);
        expect(find.text('Synced from Health Connect'), findsNothing);
      },
    );
  });

  group('ClientActivityPage loading state', () {
    testWidgets(
      'Given health data is loading, when the page builds, then it shows a '
      'loading indicator instead of values',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthDataTodayProvider.overrideWithValue(
                const AsyncValue.loading(),
              ),
              healthDataRecordsProvider.overrideWith(
                (ref) async => const HealthDataResult(records: []),
              ),
            ],
            child: MaterialApp(home: ClientActivityPage()),
          ),
        );

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      },
    );
  });

  group('ClientActivityPage empty state', () {
    testWidgets(
      'Given no activity records for today, when the page builds, then it '
      'shows dashes instead of fabricated values',
      (tester) async {
        final todayData = const HealthDataToday(
          totalSteps: 0,
          totalActiveMinutes: 0,
          totalDistanceMeters: null,
          totalActiveCaloriesKcal: null,
          latestRecordedAt: null,
          sourceDisplayLabel: '—',
          isMock: false,
          hasData: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthDataTodayProvider.overrideWithValue(AsyncData(todayData)),
              healthDataRecordsProvider.overrideWith(
                (ref) async => const HealthDataResult(records: []),
              ),
            ],
            child: MaterialApp(home: ClientActivityPage()),
          ),
        );

        expect(find.text('—'), findsWidgets);
        expect(find.text('Not connected'), findsWidgets);
      },
    );
  });

  group('ClientActivityPage error state', () {
    testWidgets(
      'Given health data fails to load, when the page builds, then it shows '
      'an error message with a retry action',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              healthDataTodayProvider.overrideWithValue(
                AsyncError(Exception('Failed to load'), StackTrace.empty),
              ),
              healthDataRecordsProvider.overrideWith(
                (ref) async => const HealthDataResult(records: []),
              ),
            ],
            child: MaterialApp(home: ClientActivityPage()),
          ),
        );

        expect(find.text('Could not load activity data'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      },
    );
  });
}
