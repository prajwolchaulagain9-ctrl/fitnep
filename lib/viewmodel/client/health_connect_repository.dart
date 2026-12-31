import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/health_data_record.dart';
import '../../repo/client/health_data_repository.dart';
import 'health_connect_service.dart';

const _hcRepoTag = 'HealthConnectRepo';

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
    debugPrint(
      '$_hcRepoTag · getStepsAndActivity → checking permission status',
    );
    final status = await _service.getStatus();
    debugPrint('$_hcRepoTag · getStepsAndActivity → status=$status');

    if (status != HealthConnectStatus.granted) {
      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → not granted, returning error (no reads)',
      );
      return _errorResult(status);
    }

    try {
      debugPrint('$_hcRepoTag · getStepsAndActivity → reading steps');
      final stepsData = await _service.readSteps();
      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → steps response: $stepsData',
      );

      debugPrint('$_hcRepoTag · getStepsAndActivity → reading activity');
      final activityData = await _service.readActivity();
      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → activity response: $activityData',
      );

      debugPrint('$_hcRepoTag · getStepsAndActivity → reading distance');
      final distanceData = await _service.readDistance();
      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → distance response: $distanceData',
      );

      debugPrint('$_hcRepoTag · getStepsAndActivity → reading calories');
      final caloriesData = await _service.readCalories();
      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → calories response: $caloriesData',
      );

      final steps = stepsData?['totalSteps'] as int? ?? 0;
      final activeMinutes = activityData?['totalActiveMinutes'] as int? ?? 0;
      final distanceMeters = distanceData?['totalDistanceMeters'] as double?;
      final activeCaloriesKcal =
          caloriesData?['totalActiveCaloriesKcal'] as double?;

      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → parsed: steps=$steps activeMinutes=$activeMinutes '
        'distance=$distanceMeters activeCalories=$activeCaloriesKcal',
      );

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

      debugPrint(
        '$_hcRepoTag · getStepsAndActivity → created real record: source=${record.source} '
        'isMock=${record.isMock} recordedAt=${record.recordedAt}',
      );

      return HealthDataResult(records: [record]);
    } on Exception catch (e) {
      debugPrint('$_hcRepoTag · getStepsAndActivity → read threw: $e');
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
