import 'package:intl/intl.dart';

/// A single health data record: step count and/or activity minutes.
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
  });

  /// Creates a record from JSON. Returns null when the payload is malformed.
  static HealthDataRecord? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final recordedAtValue = json['recorded_at'];
    final recordedAt =
        recordedAtValue is String ? DateTime.tryParse(recordedAtValue) : null;
    final stepsValue = json['steps'];
    final steps = stepsValue is num ? stepsValue.toInt() : null;
    final activeMinutesValue = json['active_minutes'];
    final activeMinutes =
        activeMinutesValue is num ? activeMinutesValue.toInt() : null;
    if (recordedAt == null || steps == null || activeMinutes == null) {
      return null;
    }
    final sourceValue = json['source'];
    final source = sourceValue is String ? sourceValue : 'unknown';
    final isMockValue = json['is_mock'];
    return HealthDataRecord(
      steps: steps,
      activeMinutes: activeMinutes,
      recordedAt: recordedAt.toUtc(),
      source: source,
      isMock: isMockValue == true,
    );
  }

  /// The number of steps recorded.
  final int steps;

  /// The number of active minutes recorded.
  final int activeMinutes;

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

  Map<String, dynamic> toJson() => {
        'steps': steps,
        'active_minutes': activeMinutes,
        'recorded_at': recordedAt.toIso8601String(),
        'source': source,
        'is_mock': isMock,
      };
}

/// Today's aggregated health data computed from a list of records.
///
/// Only records whose local date matches today are included. Steps and active
/// minutes are summed across all today's records; the latest recording date
/// and source label come from the newest today's record.
class HealthDataToday {
  const HealthDataToday({
    required this.totalSteps,
    required this.totalActiveMinutes,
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
        latestRecordedAt: null,
        sourceDisplayLabel: '—',
        isMock: false,
        hasData: false,
      );
    }

    final totalSteps =
        todayRecords.fold<int>(0, (sum, r) => sum + r.steps);
    final totalActiveMinutes =
        todayRecords.fold<int>(0, (sum, r) => sum + r.activeMinutes);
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
    );
  }

  /// Total steps recorded today.
  final int totalSteps;

  /// Total active minutes recorded today.
  final int totalActiveMinutes;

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
