import 'package:fitnep/model/client/weight_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17, 8, 30);
  final replacedAt = DateTime.utc(2026, 12, 17, 9, 0);
  final id = '2026-12-17';

  WeightRecord buildRecord({
    String id = '2026-12-17',
    String clientId = 'client-1',
    double weightKg = 70.5,
    String measurementDate = '2026-12-17',
    WeightRecordSource source = WeightRecordSource.client,
    DateTime? createdAt,
    DateTime? updatedAt,
    String enteredBy = 'client-1',
    bool? permissionGranted,
    WeightRecordSyncStatus? syncStatus = WeightRecordSyncStatus.synced,
    DateTime? replacedAt,
    double? previousWeightKg,
  }) => WeightRecord(
    id: id,
    clientId: clientId,
    weightKg: weightKg,
    measurementDate: measurementDate,
    source: source,
    createdAt: createdAt ?? now,
    updatedAt: updatedAt ?? now,
    enteredBy: enteredBy,
    permissionGranted: permissionGranted,
    syncStatus: syncStatus,
    replacedAt: replacedAt,
    previousWeightKg: previousWeightKg,
  );

  Map<String, dynamic> jsonRecord({
    String source = 'client',
    String? createdAt,
    String? updatedAt,
    bool? permissionGranted,
    String? syncStatus,
    String? replacedAt,
    double? previousWeightKg,
  }) => {
    'id': id,
    'client_id': 'client-1',
    'weight_kg': 70.5,
    'measurement_date': '2026-12-17',
    'source': source,
    'created_at': createdAt ?? now.toIso8601String(),
    'updated_at': updatedAt ?? now.toIso8601String(),
    'entered_by': 'client-1',
    'permission_granted': ?permissionGranted,
    'sync_status': ?syncStatus,
    'replaced_at': ?replacedAt,
    'previous_weight_kg': ?previousWeightKg,
  };

  test("Given a weight record, when toJson and fromJson run, then the record round-trips", () {
    final record = buildRecord();
    final json = record.toJson();
    expect(json['id'], '2026-12-17');
    expect(json['client_id'], 'client-1');
    expect(json['weight_kg'], 70.5);
    expect(json['measurement_date'], '2026-12-17');
    expect(json['source'], 'client');
    expect(json['created_at'], now.toIso8601String());
    expect(json['updated_at'], now.toIso8601String());
    expect(json['entered_by'], 'client-1');
    expect(json['permission_granted'], isNull);
    expect(json['sync_status'], 'synced');
    expect(json.containsKey('replaced_at'), isFalse);
    expect(json.containsKey('previous_weight_kg'), isFalse);

    final fromJson = WeightRecord.fromJson(json);
    expect(fromJson.id, record.id);
    expect(fromJson.clientId, record.clientId);
    expect(fromJson.weightKg, record.weightKg);
    expect(fromJson.measurementDate, record.measurementDate);
    expect(fromJson.source, record.source);
    expect(fromJson.createdAt, record.createdAt);
    expect(fromJson.updatedAt, record.updatedAt);
    expect(fromJson.enteredBy, record.enteredBy);
    expect(fromJson.permissionGranted, record.permissionGranted);
    expect(fromJson.syncStatus, record.syncStatus);
    expect(fromJson.replacedAt, record.replacedAt);
    expect(fromJson.previousWeightKg, record.previousWeightKg);
  });

  test("Given optional replacement fields, when toJson runs, then the fields are included when set", () {
    final record = buildRecord(
      permissionGranted: true,
      syncStatus: WeightRecordSyncStatus.pending,
      replacedAt: replacedAt,
      previousWeightKg: 68.0,
    );
    final json = record.toJson();
    expect(json['permission_granted'], true);
    expect(json['sync_status'], 'pending');
    expect(json['replaced_at'], replacedAt.toIso8601String());
    expect(json['previous_weight_kg'], 68.0);
    final fromJson = WeightRecord.fromJson(json);
    expect(fromJson.permissionGranted, true);
    expect(fromJson.syncStatus, WeightRecordSyncStatus.pending);
    expect(fromJson.replacedAt, replacedAt);
    expect(fromJson.previousWeightKg, 68.0);
  });

  test("Given a weight record, when toFirestore runs, then id and optional null fields are omitted", () {
    final record = buildRecord();
    final firestore = record.toFirestore();
    expect(firestore.containsKey('id'), isFalse);
    expect(firestore['client_id'], 'client-1');
    expect(firestore['weight_kg'], 70.5);
    expect(firestore['measurement_date'], '2026-12-17');
    expect(firestore['source'], 'client');
    expect(firestore['created_at'], now);
    expect(firestore['updated_at'], now);
    expect(firestore['entered_by'], 'client-1');
    expect(firestore.containsKey('permission_granted'), isFalse);
    expect(firestore['sync_status'], 'synced');
    expect(firestore.containsKey('replaced_at'), isFalse);
    expect(firestore.containsKey('previous_weight_kg'), isFalse);
  });

  test("Given replacement fields, when toFirestore runs, then the fields are included when set", () {
    final record = buildRecord(replacedAt: replacedAt, previousWeightKg: 68.0);
    final firestore = record.toFirestore();
    expect(firestore['replaced_at'], replacedAt);
    expect(firestore['previous_weight_kg'], 68.0);
  });

  test("Given string timestamps, when fromJson parses them, then they are accepted", () {
    final json = jsonRecord();
    final record = WeightRecord.fromJson(json);
    expect(record.id, '2026-12-17');
    expect(record.clientId, 'client-1');
    expect(record.weightKg, 70.5);
    expect(record.measurementDate, '2026-12-17');
    expect(record.source, WeightRecordSource.client);
    expect(record.createdAt, now);
    expect(record.updatedAt, now);
    expect(record.enteredBy, 'client-1');
  });

  test("Given a staff source with permission, when fromJson parses it, then it is accepted", () {
    final json = jsonRecord(source: 'staff', permissionGranted: true);
    final record = WeightRecord.fromJson(json);
    expect(record.source, WeightRecordSource.staff);
    expect(record.enteredBy, 'client-1');
    expect(record.permissionGranted, true);
  });

  test(
    "Given a pending sync status, when fromJson parses it, then it is accepted",
    () {
      final json = jsonRecord(syncStatus: 'pending');
      final record = WeightRecord.fromJson(json);
      expect(record.syncStatus, WeightRecordSyncStatus.pending);
    },
  );

  test("Given replacement fields, when fromJson parses them, then they are accepted", () {
    final json = jsonRecord(
      replacedAt: replacedAt.toIso8601String(),
      previousWeightKg: 68.0,
    );
    final record = WeightRecord.fromJson(json);
    expect(record.replacedAt, replacedAt);
    expect(record.previousWeightKg, 68.0);
  });

  test(
    "Given an invalid source, when fromJson parses it, then it is rejected",
    () {
      expect(
        () => WeightRecord.fromJson(jsonRecord(source: 'unknown')),
        throwsFormatException,
      );
    },
  );

  test("Given a weight record, when copyWith runs, then it creates a modified copy", () {
    final original = buildRecord();
    final copy = original.copyWith(
      weightKg: 72.0,
      measurementDate: '2026-12-18',
      permissionGranted: true,
    );
    expect(copy.id, original.id);
    expect(copy.clientId, original.clientId);
    expect(copy.weightKg, 72.0);
    expect(copy.measurementDate, '2026-12-18');
    expect(copy.permissionGranted, true);
    expect(copy.source, original.source);
    expect(copy.enteredBy, original.enteredBy);
  });

  test("Given clearPermissionGranted, when copyWith runs, then permissionGranted is null", () {
    final original = buildRecord(permissionGranted: true);
    final copy = original.copyWith(clearPermissionGranted: true);
    expect(copy.permissionGranted, isNull);
  });

  test(
    "Given clearReplacedAt, when copyWith runs, then replacedAt is null",
    () {
      final original = buildRecord(replacedAt: replacedAt);
      final copy = original.copyWith(clearReplacedAt: true);
      expect(copy.replacedAt, isNull);
    },
  );

  test("Given clearPreviousWeightKg, when copyWith runs, then previousWeightKg is null", () {
    final original = buildRecord(previousWeightKg: 68.0);
    final copy = original.copyWith(clearPreviousWeightKg: true);
    expect(copy.previousWeightKg, isNull);
  });

  test("Given a date, when weightRecordDateId runs, then it formats the Nepal calendar date", () {
    // 2026-12-17 08:30 UTC is still 2026-12-17 in Nepal (UTC+5:45)
    expect(weightRecordDateId(now), '2026-12-17');
    // Midnight UTC is early morning same day in Nepal
    expect(weightRecordDateId(DateTime.utc(2026, 12, 17, 0, 0)), '2026-12-17');
  });

  test("Given each WeightRecordSource value, when it is mapped, then it maps correctly", () {
    expect(WeightRecordSource.intake.value, 'intake');
    expect(WeightRecordSource.client.value, 'client');
    expect(WeightRecordSource.staff.value, 'staff');
    expect(
      WeightRecordSourceExtension.fromValue('intake'),
      WeightRecordSource.intake,
    );
    expect(
      WeightRecordSourceExtension.fromValue('client'),
      WeightRecordSource.client,
    );
    expect(
      WeightRecordSourceExtension.fromValue('staff'),
      WeightRecordSource.staff,
    );
    expect(
      () => WeightRecordSourceExtension.fromValue('unknown'),
      throwsFormatException,
    );
  });
}
