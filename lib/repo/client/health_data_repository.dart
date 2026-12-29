import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/health_data_record.dart';

/// The source label stamped on every mock fixture record.
const mockDataSource = 'MOCK_FIXTURE';

/// The contract for reading health data (steps, distance, activity minutes
/// and active calories).
///
/// Implementations must never mix mock records with real Health Connect
/// records, and must always set [HealthDataRecord.isMock] and
/// [HealthDataRecord.source] truthfully.
abstract class HealthDataRepository {
  const HealthDataRepository();

  /// Whether a real data source is available on this device.
  ///
  /// For the mock repository this always returns false because no real device
  /// integration exists.
  Future<bool> isAvailable();

  /// Reads step count, distance, activity minutes and active calories.
  ///
  /// Mock implementations return canned fixtures marked with
  /// [HealthDataRecord.isMock] = true and [HealthDataRecord.source] =
  /// `MOCK_FIXTURE`.
  Future<HealthDataResult> getStepsAndActivity();
}

/// Provides the mock health-data repository for development and demo use.
///
/// Mock mode is opt-in via [AppConfig.healthDataMockEnabled] and is disabled
/// by default, so mock data can never appear in production builds unless a
/// developer explicitly enables it.
final mockHealthDataRepositoryProvider = Provider<HealthDataRepository>(
  (ref) => const MockHealthDataRepository(),
);

/// A mock (development/demo) health-data repository.
///
/// Every record it returns is explicitly labelled `source: MOCK_FIXTURE` and
/// `isMock: true`. It never contacts Health Connect and never reads real
/// device data.
class MockHealthDataRepository implements HealthDataRepository {
  const MockHealthDataRepository();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<HealthDataResult> getStepsAndActivity() async {
    // Simulate a brief async load so the UI can exercise its loading state.
    await Future<void>.delayed(const Duration(milliseconds: 400));

    final now = DateTime.now().toUtc();
    return HealthDataResult(
      records: [
        HealthDataRecord(
          steps: 7_342,
          activeMinutes: 45,
          distance: 5_200.0,
          activeCalories: 320.0,
          recordedAt: now.subtract(const Duration(hours: 2)),
          source: mockDataSource,
          isMock: true,
        ),
        HealthDataRecord(
          steps: 5_891,
          activeMinutes: 32,
          distance: 4_100.0,
          activeCalories: 240.0,
          recordedAt: now.subtract(const Duration(days: 1)),
          source: mockDataSource,
          isMock: true,
        ),
        HealthDataRecord(
          steps: 9_120,
          activeMinutes: 58,
          distance: 6_400.0,
          activeCalories: 410.0,
          recordedAt: now.subtract(const Duration(days: 2)),
          source: mockDataSource,
          isMock: true,
        ),
        HealthDataRecord(
          steps: 4_210,
          activeMinutes: 24,
          distance: 2_900.0,
          activeCalories: 180.0,
          recordedAt: now.subtract(const Duration(days: 3)),
          source: mockDataSource,
          isMock: true,
        ),
        HealthDataRecord(
          steps: 11_050,
          activeMinutes: 72,
          distance: 7_800.0,
          activeCalories: 560.0,
          recordedAt: now.subtract(const Duration(days: 4)),
          source: mockDataSource,
          isMock: true,
        ),
      ],
    );
  }
}
