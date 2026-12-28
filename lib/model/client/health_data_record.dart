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

  Map<String, dynamic> toJson() => {
        'steps': steps,
        'active_minutes': activeMinutes,
        'recorded_at': recordedAt.toIso8601String(),
        'source': source,
        'is_mock': isMock,
      };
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
