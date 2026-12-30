import 'package:fitnep/repo/client/health_data_repository.dart';
import 'package:fitnep/viewmodel/client/health_connect_repository.dart';
import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_health_connect.dart';

void main() {
  group('MockHealthDataRepository', () {
    test('Given mock repository, when getStepsAndActivity is called, '
        'then all records are labelled MOCK_FIXTURE with isMock=true and '
        'contain all four measurements', () async {
      final repository = const MockHealthDataRepository();
      final result = await repository.getStepsAndActivity();

      expect(result.hasError, false);
      expect(result.records, isNotEmpty);

      for (final record in result.records) {
        expect(record.source, 'MOCK_FIXTURE');
        expect(record.isMock, true);
        expect(record.sourceDisplayLabel, 'MOCK DATA');
        // All four measurements present.
        expect(record.steps, greaterThan(0));
        expect(record.activeMinutes, greaterThan(0));
        expect(record.distance, isNotNull);
        expect(record.activeCalories, isNotNull);
        expect(record.distance, greaterThan(0));
        expect(record.activeCalories, greaterThan(0));
      }
    });

    test('Given mock repository, when getStepsAndActivity is called, '
        'then it never mixes mock and real data', () async {
      final repository = const MockHealthDataRepository();
      final result = await repository.getStepsAndActivity();

      for (final record in result.records) {
        expect(record.source, equals('MOCK_FIXTURE'));
        expect(record.isMock, equals(true));
        expect(record.source, isNot(equals('HEALTH_CONNECT')));
        expect(record.isMock, isNot(equals(false)));
      }
    });
  });

  group('HealthConnectHealthDataRepository', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late FakeHealthConnect phone;
    setUp(
      () =>
          phone = FakeHealthConnect()
            ..granted = {'steps', 'activity', 'distance', 'calories'},
    );

    HealthConnectHealthDataRepository repository([
      HealthConnectStatus status = HealthConnectStatus.granted,
    ]) =>
        HealthConnectHealthDataRepository(const HealthConnectService(), status);

    test(
      'Given all four measurements today, when getStepsAndActivity is called, '
      'then one reading returns a record with all four',
      () async {
        phone
          ..steps[0] = 5000
          ..minutes[0] = 30
          ..distance[0] = 2500.0
          ..calories[0] = 200.0;

        final result = await repository().getStepsAndActivity();

        expect(result.hasError, false);
        expect(result.records, hasLength(1));
        expect(phone.count('readDays'), 1);

        final record = result.records.first;
        expect(record.source, 'HEALTH_CONNECT');
        expect(record.isMock, false);
        expect(record.sourceDisplayLabel, 'HEALTH CONNECT');
        expect(record.steps, 5000);
        expect(record.activeMinutes, 30);
        expect(record.distance, 2500.0);
        expect(record.activeCalories, 200.0);
      },
    );

    test('Given a day with only distance, when getStepsAndActivity is called, '
        'then its record has no steps, minutes or calories', () async {
      phone.distance[0] = 2500.0;

      final result = await repository().getStepsAndActivity();

      final record = result.records.single;
      expect(record.distance, 2500.0);
      expect(record.steps, isNull);
      expect(record.activeMinutes, isNull);
      expect(record.activeCalories, isNull);
    });

    test('Given distance and calories were not allowed, when '
        'getStepsAndActivity is called, then the record has null distance and '
        'calories (missing, not zero)', () async {
      phone
        ..granted = {'steps', 'activity'}
        ..steps[0] = 5000
        ..minutes[0] = 30
        ..distance[0] = 2500.0
        ..calories[0] = 200.0;

      final result = await repository().getStepsAndActivity();

      expect(result.hasError, false);
      final record = result.records.first;
      expect(record.distance, isNull);
      expect(record.activeCalories, isNull);
      // Steps and minutes still have data.
      expect(record.steps, 5000);
      expect(record.activeMinutes, 30);
    });

    for (final (status, error) in [
      (HealthConnectStatus.denied, 'Permission was not given.'),
      (HealthConnectStatus.notRequested, 'Health Connect is not connected.'),
      (
        HealthConnectStatus.unavailable,
        'Health Connect is not available on this phone.',
      ),
    ]) {
      test(
        'Given status is ${status.name}, when getStepsAndActivity is called, '
        'then it returns an error result without reading',
        () async {
          final result = await repository(status).getStepsAndActivity();

          expect(result.hasError, true);
          expect(result.records, isEmpty);
          expect(result.error, error);
          expect(phone.calls, isEmpty);
        },
      );
    }

    test('Given the reading fails, when getStepsAndActivity is called, '
        'then it returns an error result without fabricating data', () async {
      phone
        ..steps[0] = 5000
        ..readFailure = PlatformException(code: 'failed');

      final result = await repository().getStepsAndActivity();

      expect(result.hasError, true);
      expect(result.records, isEmpty);
      expect(result.error, contains('Health Connect did not answer'));
    });

    test('Given recorded zeros, when getStepsAndActivity is called, '
        'then the record keeps them as real zeros', () async {
      phone
        ..steps[0] = 0
        ..minutes[0] = 0
        ..distance[0] = 0.0
        ..calories[0] = 0.0;

      final result = await repository().getStepsAndActivity();

      expect(result.hasError, false);
      final record = result.records.single;
      expect(record.steps, 0);
      expect(record.activeMinutes, 0);
      expect(record.distance, 0.0);
      expect(record.activeCalories, 0.0);
      expect(record.source, 'HEALTH_CONNECT');
      expect(record.isMock, false);
    });
  });
}
