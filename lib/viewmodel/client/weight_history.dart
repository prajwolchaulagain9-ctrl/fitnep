import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_health_measurements.dart';
import '../../model/client/weight_history_entry.dart';
import '../../model/client/weight_progress.dart' show maxWeightKg, minWeightKg;
import '../../model/client/weight_record.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/client/weight_queue_store.dart';
import '../../repo/client/weight_repository.dart';
import '../onboarding/client_onboarding_providers.dart';
import 'client_dashboard_providers.dart';

/// Combined weight history provider.
///
/// Merges weight records from three sources:
/// 1. Submitted health intake versions (via [clientWeightHistoryProvider])
/// 2. Client-entered records stored in Firestore (via [WeightRepository])
/// 3. Locally queued records awaiting synchronization (via [WeightQueueStore])
///
/// There is one entry for each Nepal calendar day. A recorded weight takes
/// precedence over the intake. A queued weight replaces the recorded one only
/// when it was entered later, the same rule the queue uses when it syncs.
final weightHistoryProvider =
    FutureProvider.family<List<WeightHistoryEntry>, String>((ref, uid) async {
      final repository = ref.watch(weightRepositoryProvider);
      final queue = ref.watch(weightQueueStoreProvider);
      final (intake, firestoreRecords, queuedRecords) = await (
        AsyncValue.guard(
          () => ref.watch(clientWeightHistoryProvider(uid).future),
        ),
        repository.getWeightHistory(uid),
        queue.read(uid),
      ).wait;
      final intakeEntries = intake.value ?? const <WeightEntry>[];

      final byDate = <String, WeightHistoryEntry>{};
      for (final weight in intakeEntries) {
        final entry = WeightHistoryEntry.fromIntakeEntry(weight, clientId: uid);
        final current = byDate[entry.measurementDate];
        if (current == null || !entry.recordedAt.isBefore(current.recordedAt)) {
          byDate[entry.measurementDate] = entry;
        }
      }
      final recordedAt = <String, DateTime>{};
      for (final record in firestoreRecords) {
        byDate[record.measurementDate] = WeightHistoryEntry.fromRecord(record);
        recordedAt[record.measurementDate] = record.updatedAt;
      }
      for (final queued in queuedRecords) {
        final date = queued.record.measurementDate;
        final onServer = recordedAt[date];
        if (onServer == null || queued.record.updatedAt.isAfter(onServer)) {
          // Marked as pending until it is synchronized.
          byDate[date] = WeightHistoryEntry.fromRecord(
            queued.record.copyWith(syncStatus: WeightRecordSyncStatus.pending),
            lastError: queued.lastError,
          );
        }
      }
      final merged = byDate.values.toList();

      // Sort newest first.
      merged.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));

      return merged;
    }, retry: (_, _) => null);

/// The client's current weight: the newest valid entry of [history]. Weights
/// outside the accepted range or dated after today in Nepal do not count.
WeightHistoryEntry? latestWeightEntry(
  Iterable<WeightHistoryEntry> history, {
  required DateTime now,
}) {
  final today = weightRecordDateId(now);
  WeightHistoryEntry? latest;
  for (final entry in history) {
    final weight = entry.weightKg;
    if (weight.isFinite &&
        weight >= minWeightKg &&
        weight <= maxWeightKg &&
        entry.measurementDate.compareTo(today) <= 0 &&
        (latest == null ||
            entry.measurementDate.compareTo(latest.measurementDate) > 0)) {
      latest = entry;
    }
  }
  return latest;
}

/// The weights a chart draws: the [merged] history or, when it could not be
/// read, only the [submitted] ones, the same fallback as the current weight.
List<WeightEntry> chartWeights({
  required AsyncValue<List<WeightHistoryEntry>> merged,
  required AsyncValue<List<MeasurementEntry>> submitted,
}) => merged.hasError
    ? [
        if (!submitted.hasError)
          for (final entry in submitted.value ?? const <MeasurementEntry>[])
            if (entry.weightKg case final weight?)
              WeightEntry(weightKg: weight, recordedAt: entry.recordedAt),
      ]
    : [
        for (final entry in merged.value ?? const <WeightHistoryEntry>[])
          WeightEntry(weightKg: entry.weightKg, recordedAt: entry.recordedAt),
      ];

/// Returns the latest weight entry, or null when no history exists.
final latestWeightProvider = FutureProvider.autoDispose.family<double?, String>(
  (ref, uid) async => latestWeightEntry(
    await ref.watch(weightHistoryProvider(uid).future),
    now: DateTime.now(),
  )?.weightKg,
  retry: (_, _) => null,
);

/// Height, weight and age for the client's current BMI, on Home and Progress.
///
/// The weight is the newest one from [weightHistoryProvider], so a weight
/// saved with Record weight counts at once. Setup measurements are used only
/// when nothing newer exists. When a source cannot be read, the best known
/// values are returned and marked with `mayBeOutdated`.
final clientHealthSnapshotProvider = FutureProvider.autoDispose
    .family<ClientHealthSnapshot, String>((ref, uid) async {
      final (history, weights, setup, profile) = await (
        AsyncValue.guard(
          () => ref.watch(clientMeasurementHistoryProvider(uid).future),
        ),
        AsyncValue.guard(() => ref.watch(weightHistoryProvider(uid).future)),
        AsyncValue.guard(
          () => ref.watch(clientOnboardingProgressProvider(uid).future),
        ),
        AsyncValue.guard(() => ref.watch(ownClientProfileProvider(uid).future)),
      ).wait;
      final now = DateTime.now();
      final latest = latestWeightEntry(weights.value ?? const [], now: now);
      final measurements = history.value ?? const <MeasurementEntry>[];
      final needsSetup =
          !measurements.any((entry) => entry.heightCm != null) ||
          (latest == null &&
              !measurements.any((entry) => entry.weightKg != null));
      final birthDate = profile.value?.fields.birthDate;
      return ClientHealthSnapshot.fromSaved(
        history: measurements,
        setup: history.hasError && latest == null
            ? setup.requireValue
            : setup.value,
        age: birthDate == null
            ? null
            : ageFromBirthDate(birthDate, nepalWallClock(now)),
        latestWeightKg: latest?.weightKg,
        weightPending: latest?.isPending ?? false,
        mayBeOutdated:
            history.hasError ||
            weights.hasError ||
            (needsSetup && setup.hasError),
      );
    }, retry: (_, _) => null);
