import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/weight_history_entry.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/viewmodel/client/weight_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockWeightRepository implements WeightRepository {
  _MockWeightRepository();
  Future<List<WeightRecord>> Function(String) getWeightHistoryImpl =
      (_) async => <WeightRecord>[];

  @override
  Future<List<WeightRecord>> getWeightHistory(String clientId) =>
      getWeightHistoryImpl(clientId);

  @override
  Future<WeightRecord?> getWeightForDate(
    String clientId,
    String date,
  ) async => null;

  @override
  Future<bool> weightRecordExists(String clientId, String date) async => false;

  @override
  Future<void> addWeightRecord(WeightRecord record) async {}

  @override
  Future<void> updateWeightRecord(WeightRecord record) async {}

  @override
  Future<void> replaceWeightRecord(WeightRecord record) async {}
}

void main() {
  group('weightHistoryProvider', () {
    test('returns empty list when no records exist', () async {
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => <WeightRecord>[];
      final container = ProviderContainer(
        overrides: [
          weightRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(
        weightHistoryProvider('client-1').future,
      );
      expect(result, isEmpty);
    });

    test('returns Firestore records sorted newest first', () async {
      final now = DateTime.utc(2026, 12, 17, 8, 30);
      final records = [
        WeightRecord(
          id: '2026-12-15',
          clientId: 'client-1',
          weightKg: 68.0,
          measurementDate: '2026-12-15',
          source: WeightRecordSource.client,
          createdAt: now,
          updatedAt: now,
          enteredBy: 'client-1',
        ),
        WeightRecord(
          id: '2026-12-17',
          clientId: 'client-1',
          weightKg: 70.5,
          measurementDate: '2026-12-17',
          source: WeightRecordSource.client,
          createdAt: now,
          updatedAt: now,
          enteredBy: 'client-1',
        ),
        WeightRecord(
          id: '2026-12-16',
          clientId: 'client-1',
          weightKg: 69.0,
          measurementDate: '2026-12-16',
          source: WeightRecordSource.client,
          createdAt: now,
          updatedAt: now,
          enteredBy: 'client-1',
        ),
      ];
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => records;
      final container = ProviderContainer(
        overrides: [
          weightRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(
        weightHistoryProvider('client-1').future,
      );
      expect(result, hasLength(3));
      expect(result[0].measurementDate, '2026-12-17');
      expect(result[0].weightKg, 70.5);
      expect(result[1].measurementDate, '2026-12-16');
      expect(result[1].weightKg, 69.0);
      expect(result[2].measurementDate, '2026-12-15');
      expect(result[2].weightKg, 68.0);
    });

    test('includes replaced weight with audit info', () async {
      final now = DateTime.utc(2026, 12, 17, 8, 30);
      final replacedAt = DateTime.utc(2026, 12, 17, 10, 0);
      final record = WeightRecord(
        id: '2026-12-17',
        clientId: 'client-1',
        weightKg: 72.0,
        measurementDate: '2026-12-17',
        source: WeightRecordSource.client,
        createdAt: now,
        updatedAt: replacedAt,
        enteredBy: 'client-1',
        replacedAt: replacedAt,
        previousWeightKg: 70.0,
      );
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => [record];
      final container = ProviderContainer(
        overrides: [
          weightRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(
        weightHistoryProvider('client-1').future,
      );
      expect(result, hasLength(1));
      expect(result[0].weightKg, 72.0);
      expect(result[0].previousWeightKg, 70.0);
      expect(result[0].replacedAt, replacedAt);
    });

    test('latestWeightProvider returns null when no records', () async {
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => <WeightRecord>[];
      final container = ProviderContainer(
        overrides: [
          weightRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(
        latestWeightProvider('client-1').future,
      );
      expect(result, isNull);
    });

    test('latestWeightProvider returns latest weight', () async {
      final now = DateTime.utc(2026, 12, 17, 8, 30);
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => [
            WeightRecord(
              id: '2026-12-16',
              clientId: 'client-1',
              weightKg: 69.0,
              measurementDate: '2026-12-16',
              source: WeightRecordSource.client,
              createdAt: now,
              updatedAt: now,
              enteredBy: 'client-1',
            ),
            WeightRecord(
              id: '2026-12-17',
              clientId: 'client-1',
              weightKg: 70.5,
              measurementDate: '2026-12-17',
              source: WeightRecordSource.client,
              createdAt: now,
              updatedAt: now,
              enteredBy: 'client-1',
            ),
          ];
      final container = ProviderContainer(
        overrides: [
          weightRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(
        latestWeightProvider('client-1').future,
      );
      expect(result, 70.5);
    });
  });
}
