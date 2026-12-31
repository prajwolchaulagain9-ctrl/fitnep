import 'package:fitnep/viewmodel/client/weight_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('validateWeight', () {
    test("Given a valid weight, when it is validated, then it is accepted", () {
      final result = validateWeight('70.5');
      expect(result.isValid, isTrue);
      expect(result.message, isEmpty);
    });

    test(
      "Given an integer weight, when it is validated, then it is accepted",
      () {
        final result = validateWeight('70');
        expect(result.isValid, isTrue);
      },
    );

    test(
      "Given an empty weight, when it is validated, then it is rejected",
      () {
        final result = validateWeight('');
        expect(result.isValid, isFalse);
        expect(result.message, 'Weight is required.');
      },
    );

    test("Given a whitespace-only weight, when it is validated, then it is rejected", () {
      final result = validateWeight('   ');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight is required.');
    });

    test("Given a null weight, when it is validated, then it is rejected", () {
      final result = validateWeight(null);
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight is required.');
    });

    test(
      "Given a non-numeric weight, when it is validated, then it is rejected",
      () {
        final result = validateWeight('abc');
        expect(result.isValid, isFalse);
        expect(result.message, 'Enter a valid weight in kg.');
      },
    );

    test(
      "Given a weight with units, when it is validated, then it is rejected",
      () {
        final result = validateWeight('70 kg');
        expect(result.isValid, isFalse);
        expect(result.message, 'Enter a valid weight in kg.');
      },
    );

    test("Given a zero weight, when it is validated, then it is rejected", () {
      final result = validateWeight('0');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be greater than zero.');
    });

    test(
      "Given a negative weight, when it is validated, then it is rejected",
      () {
        final result = validateWeight('-5.5');
        expect(result.isValid, isFalse);
        expect(result.message, 'Weight must be greater than zero.');
      },
    );

    test("Given a weight below the minimum, when it is validated, then it is rejected", () {
      final result = validateWeight('0.5');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be at least 1 kg.');
    });

    test("Given a weight above the maximum, when it is validated, then it is rejected", () {
      final result = validateWeight('500.1');
      expect(result.isValid, isFalse);
      expect(result.message, 'Weight must be no more than 500 kg.');
    });

    test("Given a weight at the minimum boundary, when it is validated, then it is accepted", () {
      final result = validateWeight('1');
      expect(result.isValid, isTrue);
    });

    test("Given a weight at the maximum boundary, when it is validated, then it is accepted", () {
      final result = validateWeight('500');
      expect(result.isValid, isTrue);
    });

    test("Given a weight with surrounding whitespace, when it is validated, then the whitespace is trimmed", () {
      final result = validateWeight('  70.5  ');
      expect(result.isValid, isTrue);
    });
  });

  group('validateMeasurementDate', () {
    final midnight = DateTime.utc(2026, 12, 31, 18, 15);

    test('Rejects tomorrow just before Nepal midnight', () {
      final before = midnight.subtract(const Duration(seconds: 1));
      expect(
        validateMeasurementDate('2027-01-01', now: before).isValid,
        isFalse,
      );
    });

    test('Rejects invalid calendar days instead of rolling them over', () {
      expect(
        validateMeasurementDate('2026-02-29', now: midnight).isValid,
        isFalse,
      );
    });

    test(
      "Given today's Nepal date, when it is validated, then it is accepted",
      () {
        final result = validateMeasurementDate('2027-01-01', now: midnight);
        expect(result.isValid, isTrue);
      },
    );

    test("Given a past date, when it is validated, then it is accepted", () {
      final result = validateMeasurementDate('2026-12-01', now: midnight);
      expect(result.isValid, isTrue);
    });

    test("Given an empty date, when it is validated, then it is rejected", () {
      final result = validateMeasurementDate('');
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date is required.');
    });

    test("Given a null date, when it is validated, then it is rejected", () {
      final result = validateMeasurementDate(null);
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date is required.');
    });

    test(
      "Given an invalid date string, when it is validated, then it is rejected",
      () {
        final result = validateMeasurementDate('not-a-date');
        expect(result.isValid, isFalse);
        expect(result.message, 'Enter a valid date.');
      },
    );

    test("Given a future date, when it is validated, then it is rejected", () {
      final result = validateMeasurementDate('2027-01-02', now: midnight);
      expect(result.isValid, isFalse);
      expect(result.message, 'Measurement date cannot be in the future.');
    });
  });
}
