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
/// It reports permission status rather than fabricating readings. Real step
/// and activity data reads are not yet implemented; when permissions are
/// granted it returns an empty result (not mocked data).
class HealthConnectHealthDataRepository implements HealthDataRepository {
  const HealthConnectHealthDataRepository(this._service);

  final HealthConnectService _service;

  @override
  Future<bool> isAvailable() async => _service.isAvailable();

  @override
  Future<HealthDataResult> getStepsAndActivity() async {
    final status = await _service.getStatus();
    switch (status) {
      case HealthConnectStatus.granted:
        // Permissions granted but real reads are not implemented yet.
        return const HealthDataResult(records: []);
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
    }
  }
}

/// The Health Connect service provider, exposed so the repository can use it.
final healthConnectServiceProvider = Provider<HealthConnectService>((ref) {
  return HealthConnectService();
});
