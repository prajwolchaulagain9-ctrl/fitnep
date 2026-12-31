import '../../shared/nepal_time.dart';
import 'weight_progress.dart' show maxWeightKg, minWeightKg;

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
/// - Within [minWeightKg] and [maxWeightKg]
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
  if (weight < minWeightKg) {
    return WeightInputValidation.invalid(
      'Weight must be at least ${minWeightKg.toInt()} kg.',
    );
  }
  if (weight > maxWeightKg) {
    return WeightInputValidation.invalid(
      'Weight must be no more than ${maxWeightKg.toInt()} kg.',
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
