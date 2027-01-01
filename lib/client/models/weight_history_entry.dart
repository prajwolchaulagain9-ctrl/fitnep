import 'package:fitnep/client/models/client_health_measurements.dart';
import 'package:fitnep/client/models/weight_record.dart';

/// A unified weight history entry for display.
///
/// Combines weight records from the initial health intake (source: intake)
/// and client-entered records stored in Firestore (source: client or staff).
/// When both sources have a record for the same calendar day, the Firestore
/// record takes precedence to avoid duplication.
class WeightHistoryEntry {
  const WeightHistoryEntry({
    required this.id,
    required this.clientId,
    required this.weightKg,
    required this.measurementDate,
    required this.recordedAt,
    required this.source,
    this.createdAt,
    this.updatedAt,
    this.enteredBy,
    this.syncStatus,
    this.replacedAt,
    this.previousWeightKg,
    this.lastError,
    required this.isFromIntake,
  });

  /// Builds an entry from a [WeightRecord] (Firestore).
  factory WeightHistoryEntry.fromRecord(
    WeightRecord record, {
    String? lastError,
  }) {
    final recordedAt =
        DateTime.tryParse('${record.measurementDate}T00:00:00Z') ??
        record.updatedAt;
    return WeightHistoryEntry(
      id: record.id,
      clientId: record.clientId,
      weightKg: record.weightKg,
      measurementDate: record.measurementDate,
      recordedAt: recordedAt,
      source: record.source,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      enteredBy: record.enteredBy,
      syncStatus: record.syncStatus,
      replacedAt: record.replacedAt,
      previousWeightKg: record.previousWeightKg,
      lastError: lastError,
      isFromIntake: false,
    );
  }

  /// Builds an entry from a [WeightEntry] (intake).
  factory WeightHistoryEntry.fromIntakeEntry(
    WeightEntry entry, {
    required String clientId,
  }) {
    final date = weightRecordDateId(entry.recordedAt);
    return WeightHistoryEntry(
      id: 'intake-$date',
      clientId: clientId,
      weightKg: entry.weightKg,
      measurementDate: date,
      recordedAt: entry.recordedAt,
      source: WeightRecordSource.intake,
      createdAt: entry.recordedAt,
      updatedAt: entry.recordedAt,
      enteredBy: null,
      syncStatus: null,
      replacedAt: null,
      previousWeightKg: null,
      isFromIntake: true,
    );
  }

  /// Unique identifier for the entry.
  final String id;

  /// The client's Firebase UID.
  final String clientId;

  /// Weight in kilograms.
  final double weightKg;

  /// Nepal calendar date (`yyyy-MM-dd`).
  final String measurementDate;

  /// When the weight was recorded.
  final DateTime recordedAt;

  /// Source of the record: intake, client, or staff.
  final WeightRecordSource source;

  /// When the record was first created (Firestore records only).
  final DateTime? createdAt;

  /// When the record was last updated.
  final DateTime? updatedAt;

  /// Firebase UID of the person who entered the record.
  final String? enteredBy;

  /// Sync status for Firestore records.
  final WeightRecordSyncStatus? syncStatus;

  /// Last synchronization error, if any (for queued records that failed).
  final String? lastError;

  /// When this record replaced a previous weight for the same day.
  final DateTime? replacedAt;

  /// The weight that was replaced, if this record is a replacement.
  final double? previousWeightKg;

  /// Whether this entry originated from the initial intake form.
  final bool isFromIntake;

  /// Short display label for the source, or null when not needed.
  String? get sourceLabel {
    if (isFromIntake) return 'Intake';
    switch (source) {
      case WeightRecordSource.client:
        return 'Client';
      case WeightRecordSource.staff:
        return 'Staff';
      case WeightRecordSource.intake:
        return 'Intake';
    }
  }

  /// Whether the record is pending sync (offline).
  bool get isPending => syncStatus == WeightRecordSyncStatus.pending;
}
