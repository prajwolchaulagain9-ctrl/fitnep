import 'package:intl/intl.dart';

import '../../shared/nepal_time.dart';

/// A single health data record: steps, activity minutes, distance and active
/// calories. A missing value is null; 0 is a value that was really recorded.
///
/// Every record carries [source] and [isMock] so the UI can never present
/// mock fixture data as if it were synchronized from a real device.
class HealthDataRecord {
  const HealthDataRecord({
    required this.steps,
    required this.activeMinutes,
    required this.recordedAt,
    required this.source,
    required this.isMock,
    this.distance,
    this.activeCalories,
    this.day,
  });

  /// Creates a record from JSON. Returns null when the payload is malformed.
  static HealthDataRecord? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final recordedAtValue = json['recorded_at'];
    final recordedAt = recordedAtValue is String
        ? DateTime.tryParse(recordedAtValue)
        : null;
    final stepsValue = json['steps'];
    final steps = stepsValue is num ? stepsValue.toInt() : null;
    final activeMinutesValue = json['active_minutes'];
    final activeMinutes = activeMinutesValue is num
        ? activeMinutesValue.toInt()
        : null;
    if (recordedAt == null || steps == null || activeMinutes == null) {
      return null;
    }
    final sourceValue = json['source'];
    final source = sourceValue is String ? sourceValue : 'unknown';
    final isMockValue = json['is_mock'];
    final distanceValue = json['distance_meters'];
    final activeCaloriesValue = json['active_calories_kcal'];
    return HealthDataRecord(
      steps: steps,
      activeMinutes: activeMinutes,
      recordedAt: recordedAt.toUtc(),
      source: source,
      isMock: isMockValue == true,
      distance: distanceValue is num ? distanceValue.toDouble() : null,
      activeCalories: activeCaloriesValue is num
          ? activeCaloriesValue.toDouble()
          : null,
    );
  }

  /// The number of steps recorded.
  final int? steps;

  /// The number of active minutes recorded.
  final int? activeMinutes;

  /// The distance travelled in metres.
  final double? distance;

  /// The active calories burned in kilocalories.
  final double? activeCalories;

  /// When the record was captured (UTC).
  final DateTime recordedAt;

  /// The Nepal calendar date (flagged UTC) when this is the total of a whole
  /// day. Such a total may be read on a later day than the one it describes.
  final DateTime? day;

  /// Where the data came from. Mock fixtures always use `MOCK_FIXTURE`.
  final String source;

  /// True when this is a development fixture, never real device data.
  final bool isMock;

  /// The Nepal date of this record, formatted for display.
  String get recordedAtDisplay => day != null
      ? DateFormat.yMMMEd().format(day!)
      : DateFormat.yMd().add_jm().format(nepalWallClock(recordedAt));

  bool _isOn(DateTime instant) {
    final day = this.day;
    if (day == null) return isSameNepalDay(recordedAt, instant);
    final wall = nepalWallClock(instant);
    return day == DateTime.utc(wall.year, wall.month, wall.day);
  }

  /// Human-readable source label for display: "MOCK DATA" for mock fixtures,
  /// "HEALTH CONNECT" for real device data.
  String get sourceDisplayLabel => isMock ? 'MOCK DATA' : 'HEALTH CONNECT';

  Map<String, dynamic> toJson() => {
    'steps': steps,
    'active_minutes': activeMinutes,
    'distance_meters': distance,
    'active_calories_kcal': activeCalories,
    'recorded_at': recordedAt.toIso8601String(),
    'source': source,
    'is_mock': isMock,
  };
}

/// Today's aggregated health data computed from a list of records.
///
/// Only records from today's Nepal date are included, whatever the phone's
/// time zone. Each measurement is the sum of today's records that have it, or
/// null when none does. The latest recording date and source label come from
/// the newest of today's records.
class HealthDataToday {
  const HealthDataToday({
    required this.totalSteps,
    required this.totalActiveMinutes,
    required this.latestRecordedAt,
    required this.sourceDisplayLabel,
    required this.isMock,
    required this.hasData,
    this.totalDistanceMeters,
    this.totalActiveCaloriesKcal,
  });

  /// Computes today's aggregates from [records]. [now] is for tests.
  factory HealthDataToday.fromRecords(
    List<HealthDataRecord> records, {
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final todayRecords = <HealthDataRecord>[];
    for (final record in records) {
      if (record._isOn(today)) {
        todayRecords.add(record);
      }
    }

    if (todayRecords.isEmpty) {
      return const HealthDataToday(
        totalSteps: null,
        totalActiveMinutes: null,
        latestRecordedAt: null,
        sourceDisplayLabel: '—',
        isMock: false,
        hasData: false,
      );
    }

    final totalSteps = _sum(todayRecords.map((r) => r.steps));
    final totalActiveMinutes = _sum(todayRecords.map((r) => r.activeMinutes));
    final latest = todayRecords.reduce(
      (a, b) => a.recordedAt.isAfter(b.recordedAt) ? a : b,
    );

    return HealthDataToday(
      totalSteps: totalSteps,
      totalActiveMinutes: totalActiveMinutes,
      latestRecordedAt: latest.recordedAt,
      sourceDisplayLabel: latest.sourceDisplayLabel,
      isMock: latest.isMock,
      hasData: true,
      totalDistanceMeters: _sum(todayRecords.map((r) => r.distance)),
      totalActiveCaloriesKcal: _sum(todayRecords.map((r) => r.activeCalories)),
    );
  }

  /// Null when none of [values] was recorded.
  static T? _sum<T extends num>(Iterable<T?> values) {
    final recorded = values.nonNulls;
    return recorded.isEmpty ? null : recorded.reduce((a, b) => (a + b) as T);
  }

  /// Total steps recorded today, or null without any.
  final int? totalSteps;

  /// Total active minutes recorded today, or null without any.
  final int? totalActiveMinutes;

  /// The distance travelled today in metres, or null without any.
  final double? totalDistanceMeters;

  /// The active calories burned today in kilocalories, or null without any.
  final double? totalActiveCaloriesKcal;

  /// The most recent recording date/time today, or null if no data.
  final DateTime? latestRecordedAt;

  /// Display label for the data source: "MOCK DATA" or "HEALTH CONNECT".
  final String sourceDisplayLabel;

  /// True when the latest record is from mock fixtures.
  final bool isMock;

  /// True when there is at least one record for today.
  final bool hasData;

  /// The Nepal date of the latest recording, formatted for display.
  String? get latestRecordedAtDisplay {
    if (latestRecordedAt == null) return null;
    return DateFormat.yMd().add_jm().format(nepalWallClock(latestRecordedAt!));
  }
}

/// The result of reading health data from a repository.
class HealthDataResult {
  const HealthDataResult({
    required this.records,
    this.isLoading = false,
    this.hasError = false,
    this.error,
  });

  /// The records returned by the repository.
  final List<HealthDataRecord> records;

  /// True while the first load is in flight.
  final bool isLoading;

  /// True when the last load failed.
  final bool hasError;

  /// A user-safe message when [hasError] is true.
  final String? error;

  /// True when there are records to show.
  bool get hasData => records.isNotEmpty;

  /// The newest record, or null when there is none.
  HealthDataRecord? get latest => records.isNotEmpty ? records.first : null;
}
