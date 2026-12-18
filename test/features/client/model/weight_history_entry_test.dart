import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/weight_history_entry.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17, 8, 30);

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
    WeightRecordSyncStatus? syncStatus,
    DateTime? replacedAt,
    double? previousWeightKg,
  }) =>
      WeightRecord(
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

  WeightEntry buildIntakeEntry({
    double weightKg = 68.0,
    DateTime? recordedAt,
  }) =>
      WeightEntry(
        weightKg: weightKg,
        recordedAt: recordedAt ?? now,
        heightCm: 170.0,
      );

  test('fromRecord creates entry with correct fields', () {
    final record = buildRecord(
      weightKg: 72.0,
      syncStatus: WeightRecordSyncStatus.pending,
      replacedAt: now,
      previousWeightKg: 70.0,
    );
    final entry = WeightHistoryEntry.fromRecord(record);

    expect(entry.id, '2026-12-17');
    expect(entry.clientId, 'client-1');
    expect(entry.weightKg, 72.0);
    expect(entry.measurementDate, '2026-12-17');
    expect(entry.source, WeightRecordSource.client);
    expect(entry.isFromIntake, isFalse);
    expect(entry.sourceLabel, 'Client');
    expect(entry.isPending, isTrue);
    expect(entry.previousWeightKg, 70.0);
  });

  test('fromIntakeEntry creates entry with intake source', () {
    final entry = WeightHistoryEntry.fromIntakeEntry(
      buildIntakeEntry(weightKg: 68.0),
      clientId: 'client-1',
    );

    expect(entry.id, 'intake-2026-12-17');
    expect(entry.clientId, 'client-1');
    expect(entry.weightKg, 68.0);
    expect(entry.measurementDate, '2026-12-17');
    expect(entry.source, WeightRecordSource.intake);
    expect(entry.isFromIntake, isTrue);
    expect(entry.sourceLabel, 'Intake');
    expect(entry.isPending, isFalse);
    expect(entry.syncStatus, isNull);
  });

  test('sourceLabel returns correct label for each source', () {
    final intakeEntry = WeightHistoryEntry.fromIntakeEntry(
      buildIntakeEntry(),
      clientId: 'client-1',
    );
    expect(intakeEntry.sourceLabel, 'Intake');

    final clientEntry = WeightHistoryEntry.fromRecord(
      buildRecord(source: WeightRecordSource.client),
    );
    expect(clientEntry.sourceLabel, 'Client');

    final staffEntry = WeightHistoryEntry.fromRecord(
      buildRecord(source: WeightRecordSource.staff),
    );
    expect(staffEntry.sourceLabel, 'Staff');
  });

  test('isPending is true only for pending sync status', () {
    final pending = WeightHistoryEntry.fromRecord(
      buildRecord(syncStatus: WeightRecordSyncStatus.pending),
    );
    expect(pending.isPending, isTrue);

    final synced = WeightHistoryEntry.fromRecord(
      buildRecord(syncStatus: WeightRecordSyncStatus.synced),
    );
    expect(synced.isPending, isFalse);

    final nullStatus = WeightHistoryEntry.fromRecord(buildRecord());
    expect(nullStatus.isPending, isFalse);
  });

  test('intake entry has null sync status', () {
    final entry = WeightHistoryEntry.fromIntakeEntry(
      buildIntakeEntry(),
      clientId: 'client-1',
    );
    expect(entry.syncStatus, isNull);
    expect(entry.isPending, isFalse);
  });
}
