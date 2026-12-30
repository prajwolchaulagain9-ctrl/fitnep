import 'package:fitnep/viewmodel/client/weight_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Given each weight, when it is validated, then it is accepted or explains why not', () {
    // The message is null for an accepted weight.
    for (final (name, input, message) in const [
      ('a decimal weight', '70.5', null),
      ('a whole number', '70', null),
      ('the minimum', '1', null),
      ('the maximum', '500', null),
      ('spaces around it', '  70.5  ', null),
      ('an empty field', '', 'Weight is required.'),
      ('only spaces', '   ', 'Weight is required.'),
      ('nothing', null, 'Weight is required.'),
      ('letters', 'abc', 'Enter a valid weight in kg.'),
      ('a unit', '70 kg', 'Enter a valid weight in kg.'),
      ('zero', '0', 'Weight must be greater than zero.'),
      ('a negative weight', '-5.5', 'Weight must be greater than zero.'),
      ('below the minimum', '0.5', 'Weight must be at least 1 kg.'),
      ('above the maximum', '500.1', 'Weight must be no more than 500 kg.'),
    ]) {
      final result = validateWeight(input);
      expect(result.isValid, message == null, reason: name);
      expect(result.message, message ?? isEmpty, reason: name);
    }
  });

  test('Given each measurement date, when it is validated, then it is accepted or explains why not', () {
    final now = DateTime.now();
    final tomorrow =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${(now.day + 1).toString().padLeft(2, '0')}';
    for (final (name, input, message) in [
      ('a day in December', '2026-12-17', null),
      ('the first of the month', '2026-12-01', null),
      ('an empty field', '', 'Measurement date is required.'),
      ('nothing', null, 'Measurement date is required.'),
      ('text', 'not-a-date', 'Enter a valid date.'),
      ('tomorrow', tomorrow, 'Measurement date cannot be in the future.'),
    ]) {
      final result = validateMeasurementDate(input);
      expect(result.isValid, message == null, reason: name);
      expect(result.message, message ?? isEmpty, reason: name);
    }
  });
}
