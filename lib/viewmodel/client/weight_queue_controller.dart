import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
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

/// How long one server request may take before it counts as a failed attempt.
const weightSyncTimeout = Duration(seconds: 30);

/// Whether [error] only means the server could not be reached. The weight is
/// then kept on this device and sent later.
bool isWeightConnectionFailure(Object error) =>
    error is TimeoutException ||
    error is FirebaseException &&
        const {
          'network-request-failed',
          'unavailable',
          'deadline-exceeded',
        }.contains(error.code);

/// Whether sending can simply be tried again: no connection, an expired
/// sign-in or a busy server. Anything else means this weight was refused.
bool _isTemporaryFailure(Object error) =>
    isWeightConnectionFailure(error) ||
    error is FirebaseException &&
        (error.plugin == 'firebase_auth' ||
            const {
              'unauthenticated',
              'aborted',
              'cancelled',
              'resource-exhausted',
              'internal',
              'unknown',
            }.contains(error.code));

/// Controller for the offline weight record queue.
///
/// Manages locally queued weight records and synchronizes them to Firestore
/// when the connection returns. An entry leaves the queue only after the
/// server saved it or already had a newer weight for that day.
final weightQueueControllerProvider = AsyncNotifierProvider.autoDispose
    .family<WeightQueueController, WeightQueueState, String>(
      WeightQueueController.new,
      retry: (_, _) => null,
    );

class WeightQueueController extends AsyncNotifier<WeightQueueState> {
  WeightQueueController(this._uid);

  final String _uid;
  final _sending = <String>{};
  final _refusedAt = <String, DateTime>{};
  Future<void>? _flush;

  WeightQueueStore get _store => ref.read(weightQueueStoreProvider);

  @override
  Future<WeightQueueState> build() async =>
      (entries: await _store.read(_uid), sending: const <String>{});

  /// Queues a weight record for local storage and synchronization.
  ///
  /// If a record for the same date is already queued, it is replaced. The
  /// record is persisted immediately so it survives app restarts.
  Future<void> queue(WeightRecord record) async {
    final queued = QueuedWeightRecord(
      record: record.copyWith(syncStatus: WeightRecordSyncStatus.pending),
      queuedAt: DateTime.now().toUtc(),
    );
    await _change(
      (entries) => [
        for (final entry in entries)
          if (entry.record.measurementDate != record.measurementDate) entry,
        queued,
      ],
    );
    // Attempt immediate sync if online.
    if (ref.mounted &&
        ref.read(connectionStatusProvider) == ConnectionStatus.online) {
      unawaited(flush());
    }
  }

  /// Synchronizes all pending weight records to Firestore.
  ///
  /// Safe to call repeatedly: calls made while one is running share it. Never
  /// throws; a weight that could not be sent stays in the queue.
  Future<void> flush() =>
      _flush ??= _sendAll().whenComplete(() => _flush = null);

  Future<void> _sendAll() async {
    for (final QueuedWeightRecord(:record)
        in state.value?.entries ?? const <QueuedWeightRecord>[]) {
      if (!ref.mounted) return;
      final date = record.measurementDate;
      try {
        // Read again: the client may have changed this day in the meantime.
        final entry = (await _store.read(_uid))
            .where((entry) => entry.record.measurementDate == date)
            .firstOrNull;
        if (entry == null || !ref.mounted || !_isDue(entry)) continue;
        _sending.add(date);
        _publish(state.requireValue.entries);
        await _sync(entry);
      } catch (error) {
        // The other weights would fail in the same way: wait for the next try.
        if (_isTemporaryFailure(error)) return;
        await _keepRefused(date, error);
      } finally {
        _sending.remove(date);
        if (ref.mounted) _publish(state.requireValue.entries);
      }
    }
  }

  /// A refused weight is tried again after 1, 5 and then every 30 minutes, and
  /// whenever the app starts.
  bool _isDue(QueuedWeightRecord entry) {
    final refusedAt = _refusedAt[entry.record.measurementDate];
    if (entry.lastError == null || refusedAt == null) return true;
    const delays = [
      Duration(minutes: 1),
      Duration(minutes: 5),
      Duration(minutes: 30),
    ];
    final delay = delays[(entry.retryCount - 1).clamp(0, delays.length - 1)];
    return !DateTime.now().isBefore(refusedAt.add(delay));
  }

  Future<void> _keepRefused(String date, Object error) async {
    _refusedAt[date] = DateTime.now();
    try {
      await _change(
        (entries) => [
          for (final entry in entries)
            if (entry.record.measurementDate == date)
              entry.copyWith(
                retryCount: entry.retryCount + 1,
                lastError: error is FirebaseException ? error.code : 'failed',
              )
            else
              entry,
        ],
      );
    } on WeightQueueFailure {
      // The entry itself is still stored.
    }
    if (ref.mounted) ref.invalidate(weightHistoryProvider(_uid));
  }

  Future<void> _sync(QueuedWeightRecord entry) async {
    final record = entry.record.copyWith(
      syncStatus: WeightRecordSyncStatus.synced,
    );
    final repository = ref.read(weightRepositoryProvider);

    // Check whether the server already has a record for this date.
    final existing = await repository
        .getWeightForDate(record.clientId, record.measurementDate)
        .timeout(weightSyncTimeout);
    if (!ref.mounted) return;

    // Do not overwrite newer server data. An equal time is this same weight,
    // saved by an attempt whose answer was lost.
    final send =
        existing == null || record.updatedAt.isAfter(existing.updatedAt);
    if (existing == null) {
      await repository.addWeightRecord(record).timeout(weightSyncTimeout);
    } else if (send) {
      await repository
          .replaceWeightRecord(record.copyWith(createdAt: existing.createdAt))
          .timeout(weightSyncTimeout);
    }

    // A replacement and its acknowledgement can share one clock tick.
    // Keep an in-flight correction strictly newer than the completed write.
    final completedAt = DateTime.now().toUtc();
    final correctionTime =
        (completedAt.isAfter(record.updatedAt) ? completedAt : record.updatedAt)
            .add(const Duration(microseconds: 1));
    await _change(
      (entries) => [
        for (final item in entries)
          if (item.record.measurementDate != record.measurementDate)
            item
          else if (item.record.updatedAt != record.updatedAt ||
              item.record.weightKg != record.weightKg)
            send && item.record.updatedAt.isBefore(correctionTime)
                ? item.copyWith(
                    record: item.record.copyWith(updatedAt: correctionTime),
                  )
                : item,
      ],
    );
    if (!ref.mounted) return;
    _refusedAt.remove(record.measurementDate);
    ref.invalidate(weightHistoryProvider(_uid));
  }

  /// Retries a specific failed queue entry.
  Future<void> retry(String date) async {
    final entries = state.value?.entries ?? const [];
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
    await future;
    if (!ref.mounted) return;
    final entries = await _store.update(_uid, update);
    if (ref.mounted) _publish(entries);
  }

  void _publish(List<QueuedWeightRecord> entries) => state = AsyncData((
    entries: entries,
    sending: Set.unmodifiable(_sending),
  ));
}

/// Sends queued weights while it is watched, which `FitNepApp` does for a
/// signed-in client: when the app starts or is resumed, when the server can be
/// reached again, and every 30 seconds while a weight is waiting.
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
    unawaited(ref.read(queue.notifier).flush());
  }

  void stopTimer() {
    timer?.cancel();
    timer = null;
  }

  void updateTimer(AsyncValue<WeightQueueState> value) {
    if (active && value.value?.entries.isNotEmpty == true) {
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
