import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/weight_record.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/client/weight_repository.dart';

/// Minimum acceptable weight in kilograms.
const minRecordableWeightKg = 1.0;

/// Maximum acceptable weight in kilograms.
const maxRecordableWeightKg = 500.0;

/// Result of validating a weight or date input.
class WeightInputValidation {
  const WeightInputValidation._({required this.isValid, required this.message});
  const WeightInputValidation.valid() : this._(isValid: true, message: '');
  const WeightInputValidation.invalid(String message)
      : this._(isValid: false, message: message);

  final bool isValid;
  final String message;
}

/// Validates a free-text weight input.
///
/// - Required (non-empty)
/// - Parsable as a decimal number
/// - Greater than zero
/// - Within [minRecordableWeightKg] and [maxRecordableWeightKg]
WeightInputValidation validateWeight(String? value) {
  if (value == null || value.trim().isEmpty) {
    return const WeightInputValidation.invalid('Weight is required.');
  }
  final weight = double.tryParse(value.trim());
  if (weight == null) {
    return const WeightInputValidation.invalid('Enter a valid weight in kg.');
  }
  if (weight <= 0) {
    return const WeightInputValidation.invalid(
      'Weight must be greater than zero.',
    );
  }
  if (weight < minRecordableWeightKg) {
    return WeightInputValidation.invalid(
      'Weight must be at least ${minRecordableWeightKg.toInt()} kg.',
    );
  }
  if (weight > maxRecordableWeightKg) {
    return WeightInputValidation.invalid(
      'Weight must be no more than ${maxRecordableWeightKg.toInt()} kg.',
    );
  }
  return const WeightInputValidation.valid();
}

/// Validates that [dateIso] is not a future Nepal calendar date.
WeightInputValidation validateMeasurementDate(String? dateIso) {
  if (dateIso == null || dateIso.isEmpty) {
    return const WeightInputValidation.invalid('Measurement date is required.');
  }
  final parsed = DateTime.tryParse(dateIso);
  if (parsed == null) {
    return const WeightInputValidation.invalid('Enter a valid date.');
  }
  final todayNepal = nepalWallClock(DateTime.now());
  final selectedNepal = nepalWallClock(parsed);
  if (selectedNepal.isAfter(todayNepal)) {
    return const WeightInputValidation.invalid(
      'Measurement date cannot be in the future.',
    );
  }
  return const WeightInputValidation.valid();
}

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
