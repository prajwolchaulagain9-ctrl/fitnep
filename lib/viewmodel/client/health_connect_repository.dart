import '../../model/client/health_data_record.dart';
import '../../model/client/step_history.dart' show nepalToday;
import '../../model/shared/nepal_time.dart';
import '../../repo/client/health_data_repository.dart';
import 'health_connect_service.dart';

/// The source label of a day read from Health Connect.
const healthConnectSource = 'HEALTH_CONNECT';

/// How many Nepal days are read, today included. An app may read back to 30
/// days before its permission was granted, so a 31st day could be cut off and
/// look like a real, lower total.
const healthConnectDays = 30;

/// Reads the client's Nepal days from Health Connect: one record per day, the
/// newest first. A day without data has no record. Contacts Health Connect only
/// while [status] says that the client is connected.
class HealthConnectHealthDataRepository implements HealthDataRepository {
  const HealthConnectHealthDataRepository(
    this._service,
    this.status, {
    this.now = DateTime.now,
  });

  final HealthConnectService _service;
  final HealthConnectStatus status;
  final DateTime Function() now;

  @override
  Future<bool> isAvailable() async =>
      status != HealthConnectStatus.unavailable &&
      status != HealthConnectStatus.needsInstall;

  @override
  Future<HealthDataResult> getStepsAndActivity() async {
    if (!status.isConnected) {
      return HealthDataResult(
        records: const [],
        hasError: true,
        error: switch (status) {
          HealthConnectStatus.unavailable =>
            'Health Connect is not available on this phone.',
          HealthConnectStatus.needsInstall =>
            'Health Connect must be installed or updated first.',
          HealthConnectStatus.error => 'Could not check Health Connect.',
          HealthConnectStatus.denied => 'Permission was not given.',
          _ => 'Health Connect is not connected.',
        },
      );
    }
    final today = nepalToday(now());
    final HealthConnectReading reading;
    try {
      reading = await _service.readDays(
        nepalWallClockToUtc(
          today.subtract(const Duration(days: healthConnectDays - 1)),
        ),
      );
    } on Exception {
      return const HealthDataResult(
        records: [],
        hasError: true,
        error: 'Health Connect did not answer. Please try again.',
      );
    }
    return HealthDataResult(
      records: [
        for (final day in reading.days.reversed)
          if (day.steps != null ||
              day.activeMinutes != null ||
              day.distanceMeters != null ||
              day.activeCaloriesKcal != null)
            HealthDataRecord(
              steps: day.steps,
              activeMinutes: day.activeMinutes,
              distance: day.distanceMeters,
              activeCalories: day.activeCaloriesKcal,
              recordedAt: reading.observedAt,
              day: nepalToday(day.start),
              source: healthConnectSource,
              isMock: false,
            ),
      ],
    );
  }
}
