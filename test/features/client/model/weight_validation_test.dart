import 'package:fitnep/viewmodel/client/weight_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('validateWeight', () {
    test('accepts a valid weight', () {
      final result = validateWeight('70.5');
      expect(result.isValid, isTrue);
      expect(result.message, isEmpty);
    });

    test('accepts an integer weight', () {
      final result = validateWeight('70');
      expect(result.isValid, isTrue);
    });

    test('rejects empty weight', () {
      final result = validateWeight('');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight is required.');
    });

    test('rejects whitespace-only weight', () {
      final result = validateWeight('   ');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight is required.');
    });

    test('rejects null weight', () {
      final result = validateWeight(null);
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight is required.');
    });

    test('rejects non-numeric input', () {
      final result = validateWeight('abc');
      expect(result.isValid, isFalse);
      expect(result.message, 'Enter a valid weight in kg.');
    });

    test('rejects weight with units', () {
      final result = validateWeight('70 kg');
      expect(result.isValid, isFalse);
      expect(result.message, 'Enter a valid weight in kg.');
    });

    test('rejects zero weight', () {
      final result = validateWeight('0');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be greater than zero.');
    });

    test('rejects negative weight', () {
      final result = validateWeight('-5.5');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be greater than zero.');
    });

    test('rejects weight below minimum', () {
      final result = validateWeight('0.5');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be at least 1 kg.');
    });

    test('rejects weight above maximum', () {
      final result = validateWeight('500.1');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be no more than 500 kg.');
    });

    test('accepts boundary minimum weight', () {
      final result = validateWeight('1');
      expect(result.isValid, isTrue);
    });

    test('accepts boundary maximum weight', () {
      final result = validateWeight('500');
      expect(result.isValid, isTrue);
    });

    test('trims surrounding whitespace', () {
      final result = validateWeight('  70.5  ');
      expect(result.isValid, isTrue);
    });
  });

  group('validateMeasurementDate', () {
    test('accepts today\'s Nepal date', () {
      final result = validateMeasurementDate('2026-12-17');
      expect(result.isValid, isTrue);
    });

    test('accepts a past date', () {
      final result = validateMeasurementDate('2026-12-01');
      expect(result.isValid, isTrue);
    });

    test('rejects empty date', () {
      final result = validateMeasurementDate('');
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date is required.');
    });

    test('rejects null date', () {
      final result = validateMeasurementDate(null);
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date is required.');
    });

    test('rejects invalid date string', () {
      final result = validateMeasurementDate('not-a-date');
      expect(result.isValid, isFalse);
      expect(result.message, 'Enter a valid date.');
    });

    test('rejects future date', () {
      final now = DateTime.now();
      final tomorrow =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${(now.day + 1).toString().padLeft(2, '0')}';
      final result = validateMeasurementDate(tomorrow);
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date cannot be in the future.');
    });
  });
}
