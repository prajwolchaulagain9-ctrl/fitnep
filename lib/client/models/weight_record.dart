import 'package:cloud_firestore/cloud_firestore.dart';

import '../../shared/nepal_time.dart';

/// Who created or last supplied a weight record.
enum WeightRecordSource {
  /// Value submitted as part of the client's initial health intake.
  intake,

  /// Value entered by the client themselves.
  client,

  /// Value entered by a member of staff.
  staff,
}

extension WeightRecordSourceExtension on WeightRecordSource {
  String get value => switch (this) {
    WeightRecordSource.intake => 'intake',
    WeightRecordSource.client => 'client',
    WeightRecordSource.staff => 'staff',
  };

  static WeightRecordSource fromValue(String value) => switch (value) {
    'intake' => WeightRecordSource.intake,
    'client' => WeightRecordSource.client,
    'staff' => WeightRecordSource.staff,
    _ => throw FormatException('Invalid weight record source: $value'),
  };
}

/// Sync status of a weight record relative to the server.
///
/// Mirrors the lightweight offline-queue approach used elsewhere in the app
/// (for example queued meal photos). A record written directly to Firestore is
/// `synced`; a record awaiting retry after an offline write is `pending`.
enum WeightRecordSyncStatus { synced, pending }

/// A single weight measurement for one client on one calendar day.
///
/// A client may have at most one record per Nepal calendar day. The Firestore
/// document id is the measurement date (`yyyy-MM-dd`, Nepal time), which makes
/// that uniqueness a database-level constraint.
class WeightRecord {
  const WeightRecord({
    required this.id,
    required this.clientId,
    required this.weightKg,
    required this.measurementDate,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
    required this.enteredBy,
    this.permissionGranted,
    this.syncStatus,
    this.replacedAt,
    this.previousWeightKg,
  });

  /// Builds a record from a Firestore document snapshot.
  factory WeightRecord.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    if (data == null) {
      throw const FormatException('Weight record document has no data.');
    }
    return _fromMap(data, id: snapshot.id);
  }

  /// Builds a record from a JSON map (for example from a test payload).
  factory WeightRecord.fromJson(Map<String, dynamic> json) {
    return _fromMap(json, id: json['id'] as String?);
  }

  static WeightRecord _fromMap(
    Map<String, dynamic> json, {
    required String? id,
  }) {
    final source = WeightRecordSourceExtension.fromValue(
      json['source'] as String? ?? 'client',
    );
    return WeightRecord(
      id: id ?? json['id'] as String? ?? '',
      clientId: json['client_id'] as String? ?? '',
      weightKg: (json['weight_kg'] as num?)?.toDouble() ?? 0.0,
      measurementDate: json['measurement_date'] as String? ?? '',
      source: source,
      createdAt: _parseInstant(json['created_at']),
      updatedAt: _parseInstant(json['updated_at']),
      enteredBy: json['entered_by'] as String? ?? '',
      permissionGranted: json['permission_granted'] as bool?,
      syncStatus: switch (json['sync_status'] as String?) {
        'pending' => WeightRecordSyncStatus.pending,
        null || 'synced' => WeightRecordSyncStatus.synced,
        _ => throw const FormatException('Invalid sync status.'),
      },
      replacedAt: _parseInstantIfPresent(json['replaced_at']),
      previousWeightKg: (json['previous_weight_kg'] as num?)?.toDouble(),
    );
  }

  /// Parses a Firestore/JSON instant into a UTC [DateTime], throwing when the
  /// value is missing or unreadable so bad data is never silently accepted.
  static DateTime _parseInstant(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    throw const FormatException('Invalid timestamp.');
  }

  /// Parses an optional instant, returning `null` when absent.
  static DateTime? _parseInstantIfPresent(Object? value) {
    if (value == null) return null;
    return _parseInstant(value);
  }

  /// Firestore document representation.
  Map<String, dynamic> toFirestore() {
    return {
      'client_id': clientId,
      'weight_kg': weightKg,
      'measurement_date': measurementDate,
      'source': source.value,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'entered_by': enteredBy,
      if (permissionGranted != null) 'permission_granted': permissionGranted,
      if (syncStatus != null)
        'sync_status': switch (syncStatus) {
          WeightRecordSyncStatus.pending => 'pending',
          WeightRecordSyncStatus.synced => 'synced',
          null => 'synced',
        },
      if (replacedAt != null) 'replaced_at': replacedAt,
      if (previousWeightKg != null) 'previous_weight_kg': previousWeightKg,
    };
  }

  /// JSON representation (id is included for round-tripping).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'client_id': clientId,
      'weight_kg': weightKg,
      'measurement_date': measurementDate,
      'source': source.value,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'entered_by': enteredBy,
      if (permissionGranted != null) 'permission_granted': permissionGranted,
      if (syncStatus != null)
        'sync_status': switch (syncStatus) {
          WeightRecordSyncStatus.pending => 'pending',
          WeightRecordSyncStatus.synced => 'synced',
          null => 'synced',
        },
      if (replacedAt != null) 'replaced_at': replacedAt!.toIso8601String(),
      if (previousWeightKg != null) 'previous_weight_kg': previousWeightKg,
    };
  }

  /// Creates a copy with the given fields replaced.
  WeightRecord copyWith({
    String? id,
    String? clientId,
    double? weightKg,
    String? measurementDate,
    WeightRecordSource? source,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? enteredBy,
    bool? permissionGranted,
    WeightRecordSyncStatus? syncStatus,
    DateTime? replacedAt,
    double? previousWeightKg,
    bool clearPermissionGranted = false,
    bool clearSyncStatus = false,
    bool clearReplacedAt = false,
    bool clearPreviousWeightKg = false,
  }) {
    return WeightRecord(
      id: id ?? this.id,
      clientId: clientId ?? this.clientId,
      weightKg: weightKg ?? this.weightKg,
      measurementDate: measurementDate ?? this.measurementDate,
      source: source ?? this.source,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      enteredBy: enteredBy ?? this.enteredBy,
      permissionGranted: clearPermissionGranted
          ? null
          : (permissionGranted ?? this.permissionGranted),
      syncStatus: clearSyncStatus ? null : (syncStatus ?? this.syncStatus),
      replacedAt: clearReplacedAt ? null : (replacedAt ?? this.replacedAt),
      previousWeightKg: clearPreviousWeightKg
          ? null
          : (previousWeightKg ?? this.previousWeightKg),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WeightRecord &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          clientId == other.clientId &&
          weightKg == other.weightKg &&
          measurementDate == other.measurementDate &&
          source == other.source &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt &&
          enteredBy == other.enteredBy &&
          permissionGranted == other.permissionGranted &&
          syncStatus == other.syncStatus &&
          replacedAt == other.replacedAt &&
          previousWeightKg == other.previousWeightKg;

  @override
  int get hashCode => Object.hash(
    id,
    clientId,
    weightKg,
    measurementDate,
    source,
    createdAt,
    updatedAt,
    enteredBy,
    permissionGranted,
    syncStatus,
    replacedAt,
    previousWeightKg,
  );

  /// Firestore document id, equal to the Nepal calendar date (`yyyy-MM-dd`).
  final String id;

  /// The authenticated client's Firebase UID.
  final String clientId;

  /// Weight in kilograms.
  final double weightKg;

  /// Nepal calendar date the measurement was taken, `yyyy-MM-dd`.
  final String measurementDate;

  /// How the record originated: intake, client, or staff.
  final WeightRecordSource source;

  /// When the record was first created.
  final DateTime createdAt;

  /// When the record was last updated.
  final DateTime updatedAt;

  /// Firebase UID of the person who entered the record (client or staff).
  final String enteredBy;

  /// Whether the client granted permission for the record to be shared/viewed.
  /// Relevant for staff-entered records.
  final bool? permissionGranted;

  /// Offline sync status. `null` when not tracked (default `synced`).
  final WeightRecordSyncStatus? syncStatus;

  /// When this record replaced a previous weight for the same day.
  final DateTime? replacedAt;

  /// The weight that was replaced, if this record is a replacement.
  final double? previousWeightKg;
}

/// The Nepal calendar date (`yyyy-MM-dd`) for an instant, used as the daily
/// record identifier so every client has at most one record per day.
String weightRecordDateId(DateTime instant) {
  return weightCalendarDateId(nepalWallClock(instant));
}

/// Formats calendar fields already expressed in Nepal time, including picker dates.
String weightCalendarDateId(DateTime wall) {
  return '${wall.year.toString().padLeft(4, '0')}-'
      '${wall.month.toString().padLeft(2, '0')}-'
      '${wall.day.toString().padLeft(2, '0')}';
}
