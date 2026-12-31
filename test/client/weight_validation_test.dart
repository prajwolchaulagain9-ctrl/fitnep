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
}
