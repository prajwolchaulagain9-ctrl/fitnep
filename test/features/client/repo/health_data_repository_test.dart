import 'package:fitnep/repo/client/health_data_repository.dart';
import 'package:fitnep/viewmodel/client/health_connect_repository.dart';
import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHealthConnectService extends HealthConnectService {
  _FakeHealthConnectService({
    this.readStepsResult,
    this.readActivityResult,
    this.readDistanceResult,
    this.readCaloriesResult,
    this.getStatusResult = HealthConnectStatus.granted,
    this.throwOnRead = false,
  });

  final Map<String, dynamic>? readStepsResult;
  final Map<String, dynamic>? readActivityResult;
  final Map<String, dynamic>? readDistanceResult;
  final Map<String, dynamic>? readCaloriesResult;
  final HealthConnectStatus getStatusResult;
  final bool throwOnRead;

  int readStepsCalls = 0;
  int readActivityCalls = 0;
  int readDistanceCalls = 0;
  int readCaloriesCalls = 0;

  @override
  Future<HealthConnectStatus> getStatus() async => getStatusResult;

  @override
  Future<Map<String, dynamic>?> readSteps() async {
    readStepsCalls++;
    if (throwOnRead) throw Exception('read steps failed');
    return readStepsResult;
  }

  @override
  Future<Map<String, dynamic>?> readActivity() async {
    readActivityCalls++;
    if (throwOnRead) throw Exception('read activity failed');
    return readActivityResult;
  }

  @override
  Future<Map<String, dynamic>?> readDistance() async {
    readDistanceCalls++;
    if (throwOnRead) throw Exception('read distance failed');
    return readDistanceResult;
  }

  @override
  Future<Map<String, dynamic>?> readCalories() async {
    readCaloriesCalls++;
    if (throwOnRead) throw Exception('read calories failed');
    return readCaloriesResult;
  }
}

void main() {
  group('MockHealthDataRepository', () {
    test(
      'Given mock repository, when getStepsAndActivity is called, '
      'then all records are labelled MOCK_FIXTURE with isMock=true and '
      'contain all four measurements',
      () async {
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
      },
    );

    test(
      'Given mock repository, when getStepsAndActivity is called, '
      'then it never mixes mock and real data',
      () async {
        final repository = const MockHealthDataRepository();
        final result = await repository.getStepsAndActivity();

        for (final record in result.records) {
          expect(record.source, equals('MOCK_FIXTURE'));
          expect(record.isMock, equals(true));
          expect(record.source, isNot(equals('HEALTH_CONNECT')));
          expect(record.isMock, isNot(equals(false)));
        }
      },
    );
  });

  group('HealthConnectHealthDataRepository', () {
    test(
      'Given all four service calls succeed, when getStepsAndActivity is '
      'called, then it calls all four service methods and returns a record '
      'with all four measurements',
      () async {
        final service = _FakeHealthConnectService(
          readStepsResult: {'totalSteps': 5000, 'recordCount': 1, 'source': 'HEALTH_CONNECT'},
          readActivityResult: {'totalActiveMinutes': 30, 'recordCount': 1, 'source': 'HEALTH_CONNECT'},
          readDistanceResult: {'totalDistanceMeters': 2500.0, 'recordCount': 1, 'source': 'HEALTH_CONNECT'},
          readCaloriesResult: {'totalActiveCaloriesKcal': 200.0, 'recordCount': 1, 'source': 'HEALTH_CONNECT'},
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, false);
        expect(result.records, hasLength(1));
        expect(service.readStepsCalls, 1);
        expect(service.readActivityCalls, 1);
        expect(service.readDistanceCalls, 1);
        expect(service.readCaloriesCalls, 1);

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

    test(
      'Given distance and calories are null from service, when '
      'getStepsAndActivity is called, then the record has null distance and '
      'calories (missing, not zero)',
      () async {
        final service = _FakeHealthConnectService(
          readStepsResult: {'totalSteps': 5000},
          readActivityResult: {'totalActiveMinutes': 30},
          readDistanceResult: null,
          readCaloriesResult: null,
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, false);
        final record = result.records.first;
        expect(record.distance, isNull);
        expect(record.activeCalories, isNull);
        // Steps and minutes still have data.
        expect(record.steps, 5000);
        expect(record.activeMinutes, 30);
      },
    );

    test(
      'Given status is not granted, when getStepsAndActivity is called, '
      'then it returns an error result without calling read methods',
      () async {
        final service = _FakeHealthConnectService(
          getStatusResult: HealthConnectStatus.denied,
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, true);
        expect(result.records, isEmpty);
        expect(result.error, 'Health data permission was denied.');
        expect(service.readStepsCalls, 0);
        expect(service.readActivityCalls, 0);
        expect(service.readDistanceCalls, 0);
        expect(service.readCaloriesCalls, 0);
      },
    );

    test(
      'Given status is not requested, when getStepsAndActivity is called, '
      'then it returns an error result',
      () async {
        final service = _FakeHealthConnectService(
          getStatusResult: HealthConnectStatus.notRequested,
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, true);
        expect(result.error, 'Health data permission has not been granted.');
      },
    );

    test(
      'Given status is unavailable, when getStepsAndActivity is called, '
      'then it returns an error result',
      () async {
        final service = _FakeHealthConnectService(
          getStatusResult: HealthConnectStatus.unavailable,
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, true);
        expect(result.error, 'Health Connect is not available on this device.');
      },
    );

    test(
      'Given read steps throws, when getStepsAndActivity is called, '
      'then it returns an error result without fabricating data',
      () async {
        final service = _FakeHealthConnectService(
          readStepsResult: {'totalSteps': 5000},
          readActivityResult: {'totalActiveMinutes': 30},
          readDistanceResult: {'totalDistanceMeters': 2500.0},
          readCaloriesResult: {'totalActiveCaloriesKcal': 200.0},
          throwOnRead: true,
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, true);
        expect(result.records, isEmpty);
        expect(result.error, contains('Could not read health data'));
      },
    );

    test(
      'Given granted status with empty results, when getStepsAndActivity is '
      'called, then it returns an empty result (not an error)',
      () async {
        final service = _FakeHealthConnectService(
          readStepsResult: {'totalSteps': 0},
          readActivityResult: {'totalActiveMinutes': 0},
          readDistanceResult: {'totalDistanceMeters': 0.0},
          readCaloriesResult: {'totalActiveCaloriesKcal': 0.0},
        );
        final repository = HealthConnectHealthDataRepository(service);

        final result = await repository.getStepsAndActivity();

        expect(result.hasError, false);
        expect(result.records, hasLength(1));
        final record = result.records.first;
        expect(record.steps, 0);
        expect(record.activeMinutes, 0);
        expect(record.distance, 0.0);
        expect(record.activeCalories, 0.0);
        expect(record.source, 'HEALTH_CONNECT');
        expect(record.isMock, false);
      },
    );
  });
}
