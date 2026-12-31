import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/weight_record.dart';
import '../data/weight_repository.dart';

/// Returns a function that records a client-entered weight record to Firestore.
///
/// The record is saved under the authenticated client's account with
/// [WeightRecordSource.client], creation/update timestamps, and the entering
/// user's Firebase UID. No new Firebase service is created — the existing
/// [weightRepositoryProvider] is reused.
final weightRecordControllerProvider = Provider((ref) {
  return ({
    required String clientId,
    required double weightKg,
    required String measurementDate,
    required String enteredBy,
  }) async {
    final now = DateTime.now().toUtc();
    final record = WeightRecord(
      id: weightRecordDateId(DateTime.parse(measurementDate)),
      clientId: clientId,
      weightKg: weightKg,
      measurementDate: measurementDate,
      source: WeightRecordSource.client,
      createdAt: now,
      updatedAt: now,
      enteredBy: enteredBy,
      syncStatus: WeightRecordSyncStatus.synced,
    );
    return ref.read(weightRepositoryProvider).addWeightRecord(record);
  };
});

/// Returns a function that replaces an existing daily weight record, called
/// after the client confirms replacement in the confirmation dialog.
///
/// The replacement preserves the original [WeightRecord.createdAt], sets
/// [updatedAt] and [replacedAt] to now, and records [previousWeightKg] from
/// the record being replaced. The operation is atomic via a Firestore
/// transaction, preventing race conditions when two saves for the same day
/// happen close together.
final replaceWeightRecordControllerProvider = Provider((ref) {
  return ({
    required String clientId,
    required double weightKg,
    required String measurementDate,
    required String enteredBy,
    required WeightRecord previousRecord,
  }) async {
    final now = DateTime.now().toUtc();
    final record = WeightRecord(
      id: weightRecordDateId(DateTime.parse(measurementDate)),
      clientId: clientId,
      weightKg: weightKg,
      measurementDate: measurementDate,
      source: WeightRecordSource.client,
      createdAt: previousRecord.createdAt,
      updatedAt: now,
      enteredBy: enteredBy,
      replacedAt: now,
      previousWeightKg: previousRecord.weightKg,
      syncStatus: WeightRecordSyncStatus.synced,
    );
    return ref.read(weightRepositoryProvider).replaceWeightRecord(record);
  };
});
