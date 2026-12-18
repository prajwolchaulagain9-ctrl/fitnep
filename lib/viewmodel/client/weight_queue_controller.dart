import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/queued_weight_record.dart';
import '../../model/client/weight_record.dart';
import '../../repo/client/weight_queue_store.dart';
import '../../repo/client/weight_repository.dart';
import '../client/weight_history.dart';
import '../shared/connection_status.dart';

/// State of the weight synchronization queue.
typedef WeightQueueState = ({
  List<QueuedWeightRecord> entries,
  Set<String> sending,
});

/// Controller for the offline weight record queue.
///
/// Manages locally queued weight records and synchronizes them to Firestore
/// when the connection returns. Uses a Firestore transaction for atomic
/// replacement to prevent race conditions.
final weightQueueControllerProvider = AsyncNotifierProvider.autoDispose
    .family<WeightQueueController, WeightQueueState, String>(
      WeightQueueController.new,
      retry: (_, _) => null,
    );

class WeightQueueController extends AsyncNotifier<WeightQueueState> {
  WeightQueueController(this._uid);

  final String _uid;
  final _sending = <String, Future<void>>{};
  bool _flushing = false;

  WeightQueueStore get _store => ref.read(weightQueueStoreProvider);

  @override
  Future<WeightQueueState> build() async =>
      (entries: await _store.read(_uid), sending: const <String>{});

  /// Queues a weight record for local storage and synchronization.
  ///
  /// If a record for the same date is already queued, it is replaced. The
  /// record is persisted immediately so it survives app restarts.
  Future<void> queue(WeightRecord record) async {
    await _change((entries) {
      final existingIndex = entries.indexWhere(
        (entry) => entry.record.measurementDate == record.measurementDate,
      );
      if (existingIndex >= 0) {
        return entries.asMap().entries.map((e) {
          if (e.key == existingIndex) {
            return QueuedWeightRecord(
              record: record.copyWith(
                syncStatus: WeightRecordSyncStatus.pending,
              ),
              queuedAt: DateTime.now().toUtc(),
              retryCount: e.value.retryCount,
              lastError: null,
            );
          }
          return e.value;
        }).toList();
      }
      return [
        ...entries,
        QueuedWeightRecord(
          record: record.copyWith(syncStatus: WeightRecordSyncStatus.pending),
          queuedAt: DateTime.now().toUtc(),
        ),
      ];
    });
    // Attempt immediate sync if online.
    if (ref.read(connectionStatusProvider) == ConnectionStatus.online &&
        ref.mounted) {
      // Fire-and-forget; errors are handled inside flush().
      // ignore: unawaited_futures
      flush();
    }
  }

  /// Synchronizes all pending weight records to Firestore.
  ///
  /// Safe to call repeatedly; concurrent flushes are deduplicated. Each
  /// record is written atomically using a Firestore transaction to prevent
  /// duplicates and preserve original creation timestamps.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final pending = state.asData?.value.entries ?? const [];
      for (final entry in pending) {
        if (!ref.mounted) return;
        if (entry.isExhausted) continue;
        final hasError = entry.lastError != null;
        if (hasError && !_shouldRetry(entry)) continue;
        try {
          await _syncEntry(entry);
        } catch (_) {
          // Keep in queue; will retry on next flush.
        }
      }
    } finally {
      _flushing = false;
    }
  }

  bool _shouldRetry(QueuedWeightRecord entry) {
    // Retry after increasing backoff: 1min, 5min, 30min.
    final delays = <Duration>[
      const Duration(minutes: 1),
      const Duration(minutes: 5),
      const Duration(minutes: 30),
    ];
    if (entry.retryCount >= delays.length) return false;
    final nextRetry = entry.queuedAt.add(delays[entry.retryCount]);
    return DateTime.now().toUtc().isAfter(nextRetry);
  }

  Future<void> _syncEntry(QueuedWeightRecord entry) async {
    final id = entry.record.measurementDate;
    if (_sending.containsKey(id)) return;
    final completer = Completer<void>();
    _sending[id] = completer.future;
    try {
      await _doSync(id, entry);
      completer.complete();
    } catch (error) {
      completer.completeError(error);
    } finally {
      _sending.remove(id);
      if (ref.mounted) {
        if (state.value case final current?) {
          _publish(current.entries);
        }
      }
    }
  }

  Future<void> _doSync(String date, QueuedWeightRecord entry) async {
    final record = entry.record.copyWith(
      syncStatus: WeightRecordSyncStatus.synced,
    );
    final repository = ref.read(weightRepositoryProvider);

    // Check whether the server already has a record for this date.
    final existing = await repository.getWeightForDate(
      record.clientId,
      record.measurementDate,
    );

    if (existing != null) {
      // A server record exists. Do not silently overwrite newer server data.
      // If our queued record is newer (by updatedAt), replace it; otherwise
      // the server wins and we remove the queued entry.
      final ourUpdated = record.updatedAt;
      final serverUpdated = existing.updatedAt;
      if (ourUpdated.isAfter(serverUpdated)) {
        await repository.replaceWeightRecord(
          record.copyWith(createdAt: existing.createdAt),
        );
      } else {
        // Server record is newer or equal: keep server, drop our queue entry.
        await _removeEntry(date);
        return;
      }
    } else {
      await repository.addWeightRecord(record);
    }

    // Success: remove from queue and invalidate history.
    await _removeEntry(date);
    ref.invalidate(weightHistoryProvider(record.clientId));
    ref.invalidate(latestWeightProvider(record.clientId));
  }

  Future<void> _removeEntry(String date) async {
    await _change(
      (entries) =>
          entries.where((e) => e.record.measurementDate != date).toList(),
    );
  }

  /// Retries a specific failed queue entry.
  Future<void> retry(String date) async {
    final entries = state.asData?.value.entries ?? const [];
    if (!entries.any((e) => e.record.measurementDate == date)) {
      throw const WeightQueueFailure(
        WeightQueueFailureKind.sync,
        'Queued weight record not found.',
      );
    }
    await _change(
      (list) => [
        for (final e in list)
          if (e.record.measurementDate == date)
            e.copyWith(retryCount: 0, clearLastError: true)
          else
            e,
      ],
    );
    await flush();
  }

  Future<void> _change(
    List<QueuedWeightRecord> Function(List<QueuedWeightRecord>) update,
  ) async {
    if (!ref.mounted) return;
    final entries = await _store.update(_uid, update);
    if (ref.mounted) _publish(entries);
  }

  void _publish(List<QueuedWeightRecord> entries) => state = AsyncData((
    entries: entries,
    sending: Set.unmodifiable(_sending.keys),
  ));
}

/// Weight queue sync provider: auto-syncs when the connection returns and the
/// app is resumed.
final weightQueueSyncProvider = Provider.autoDispose.family<void, String>((
  ref,
  uid,
) {
  final queue = weightQueueControllerProvider(uid);
  Timer? timer;
  var active = true;

  void sync() {
    if (!active ||
        !ref.mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    ref.read(queue.notifier).flush();
  }

  void stopTimer() {
    timer?.cancel();
    timer = null;
  }

  void updateTimer(AsyncValue<WeightQueueState> value) {
    final pending =
        value.value?.entries.any((entry) => entry.lastError == null) == true;
    if (active && pending) {
      timer ??= Timer.periodic(const Duration(seconds: 30), (_) => sync());
    } else {
      stopTimer();
    }
  }

  ref.listen(queue, (previous, next) {
    updateTimer(next);
    if (previous?.hasValue != true && next.hasValue) {
      scheduleMicrotask(sync);
    }
  }, fireImmediately: true);
  ref.listen(connectionStatusProvider, (previous, next) {
    if (next == ConnectionStatus.online && previous != next) {
      scheduleMicrotask(sync);
    }
  });
  final lifecycle = AppLifecycleListener(onResume: sync);
  ref.onCancel(() {
    active = false;
    stopTimer();
  });
  ref.onResume(() {
    active = true;
    updateTimer(ref.read(queue));
    scheduleMicrotask(sync);
  });
  ref.onDispose(stopTimer);
  ref.onDispose(lifecycle.dispose);
});
