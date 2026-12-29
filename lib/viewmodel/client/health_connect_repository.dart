import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/health_data_record.dart';
import '../../repo/client/health_data_repository.dart';
import 'health_connect_service.dart';

/// Provides the production health-data repository backed by Health Connect.
///
/// This wrapper translates the Android Health Connect method channel into the
/// shared [HealthDataRepository] interface. It is only used when
/// [AppConfig.healthDataMockEnabled] is false.
final healthConnectHealthDataRepositoryProvider =
    Provider<HealthDataRepository>((ref) {
      return HealthConnectHealthDataRepository(
        ref.watch(healthConnectServiceProvider),
      );
    });

/// Production implementation of [HealthDataRepository] over Health Connect.
///
/// Reads real step count, distance, active minutes and active calories from
/// the Android Health Connect SDK. Returns empty results (not mocked data)
/// when permissions are not granted or Health Connect is unavailable.
class HealthConnectHealthDataRepository implements HealthDataRepository {
  const HealthConnectHealthDataRepository(this._service);

  final HealthConnectService _service;

  @override
  Future<bool> isAvailable() async => _service.isAvailable();

  @override
  Future<HealthDataResult> getStepsAndActivity() async {
    final status = await _service.getStatus();

    if (status != HealthConnectStatus.granted) {
      return _errorResult(status);
    }

    try {
      final stepsData = await _service.readSteps();
      final activityData = await _service.readActivity();
      final distanceData = await _service.readDistance();
      final caloriesData = await _service.readCalories();

      final steps = stepsData?['totalSteps'] as int? ?? 0;
      final activeMinutes = activityData?['totalActiveMinutes'] as int? ?? 0;
      final distanceMeters =
          distanceData?['totalDistanceMeters'] as double?;
      final activeCaloriesKcal =
          caloriesData?['totalActiveCaloriesKcal'] as double?;

      final now = DateTime.now().toUtc();
      final record = HealthDataRecord(
        steps: steps,
        activeMinutes: activeMinutes,
        distance: distanceMeters,
        activeCalories: activeCaloriesKcal,
        recordedAt: now,
        source: 'HEALTH_CONNECT',
        isMock: false,
      );

      return HealthDataResult(records: [record]);
    } on Exception catch (e) {
      return HealthDataResult(
        records: [],
        hasError: true,
        error: 'Could not read health data: $e',
      );
    }
  }

  HealthDataResult _errorResult(HealthConnectStatus status) {
    switch (status) {
      case HealthConnectStatus.unavailable:
        return const HealthDataResult(
          records: [],
          hasError: true,
          error: 'Health Connect is not available on this device.',
        );
      case HealthConnectStatus.error:
        return const HealthDataResult(
          records: [],
          hasError: true,
          error: 'Could not check Health Connect status.',
        );
      case HealthConnectStatus.partiallyGranted:
        return const HealthDataResult(
          records: [],
          hasError: true,
          error: 'Some permissions were not granted.',
        );
      case HealthConnectStatus.denied:
        return const HealthDataResult(
          records: [],
          hasError: true,
          error: 'Health data permission was denied.',
        );
      case HealthConnectStatus.notRequested:
        return const HealthDataResult(
          records: [],
          hasError: true,
          error: 'Health data permission has not been granted.',
        );
      case HealthConnectStatus.granted:
        return const HealthDataResult(records: []);
    }
  }
}

/// The Health Connect service provider, exposed so the repository can use it.
final healthConnectServiceProvider = Provider<HealthConnectService>((ref) {
  return HealthConnectService();
});
