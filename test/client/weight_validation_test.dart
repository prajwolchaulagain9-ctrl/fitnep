import 'package:flutter_test/flutter_test.dart';
import 'package:fitnep/client/models/weight_validation.dart';

void main() {
  // BMI and weight history use this number, so an impossible weight must be
  // explained rather than saved.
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

  // The day is Nepal's, whatever the phone's time zone, and changes at 18:15 UTC.
  test('Given each date, when it is validated, then only real Nepal days up to today are accepted', () {
    final midnight = DateTime.utc(2026, 12, 31, 18, 15);
    final before = midnight.subtract(const Duration(seconds: 1));
    const future = 'Measurement date cannot be in the future.';
    for (final (name, input, now, message) in [
      ('today from Nepal midnight', '2027-01-01', midnight, null),
      ('a past date', '2026-12-01', midnight, null),
      ('tomorrow', '2027-01-02', midnight, future),
      ('tomorrow just before midnight', '2027-01-01', before, future),
      (
        'a day that does not exist',
        '2026-02-29',
        midnight,
        'Enter a valid date.',
      ),
      ('not a date', 'not-a-date', midnight, 'Enter a valid date.'),
      ('an empty date', '', midnight, 'Measurement date is required.'),
      ('no date', null, midnight, 'Measurement date is required.'),
    ]) {
      final result = validateMeasurementDate(input, now: now);
      expect(result.isValid, message == null, reason: name);
      expect(result.message, message ?? isEmpty, reason: name);
    }
  });
}
