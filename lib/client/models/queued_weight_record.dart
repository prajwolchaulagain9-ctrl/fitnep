import 'package:fitnep/client/models/weight_record.dart';

/// A weight record queued for synchronization when the device is offline.
///
/// Persisted locally so the record survives app restarts and is synced to
/// Firestore when the connection returns.
class QueuedWeightRecord {
  const QueuedWeightRecord({
    required this.record,
    required this.queuedAt,
    this.retryCount = 0,
    this.lastError,
  });

  factory QueuedWeightRecord.fromJson(Map<String, dynamic> json) {
    return QueuedWeightRecord(
      record: WeightRecord.fromJson(
        Map<String, dynamic>.from(json['record'] as Map),
      ),
      queuedAt: DateTime.parse(json['queued_at'] as String).toUtc(),
      retryCount: (json['retry_count'] as num?)?.toInt() ?? 0,
      lastError: json['last_error'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'record': record.toJson(),
    'queued_at': queuedAt.toIso8601String(),
    'retry_count': retryCount,
    'last_error': lastError,
  };

  /// The weight record waiting to be synced.
  final WeightRecord record;

  /// When the record was first queued locally.
  final DateTime queuedAt;

  /// Number of times the server refused this record.
  final int retryCount;

  /// Code of the last refusal, if any. A lost connection is not recorded.
  final String? lastError;

  /// Creates a copy with the given fields replaced.
  QueuedWeightRecord copyWith({
    WeightRecord? record,
    DateTime? queuedAt,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
  }) {
    return QueuedWeightRecord(
      record: record ?? this.record,
      queuedAt: queuedAt ?? this.queuedAt,
      retryCount: retryCount ?? this.retryCount,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}
