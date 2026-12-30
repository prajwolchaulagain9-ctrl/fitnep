import 'package:fitnep/model/client/health_data_record.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 29, 10, 0);

  HealthDataRecord buildRecord({
    int steps = 5000,
    int activeMinutes = 30,
    double? distance = 2500.0,
    double? activeCalories = 200.0,
    DateTime? recordedAt,
    String source = 'HEALTH_CONNECT',
    bool isMock = false,
  }) => HealthDataRecord(
    steps: steps,
    activeMinutes: activeMinutes,
    distance: distance,
    activeCalories: activeCalories,
    recordedAt: recordedAt ?? now,
    source: source,
    isMock: isMock,
  );

  group('HealthDataRecord serialization', () {
    test('Given a complete record, when toJson and fromJson run, then all '
        'fields round-trip correctly', () {
      final record = buildRecord();
      final json = record.toJson();
      final restored = HealthDataRecord.fromJson(json);

      expect(restored, isNotNull);
      expect(restored!.steps, record.steps);
      expect(restored.activeMinutes, record.activeMinutes);
      expect(restored.distance, record.distance);
      expect(restored.activeCalories, record.activeCalories);
      expect(restored.recordedAt, record.recordedAt);
      expect(restored.source, record.source);
      expect(restored.isMock, record.isMock);
    });

    test('Given a record with null distance and calories, when serialized and '
        'deserialized, then nulls are preserved', () {
      final record = buildRecord(distance: null, activeCalories: null);
      final json = record.toJson();
      final restored = HealthDataRecord.fromJson(json);

      expect(restored, isNotNull);
      expect(restored!.distance, isNull);
      expect(restored.activeCalories, isNull);
    });

    test('Given a record with zero distance and calories, when serialized and '
        'deserialized, then zeros are preserved', () {
      final record = buildRecord(distance: 0.0, activeCalories: 0.0);
      final json = record.toJson();
      final restored = HealthDataRecord.fromJson(json);

      expect(restored, isNotNull);
      expect(restored!.distance, 0.0);
      expect(restored.activeCalories, 0.0);
    });

    test('Given JSON missing distance and calories fields (legacy data), when '
        'deserialized, then the fields default to null', () {
      final json = {
        'steps': 5000,
        'active_minutes': 30,
        'recorded_at': now.toIso8601String(),
        'source': 'HEALTH_CONNECT',
        'is_mock': false,
      };
      final record = HealthDataRecord.fromJson(json);

      expect(record, isNotNull);
      expect(record!.steps, 5000);
      expect(record.activeMinutes, 30);
      expect(record.distance, isNull);
      expect(record.activeCalories, isNull);
    });

    test(
      'Given malformed JSON with missing required fields, when deserialized, '
      'then it returns null',
      () {
        expect(HealthDataRecord.fromJson(null), isNull);
        expect(HealthDataRecord.fromJson({}), isNull);
        expect(
          HealthDataRecord.fromJson({
            'steps': 5000,
            'active_minutes': 30,
            'recorded_at': 'not-a-date',
            'source': 'HEALTH_CONNECT',
            'is_mock': false,
          }),
          isNull,
        );
      },
    );

    test('Given a real device record, when sourceDisplayLabel is accessed, '
        'then it returns HEALTH CONNECT and isMock is false', () {
      final record = buildRecord(source: 'HEALTH_CONNECT', isMock: false);
      expect(record.sourceDisplayLabel, 'HEALTH CONNECT');
      expect(record.isMock, false);
    });

    test('Given a mock record, when sourceDisplayLabel is accessed, '
        'then it returns MOCK DATA and isMock is true', () {
      final record = buildRecord(
        source: 'MOCK_FIXTURE',
        isMock: true,
        distance: null,
        activeCalories: null,
      );
      expect(record.sourceDisplayLabel, 'MOCK DATA');
      expect(record.isMock, true);
    });
  });

  group('HealthDataToday aggregation', () {
    test('Given no records, when fromRecords is called, then it returns empty '
        'today with null values, never 0', () {
      final today = HealthDataToday.fromRecords([], now: now);

      expect(today.hasData, false);
      expect(today.totalSteps, isNull);
      expect(today.totalActiveMinutes, isNull);
      expect(today.totalDistanceMeters, isNull);
      expect(today.totalActiveCaloriesKcal, isNull);
      expect(today.latestRecordedAt, isNull);
      expect(today.sourceDisplayLabel, '—');
      expect(today.isMock, false);
    });

    test('Given one today record with all four values, when fromRecords is '
        'called, then totals match the record', () {
      final record = buildRecord(
        steps: 5000,
        activeMinutes: 30,
        distance: 2500.0,
        activeCalories: 200.0,
        recordedAt: now,
      );
      final today = HealthDataToday.fromRecords([record], now: now);

      expect(today.hasData, true);
      expect(today.totalSteps, 5000);
      expect(today.totalActiveMinutes, 30);
      expect(today.totalDistanceMeters, 2500.0);
      expect(today.totalActiveCaloriesKcal, 200.0);
      expect(today.latestRecordedAt, now);
    });

    test('Given multiple today records, when fromRecords is called, then steps '
        'and minutes are summed, distance and calories are summed', () {
      final records = [
        buildRecord(
          steps: 3000,
          activeMinutes: 20,
          distance: 1500.0,
          activeCalories: 120.0,
        ),
        buildRecord(
          steps: 2000,
          activeMinutes: 10,
          distance: 1000.0,
          activeCalories: 80.0,
        ),
      ];
      final today = HealthDataToday.fromRecords(records, now: now);

      expect(today.totalSteps, 5000);
      expect(today.totalActiveMinutes, 30);
      expect(today.totalDistanceMeters, 2500.0);
      expect(today.totalActiveCaloriesKcal, 200.0);
    });

    test('Given records where some have null distance and calories, when '
        'fromRecords is called, then only non-null values are summed and null '
        'is preserved only when all are missing', () {
      final records = [
        buildRecord(
          steps: 3000,
          activeMinutes: 20,
          distance: 1500.0,
          activeCalories: 120.0,
        ),
        buildRecord(
          steps: 2000,
          activeMinutes: 10,
          distance: null,
          activeCalories: null,
        ),
      ];
      final today = HealthDataToday.fromRecords(records, now: now);

      expect(today.totalSteps, 5000);
      expect(today.totalActiveMinutes, 30);
      // One record has distance, one is null → sum of available values.
      expect(today.totalDistanceMeters, 1500.0);
      expect(today.totalActiveCaloriesKcal, 120.0);
    });

    test('Given records where all have null distance and calories, when '
        'fromRecords is called, then totals are null (missing), not 0.0', () {
      final records = [
        buildRecord(
          steps: 3000,
          activeMinutes: 20,
          distance: null,
          activeCalories: null,
        ),
        buildRecord(
          steps: 2000,
          activeMinutes: 10,
          distance: null,
          activeCalories: null,
        ),
      ];
      final today = HealthDataToday.fromRecords(records, now: now);

      expect(today.totalDistanceMeters, isNull);
      expect(today.totalActiveCaloriesKcal, isNull);
      // Steps and minutes still have data.
      expect(today.totalSteps, 5000);
      expect(today.totalActiveMinutes, 30);
    });

    test(
      'Given records where all report zero distance and calories, when '
      'fromRecords is called, then totals are 0.0 (genuine zero), not null',
      () {
        final records = [
          buildRecord(
            steps: 3000,
            activeMinutes: 20,
            distance: 0.0,
            activeCalories: 0.0,
          ),
          buildRecord(
            steps: 2000,
            activeMinutes: 10,
            distance: 0.0,
            activeCalories: 0.0,
          ),
        ];
        final today = HealthDataToday.fromRecords(records, now: now);

        expect(today.totalDistanceMeters, 0.0);
        expect(today.totalActiveCaloriesKcal, 0.0);
      },
    );

    test('Given records from different days, when fromRecords is called, then '
        'only today\'s records are aggregated', () {
      final todayRecord = buildRecord(
        steps: 5000,
        activeMinutes: 30,
        distance: 2500.0,
        activeCalories: 200.0,
        recordedAt: now,
      );
      final yesterdayRecord = buildRecord(
        steps: 9000,
        activeMinutes: 60,
        distance: 4500.0,
        activeCalories: 400.0,
        recordedAt: now.subtract(const Duration(days: 1)),
      );
      final today = HealthDataToday.fromRecords([
        todayRecord,
        yesterdayRecord,
      ], now: now);

      expect(today.totalSteps, 5000);
      expect(today.totalActiveMinutes, 30);
      expect(today.totalDistanceMeters, 2500.0);
      expect(today.totalActiveCaloriesKcal, 200.0);
    });

    test('Given records from today and yesterday, when fromRecords is called, '
        'then the latest today\'s record determines source and isMock', () {
      final realRecord = buildRecord(
        steps: 5000,
        activeMinutes: 30,
        source: 'HEALTH_CONNECT',
        isMock: false,
        recordedAt: now.subtract(const Duration(hours: 2)),
      );
      final mockRecord = buildRecord(
        steps: 3000,
        activeMinutes: 20,
        source: 'MOCK_FIXTURE',
        isMock: true,
        recordedAt: now.subtract(const Duration(hours: 1)),
      );
      final today = HealthDataToday.fromRecords([
        realRecord,
        mockRecord,
      ], now: now);

      // Mock record is newer → source label is MOCK DATA, isMock is true.
      expect(today.sourceDisplayLabel, 'MOCK DATA');
      expect(today.isMock, true);
      expect(today.latestRecordedAt, mockRecord.recordedAt);
    });

    test('Given two distinct records with duplicate timestamps, when '
        'fromRecords is called, then both records are included in the '
        'totals', () {
      final record1 = buildRecord(
        steps: 1000,
        activeMinutes: 5,
        distance: 500.0,
        activeCalories: 40.0,
      );
      final record2 = buildRecord(
        steps: 1000,
        activeMinutes: 5,
        distance: 500.0,
        activeCalories: 40.0,
      );
      final today = HealthDataToday.fromRecords([record1, record2], now: now);

      expect(today.totalSteps, 2000);
      expect(today.totalActiveMinutes, 10);
      expect(today.totalDistanceMeters, 1000.0);
      expect(today.totalActiveCaloriesKcal, 80.0);
    });

    test('Given a record exactly at midnight in Nepal, when fromRecords is '
        'called, then it is included in today\'s aggregation', () {
      final utcMidnight = nepalWallClockToUtc(
        DateTime.utc(now.year, now.month, now.day),
      );
      final record = buildRecord(
        steps: 100,
        activeMinutes: 1,
        distance: 50.0,
        activeCalories: 5.0,
        recordedAt: utcMidnight,
      );
      final today = HealthDataToday.fromRecords([record], now: now);

      expect(today.hasData, true);
      expect(today.totalSteps, 100);
      expect(today.totalDistanceMeters, 50.0);
      expect(today.totalActiveCaloriesKcal, 5.0);
    });
  });
}
