import 'package:fitnep/model/client/client_health_measurements.dart';
import 'package:fitnep/model/client/queued_weight_record.dart';
import 'package:fitnep/model/client/weight_history_entry.dart';
import 'package:fitnep/model/client/weight_record.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/viewmodel/client/weight_history.dart';
import 'package:fitnep/viewmodel/client/weight_queue_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/weight_sources.dart';

class _MockWeightRepository implements WeightRepository {
  _MockWeightRepository();
  Future<List<WeightRecord>> Function(String) getWeightHistoryImpl = (
    _,
  ) async => <WeightRecord>[];

  @override
  Future<List<WeightRecord>> getWeightHistory(String clientId) =>
      getWeightHistoryImpl(clientId);

  @override
  Future<WeightRecord?> getWeightForDate(String clientId, String date) async =>
      null;

  @override
  Future<bool> weightRecordExists(String clientId, String date) async => false;

  @override
  Future<void> addWeightRecord(WeightRecord record) async {}

  @override
  Future<void> updateWeightRecord(WeightRecord record) async {}

  @override
  Future<void> replaceWeightRecord(WeightRecord record) async {}
}

class _EmptyQueueStore extends Fake implements WeightQueueStore {
  @override
  Future<List<QueuedWeightRecord>> read(String uid) async => [];
}

ProviderContainer _container(WeightRepository repository) => ProviderContainer(
  overrides: [
    weightRepositoryProvider.overrideWithValue(repository),
    weightQueueStoreProvider.overrideWithValue(_EmptyQueueStore()),
    clientWeightHistoryProvider.overrideWith((ref, uid) async => []),
  ],
);

void main() {
  group('weightHistoryProvider', () {
    test("Given no weight records, when weight history loads, then it returns an empty list", () async {
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => <WeightRecord>[];
      final container = _container(repository);
      addTearDown(container.dispose);

      final result = await container.read(
        weightHistoryProvider('client-1').future,
      );
      expect(result, isEmpty);
    });

    test("Given Firestore weight records, when weight history loads, then records are sorted newest first", () async {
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
      final container = _container(repository);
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

    test("Given a replaced weight, when weight history loads, then the replaced weight appears with its audit info", () async {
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
      final container = _container(repository);
      addTearDown(container.dispose);

      final result = await container.read(
        weightHistoryProvider('client-1').future,
      );
      expect(result, hasLength(1));
      expect(result[0].weightKg, 72.0);
      expect(result[0].previousWeightKg, 70.0);
      expect(result[0].replacedAt, replacedAt);
    });

    test("Given no weight records, when latestWeightProvider runs, then it returns null", () async {
      final repository = _MockWeightRepository();
      repository.getWeightHistoryImpl = (_) async => <WeightRecord>[];
      final container = _container(repository);
      addTearDown(container.dispose);

      final result = await container.read(
        latestWeightProvider('client-1').future,
      );
      expect(result, isNull);
    });

    test("Given weight records, when latestWeightProvider runs, then it returns the latest weight", () async {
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
      final container = _container(repository);
      addTearDown(container.dispose);

      final result = await container.read(
        latestWeightProvider('client-1').future,
      );
      expect(result, 70.5);
    });
  });

  group('one current weight from every source', () {
    MeasurementEntry intake(String at, double? kg, {double? height}) =>
        MeasurementEntry(
          recordedAt: DateTime.parse(at),
          weightKg: kg,
          heightCm: height,
        );
    const setup = ClientOnboardingProgress(
      status: ClientOnboardingStatus.completed,
      heightCm: 160,
      weightKg: 64,
    );

    /// [submitted] and [progress] are lists or values, or an error to throw.
    ProviderContainer open({
      Object submitted = const <MeasurementEntry>[],
      MemoryWeightRepository? recorded,
      List<WeightRecord> queued = const [],
      Object progress = setup,
      MemoryWeightQueueStore? queue,
      void Function()? onIntakeRead,
    }) {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          weightRepositoryProvider.overrideWithValue(
            recorded ?? MemoryWeightRepository(),
          ),
          weightQueueStoreProvider.overrideWithValue(
            queue ?? MemoryWeightQueueStore(queued),
          ),
          clientMeasurementHistoryProvider.overrideWith((ref, uid) async {
            onIntakeRead?.call();
            if (submitted is List<MeasurementEntry>) return submitted;
            throw submitted;
          }),
          clientOnboardingProgressProvider.overrideWith((ref, uid) async {
            if (progress is ClientOnboardingProgress) return progress;
            throw progress;
          }),
          ownClientProfileProvider.overrideWith(
            (ref, uid) async => throw StateError('No profile'),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<ClientHealthSnapshot> snapshot(ProviderContainer container) {
      container.listen(clientHealthSnapshotProvider('client-1'), (_, _) {});
      return container.read(clientHealthSnapshotProvider('client-1').future);
    }

    Future<List<(String, double, bool)>> days(
      ProviderContainer container,
    ) async => [
      for (final entry in await container.read(
        weightHistoryProvider('client-1').future,
      ))
        (entry.measurementDate, entry.weightKg, entry.isPending),
    ];

    test('Given weights from every source, when the current one is chosen, then the newest day wins and BMI uses it', () async {
      var intakeReads = 0;
      final result = await snapshot(
        open(
          submitted: [intake('2026-12-10T04:00:00Z', 70, height: 170)],
          recorded: MemoryWeightRepository([
            weightRecord('2026-12-08', 75),
            weightRecord('2026-12-15', 68),
          ]),
          onIntakeRead: () => intakeReads++,
        ),
      );
      expect((result.weightKg, result.heightCm), (68, 170));
      expect(result.bmi!.bmi, 23.5);
      expect((result.weightPending, result.mayBeOutdated), (false, false));
      // The intake is an audited read: both providers share one request.
      expect(intakeReads, 1);

      final newerIntake = await snapshot(
        open(
          submitted: [intake('2026-12-16T04:00:00Z', 66, height: 170)],
          recorded: MemoryWeightRepository([weightRecord('2026-12-15', 68)]),
          queued: [weightRecord('2026-12-14', 69)],
        ),
      );
      expect((newerIntake.weightKg, newerIntake.weightPending), (66, false));
    });

    test('Given several weights on one day, when history loads, then each day has one entry: recorded or newer queued, then the last intake', () async {
      final container = open(
        submitted: [
          // 23:50 on 14 December and 00:10 on 15 December in Nepal.
          intake('2026-12-14T18:05:00Z', 71),
          intake('2026-12-14T18:25:00Z', 72),
          intake('2026-12-15T05:00:00Z', 73),
          intake('2026-12-16T05:00:00Z', 74),
        ],
        recorded: MemoryWeightRepository([weightRecord('2026-12-16', 68)]),
        queued: [weightRecord('2026-12-14', 69)],
      );
      expect(await days(container), [
        ('2026-12-16', 68.0, false),
        ('2026-12-15', 73.0, false),
        ('2026-12-14', 69.0, true),
      ]);
    });

    test('Given a queued and a server weight for one day, when they are compared, then the one entered later wins', () async {
      final early = DateTime.utc(2026, 12, 15, 4);
      final late = DateTime.utc(2026, 12, 15, 9);
      Future<List<(String, double, bool)>> withTimes(
        DateTime server,
        DateTime phone,
      ) => days(
        open(
          recorded: MemoryWeightRepository([
            weightRecord('2026-12-15', 70, savedAt: server),
          ]),
          queued: [weightRecord('2026-12-15', 69, savedAt: phone)],
        ),
      );
      expect(await withTimes(early, late), [('2026-12-15', 69.0, true)]);
      expect(await withTimes(late, early), [('2026-12-15', 70.0, false)]);
      expect(await withTimes(late, late), [('2026-12-15', 70.0, false)]);
    });

    test('Given a queued weight, when it is synchronized, then the queue is empty, the day has one entry and nothing is pending', () async {
      for (final (serverTime, expected) in [
        (null, 69.0),
        (DateTime.utc(2026, 12, 15, 4), 69.0),
        // The server has a newer weight, so it is kept.
        (DateTime.utc(2026, 12, 15, 20), 70.0),
      ]) {
        final queue = MemoryWeightQueueStore([
          weightRecord(
            '2026-12-15',
            69,
            savedAt: DateTime.utc(2026, 12, 15, 9),
          ),
        ]);
        final repository = MemoryWeightRepository();
        final container = open(recorded: repository, queue: queue);
        final controller = weightQueueControllerProvider('client-1');
        container.listen(controller, (_, _) {});
        await container.read(controller.future);
        expect((await snapshot(container)).weightPending, isTrue);
        // Another phone saves this day after the weights were loaded here.
        if (serverTime != null) {
          await repository.addWeightRecord(
            weightRecord('2026-12-15', 70, savedAt: serverTime),
          );
        }
        await container.read(controller.notifier).flush();
        expect(queue.entries, isEmpty);
        expect(repository.records, hasLength(1));
        final result = await snapshot(container);
        expect((result.weightKg, result.weightPending), (expected, false));
        expect(await days(container), [('2026-12-15', expected, false)]);
      }
    });

    test('Given invalid or future weights, when the current one is chosen, then they do not count', () {
      final entries = [
        for (final (date, kg) in [
          ('2026-12-13', 0.0),
          ('2026-12-14', 501.0),
          ('2026-12-12', 67.0),
          ('2026-12-16', 90.0),
          ('2026-12-11', 80.0),
          ('2026-12-15', double.nan),
        ])
          WeightHistoryEntry.fromRecord(weightRecord(date, kg)),
      ];
      // 23:55 on 15 December in Nepal, then ten minutes later.
      final before = DateTime.utc(2026, 12, 15, 18, 10);
      expect(latestWeightEntry(entries, now: before)!.weightKg, 67);
      expect(
        latestWeightEntry(
          entries,
          now: before.add(const Duration(minutes: 10)),
        )!.weightKg,
        90,
      );
      expect(latestWeightEntry(const [], now: before), isNull);
    });

    test('Given only setup measurements, when BMI is calculated, then setup is used until a weight is recorded', () async {
      final repository = MemoryWeightRepository();
      final container = open(recorded: repository);
      final before = await snapshot(container);
      expect(
        (before.heightCm, before.weightKg, before.bmi!.bmi),
        (160.0, 64.0, 25.0),
      );
      expect(before.mayBeOutdated, isFalse);

      await repository.addWeightRecord(weightRecord('2026-12-15', 60));
      container.invalidate(weightHistoryProvider('client-1'));
      final after = await snapshot(container);
      expect(
        (after.heightCm, after.weightKg, after.bmi!.bmi),
        (160.0, 60.0, 23.4),
      );

      final nothing = await snapshot(
        open(
          progress: const ClientOnboardingProgress(
            status: ClientOnboardingStatus.completed,
          ),
        ),
      );
      expect(
        (nothing.weightKg, nothing.bmi, nothing.mayBeOutdated),
        (null, null, false),
      );
    });

    test('Given a source that fails, when the snapshot loads, then the best known values are marked and a total failure is an error', () async {
      final failure = StateError('offline');
      final submitted = [intake('2026-12-10T04:00:00Z', 70, height: 170)];
      final noRecords = await snapshot(
        open(
          submitted: submitted,
          recorded: MemoryWeightRepository()..error = failure,
        ),
      );
      expect((noRecords.weightKg, noRecords.mayBeOutdated), (70, true));
      final noIntake = await snapshot(
        open(
          submitted: failure,
          recorded: MemoryWeightRepository([weightRecord('2026-12-15', 68)]),
        ),
      );
      expect((noIntake.weightKg, noIntake.mayBeOutdated), (68, true));
      // Setup is not needed here, so losing it changes nothing.
      final noSetup = await snapshot(
        open(submitted: submitted, progress: failure),
      );
      expect((noSetup.weightKg, noSetup.mayBeOutdated), (70, false));
      final onlySetupFailed = await snapshot(open(progress: failure));
      expect(
        (onlySetupFailed.weightKg, onlySetupFailed.mayBeOutdated),
        (null, true),
      );
      await expectLater(
        snapshot(open(submitted: failure, progress: failure)),
        throwsA(anything),
      );
    });
  });
}
