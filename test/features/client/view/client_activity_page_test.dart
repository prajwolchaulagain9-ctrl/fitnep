import 'package:fitnep/model/client/health_data_record.dart';
import 'package:fitnep/view/client/pages/client_activity_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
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

        expect(tester.takeException(), isNull);
        // The app bar and the section title.
        expect(find.text('Daily Activity'), findsNWidgets(2));
        expect(find.text('Synced from Health Connect'), findsOneWidget);
        expect(find.text('5000'), findsOneWidget);
        expect(find.text('2.5 km'), findsOneWidget);
        expect(find.text('30'), findsOneWidget);
        expect(find.text('200 kcal'), findsOneWidget);
        expect(find.text('HEALTH CONNECT'), findsNWidgets(4));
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
        expect(find.text('MOCK DATA'), findsNWidgets(4));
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
          totalSteps: null,
          totalActiveMinutes: null,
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
        // The data source and the figures each have one.
        expect(find.text('Try again'), findsNWidgets(2));
      },
    );
  });
  for (final (width, scale) in [(360.0, 1.0), (320.0, 2.0)]) {
    testWidgets(
      'Given a connected phone with only steps and distance, when the page '
      'shows at $width px and ${scale}x text, then missing figures are dashes, '
      'never null or 0, and nothing overflows',
      (tester) async {
        tester.view
          ..physicalSize = Size(width, 5000)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final record = HealthDataRecord(
          steps: 8150,
          activeMinutes: null,
          distance: 2500,
          recordedAt: DateTime.now().toUtc(),
          source: 'HEALTH_CONNECT',
          isMock: false,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              clientHealthDataConnectedProvider.overrideWithBuild(
                (ref, _) => HealthConnectStatus.partiallyGranted,
              ),
              healthDataRecordsProvider.overrideWith(
                (ref) async => HealthDataResult(records: [record]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const ClientActivityPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('8150'), findsOneWidget);
        expect(find.text('2.5 km'), findsOneWidget);
        expect(find.text('8150 steps · 2.5 km'), findsOneWidget);
        expect(find.text('—'), findsNWidgets(2));
        expect(find.text('Not allowed in Health Connect'), findsNWidgets(2));
        expect(find.textContaining('null'), findsNothing);
      },
    );
  }
}
