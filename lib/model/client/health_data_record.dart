import 'package:intl/intl.dart';

/// A single health data record: step count, activity minutes, distance, and
/// active calories.
///
/// Every record carries [source] and [isMock] so the UI can never present
/// mock fixture data as if it were synchronized from a real device.
///
/// [distance] and [activeCalories] are nullable: `null` means the measurement
/// is missing or unavailable (not read from the source), while `0.0` means a
/// genuine zero value was recorded.
class HealthDataRecord {
  const HealthDataRecord({
    required this.steps,
    required this.activeMinutes,
    required this.recordedAt,
    required this.source,
    required this.isMock,
    this.distance,
    this.activeCalories,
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
    final distance = distanceValue is num ? distanceValue.toDouble() : null;
    final activeCaloriesValue = json['active_calories_kcal'];
    final activeCalories =
        activeCaloriesValue is num ? activeCaloriesValue.toDouble() : null;
    return HealthDataRecord(
      steps: steps,
      activeMinutes: activeMinutes,
      recordedAt: recordedAt.toUtc(),
      source: source,
      isMock: isMockValue == true,
      distance: distance,
      activeCalories: activeCalories,
    );
  }

  /// The number of steps recorded.
  final int steps;

  /// The number of active minutes recorded.
  final int activeMinutes;

  /// The total distance travelled in metres. Null when distance data is
  /// missing or unavailable; 0.0 when a genuine zero distance was recorded.
  final double? distance;

  /// The total active calories burned in kilocalories. Null when calorie data
  /// is missing or unavailable; 0.0 when a genuine zero value was recorded.
  final double? activeCalories;

  /// When the record was captured (UTC).
  final DateTime recordedAt;

  /// Where the data came from. Mock fixtures always use `MOCK_FIXTURE`.
  final String source;

  /// True when this is a development fixture, never real device data.
  final bool isMock;

  /// The Nepal date of this record, formatted for display.
  String get recordedAtDisplay =>
      DateFormat.yMd().add_jm().format(recordedAt.toLocal());

  /// Human-readable source label for display: "MOCK DATA" for mock fixtures,
  /// "HEALTH CONNECT" for real device data.
  String get sourceDisplayLabel => isMock ? 'MOCK DATA' : 'HEALTH CONNECT';

  /// The UTC aggregation date key (YYYYMMDD) derived from [recordedAt].
  ///
  /// Used as part of the deterministic Firestore document ID so that
  /// re-synchronizing the same period overwrites the existing document
  /// instead of creating a duplicate.
  String get syncDateKey {
    final utc = recordedAt.toUtc();
    return '${utc.year}${utc.month.toString().padLeft(2, '0')}${utc.day.toString().padLeft(2, '0')}';
  }

  /// Generates a deterministic synchronization key for this record.
  ///
  /// Format: `{uid}_{syncDateKey}_{source}`
  ///
  /// The key combines the authenticated user ID, the UTC aggregation date,
  /// and the data source. This ensures:
  /// - Re-syncing the same period writes to the same Firestore document
  ///   (idempotent, no duplicates).
  /// - Records from different sources (e.g., HEALTH_CONNECT vs MOCK_FIXTURE)
  ///   on the same day are preserved as separate documents.
  /// - Records from different days are preserved as separate documents.
  String syncKey(String uid) => '${uid}_${syncDateKey}_$source';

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
/// Only records whose local date matches today are included. Steps and active
/// minutes are summed across all today's records; distance and active calories
/// are summed across today's records that provide those values. If none of
/// today's records provide distance, [totalDistanceMeters] is null (missing)
/// rather than 0.0 (genuine zero). The same applies to
/// [totalActiveCaloriesKcal]. The latest recording date and source label come
/// from the newest today's record.
class HealthDataToday {
  const HealthDataToday({
    required this.totalSteps,
    required this.totalActiveMinutes,
    required this.totalDistanceMeters,
    required this.totalActiveCaloriesKcal,
    required this.latestRecordedAt,
    required this.sourceDisplayLabel,
    required this.isMock,
    required this.hasData,
  });

  /// Computes today's aggregates from [records].
  factory HealthDataToday.fromRecords(List<HealthDataRecord> records) {
    final now = DateTime.now();
    final todayRecords = <HealthDataRecord>[];
    for (final record in records) {
      final local = record.recordedAt.toLocal();
      if (local.year == now.year &&
          local.month == now.month &&
          local.day == now.day) {
        todayRecords.add(record);
      }
    }

    if (todayRecords.isEmpty) {
      return const HealthDataToday(
        totalSteps: 0,
        totalActiveMinutes: 0,
        totalDistanceMeters: null,
        totalActiveCaloriesKcal: null,
        latestRecordedAt: null,
        sourceDisplayLabel: '—',
        isMock: false,
        hasData: false,
      );
    }

    final totalSteps = todayRecords.fold<int>(0, (sum, r) => sum + r.steps);
    final totalActiveMinutes = todayRecords.fold<int>(
      0,
      (sum, r) => sum + r.activeMinutes,
    );

    // Distance: sum only records that provide a value. Null means missing,
    // not zero — if every record is missing distance, the total is null.
    final distanceValues = todayRecords
        .where((r) => r.distance != null)
        .map((r) => r.distance!)
        .toList();
    final totalDistanceMeters = distanceValues.isEmpty
        ? null
        : distanceValues.fold<double>(0, (sum, d) => sum + d);

    // Active calories: same null-vs-zero handling as distance.
    final calorieValues = todayRecords
        .where((r) => r.activeCalories != null)
        .map((r) => r.activeCalories!)
        .toList();
    final totalActiveCaloriesKcal = calorieValues.isEmpty
        ? null
        : calorieValues.fold<double>(0, (sum, c) => sum + c);

    final latest = todayRecords.reduce(
      (a, b) => a.recordedAt.isAfter(b.recordedAt) ? a : b,
    );

    return HealthDataToday(
      totalSteps: totalSteps,
      totalActiveMinutes: totalActiveMinutes,
      totalDistanceMeters: totalDistanceMeters,
      totalActiveCaloriesKcal: totalActiveCaloriesKcal,
      latestRecordedAt: latest.recordedAt,
      sourceDisplayLabel: latest.sourceDisplayLabel,
      isMock: latest.isMock,
      hasData: true,
    );
  }

  /// Total steps recorded today.
  final int totalSteps;

  /// Total active minutes recorded today.
  final int totalActiveMinutes;

  /// Total distance travelled today in metres. Null when no today's record
  /// provides distance data; 0.0 when records exist but all report zero.
  final double? totalDistanceMeters;

  /// Total active calories burned today in kilocalories. Null when no
  /// today's record provides calorie data; 0.0 when records exist but all
  /// report zero.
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
    return DateFormat.yMd().add_jm().format(latestRecordedAt!.toLocal());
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
