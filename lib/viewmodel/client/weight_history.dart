import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_health_measurements.dart';
import '../../model/client/weight_history_entry.dart';
import '../../model/client/weight_record.dart';
import '../../repo/client/weight_queue_store.dart';
import '../../repo/client/weight_repository.dart';
import 'client_dashboard_providers.dart';

/// Combined weight history provider.
///
/// Merges weight records from three sources:
/// 1. Submitted health intake versions (via [clientWeightHistoryProvider])
/// 2. Client-entered records stored in Firestore (via [WeightRepository])
/// 3. Locally queued records awaiting synchronization (via [WeightQueueStore])
///
/// When multiple sources have a record for the same Nepal calendar day, the
/// Firestore record takes precedence, then the locally queued record, then
/// the intake record, to avoid duplication.
final weightHistoryProvider = FutureProvider.family
    <List<WeightHistoryEntry>, String>((ref, uid) async {
      // Intake entries from the existing API-backed provider.
      //
      // We read [clientWeightHistoryProvider] directly rather than calling
      // [authorizationRepositoryProvider.all()] ourselves, so that the intake
      // request is shared with [clientHealthSnapshotProvider] and only
      // happens once.
      final intakeAsync = ref.watch(clientWeightHistoryProvider(uid));
      final intakeEntries = intakeAsync.when(
        data: (data) => data,
        error: (_, _) => const <WeightEntry>[],
        loading: () => const <WeightEntry>[],
      );

      // Firestore records from the weight repository.
      final firestoreRecords = await ref
          .read(weightRepositoryProvider)
          .getWeightHistory(uid);

      // Locally queued records awaiting synchronization.
      final queuedRecords = await ref
          .read(weightQueueStoreProvider)
          .read(uid);

      // Index Firestore records by measurement date for dedup lookup.
      final byDate = <String, WeightRecord>{};
      for (final record in firestoreRecords) {
        byDate[record.measurementDate] = record;
      }

      final merged = <WeightHistoryEntry>[];

      // Add all Firestore records first (they take precedence).
      for (final record in firestoreRecords) {
        merged.add(WeightHistoryEntry.fromRecord(record));
      }

      // Add locally queued records only when no Firestore record exists
      // for that day. Queued records are marked as pending sync.
      for (final queued in queuedRecords) {
        if (!byDate.containsKey(queued.record.measurementDate)) {
          merged.add(WeightHistoryEntry.fromRecord(
            queued.record.copyWith(
              syncStatus: WeightRecordSyncStatus.pending,
            ),
            lastError: queued.lastError,
          ));
        }
      }

      // Add intake entries only when no Firestore record exists for that day.
      for (final entry in intakeEntries) {
        final date = weightRecordDateId(entry.recordedAt);
        if (!byDate.containsKey(date)) {
          merged.add(WeightHistoryEntry.fromIntakeEntry(
            entry,
            clientId: uid,
          ));
        }
      }

      // Sort newest first.
      merged.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));

      return merged;
    }, retry: (_, _) => null);

/// Returns the latest weight entry, or null when no history exists.
final latestWeightProvider = FutureProvider.autoDispose
    .family<double?, String>((ref, uid) async {
      final history = await ref.watch(weightHistoryProvider(uid).future);
      if (history.isEmpty) return null;
      return history.first.weightKg;
    }, retry: (_, _) => null);
