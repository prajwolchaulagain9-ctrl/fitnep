import 'package:fitnep/client/models/client_health_measurements.dart';
import 'package:fitnep/client/models/weight_record.dart';
import 'package:fitnep/onboarding/client_onboarding_status.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/providers/client_dashboard_providers.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/client/providers/weight_history.dart';
import 'package:fitnep/onboarding/client_onboarding_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/weight_sources.dart';

void main() {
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

    // Home shows one weight although intakes, saved records and waiting entries
    // can differ. The newest day decides, not the source.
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
  });
}
