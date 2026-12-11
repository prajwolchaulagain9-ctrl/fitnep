import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/meal_photo.dart';
import '../../model/client/queued_meal_photo.dart';
import '../../repo/client/meal_photo_queue_store.dart';
import '../../repo/client/meal_photo_repository.dart';
import '../shared/connection_status.dart';
import 'meal_photo_history_controller.dart';

typedef MealPhotoQueueState = ({
  List<QueuedMealPhoto> entries,
  Set<String> sending,
});

final mealPhotoQueueControllerProvider = AsyncNotifierProvider.autoDispose
    .family<MealPhotoQueueController, MealPhotoQueueState, String>(
      MealPhotoQueueController.new,
      retry: (_, _) => null,
    );

class MealPhotoQueueController extends AsyncNotifier<MealPhotoQueueState> {
  MealPhotoQueueController(this._uid);

  final String _uid;
  final _sending = <String, Future<MealPhoto?>>{};
  bool _flushing = false;

  MealPhotoQueueStore get _store => ref.read(mealPhotoQueueStoreProvider);

  @override
  Future<MealPhotoQueueState> build() async =>
      (entries: await _store.read(_uid), sending: const <String>{});

  Future<MealPhoto?> submit(MealPhotoUpload upload, String mealName) async {
    await _change((entries) {
      final existing = entries
          .where((entry) => entry.upload.id == upload.id)
          .firstOrNull;
      if (existing != null) {
        if (existing.upload.meal == upload.meal &&
            listEquals(existing.upload.bytes, upload.bytes)) {
          if (existing.blockedMessage == null) return entries;
          return [
            for (final item in entries)
              if (item.upload.id == upload.id)
                (
                  upload: item.upload,
                  mealName: item.mealName,
                  blockedMessage: null,
                )
              else
                item,
          ];
        }
        throw const MealPhotoFailure(
          MealPhotoFailureKind.conflict,
          'This upload ID already belongs to another queued photo.',
        );
      }
      if (entries.any((entry) => entry.upload.meal == upload.meal)) {
        throw const MealPhotoFailure(
          MealPhotoFailureKind.conflict,
          'This meal already has a queued photo. Use the upload queue to retry or remove it.',
        );
      }
      if (entries.length >= maxQueuedMealPhotos) {
        throw const MealPhotoFailure(
          MealPhotoFailureKind.invalidRequest,
          'The meal photo queue is full. Send or remove a queued photo first.',
        );
      }
      return [
        ...entries,
        (upload: upload, mealName: mealName, blockedMessage: null),
      ];
    });
    if (!ref.mounted ||
        ref.read(connectionStatusProvider) != ConnectionStatus.online) {
      return null;
    }
    try {
      return await send(upload.id);
    } on MealPhotoFailure catch (failure) {
      if (failure.retryable) return null;
      rethrow;
    }
  }

  Future<void> remove(String id) async {
    if (_sending.containsKey(id)) return;
    await _change(
      (entries) => entries.where((entry) => entry.upload.id != id).toList(),
    );
  }

  Future<MealPhoto?> send(String id, {bool retryBlocked = true}) {
    if (_sending[id] case final existing?) return existing;
    final request = _send(id, retryBlocked: retryBlocked).whenComplete(() {
      _sending.remove(id);
      if (ref.mounted) {
        if (state.value case final current?) _publish(current.entries);
      }
    });
    _sending[id] = request;
    if (state.value case final current?) _publish(current.entries);
    return request;
  }

  Future<MealPhoto?> _send(String id, {required bool retryBlocked}) async {
    final entry = (await _store.read(_uid))
        .where((item) => item.upload.id == id)
        .firstOrNull;
    if (entry == null ||
        !ref.mounted ||
        (!retryBlocked && entry.blockedMessage != null)) {
      return null;
    }
    final MealPhoto photo;
    try {
      photo = await ref
          .read(mealPhotoRepositoryProvider)
          .upload(_uid, entry.upload);
    } on MealPhotoFailure catch (failure) {
      final blockedMessage =
          failure.retryable ||
              failure.kind == MealPhotoFailureKind.sessionExpired
          ? null
          : failure.message;
      if (ref.mounted && blockedMessage != entry.blockedMessage) {
        await _change(
          (entries) => [
            for (final item in entries)
              if (item.upload.id == id)
                (
                  upload: item.upload,
                  mealName: item.mealName,
                  blockedMessage: blockedMessage,
                )
              else
                item,
          ],
        );
      }
      rethrow;
    }
    if (ref.mounted) {
      ref.invalidate(
        mealPhotoHistoryControllerProvider((clientId: _uid, viewerId: _uid)),
      );
      await _change(
        (entries) => entries.where((item) => item.upload.id != id).toList(),
      );
    }
    return photo;
  }

  Future<void> resumeSharingBlocked() async {
    var unblocked = false;
    await _change((entries) {
      unblocked = entries.any((entry) => entry.requiresMealPhotoSharing);
      if (!unblocked) return entries;
      return [
        for (final entry in entries)
          if (entry.requiresMealPhotoSharing)
            (
              upload: entry.upload,
              mealName: entry.mealName,
              blockedMessage: null,
            )
          else
            entry,
      ];
    });
    if (unblocked &&
        ref.mounted &&
        ref.read(connectionStatusProvider) == ConnectionStatus.online) {
      await flush();
    }
  }

  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final pending = state.asData?.value.entries ?? const [];
      for (final entry in pending) {
        if (!ref.mounted) return;
        if (entry.blockedMessage != null) continue;
        try {
          await send(entry.upload.id, retryBlocked: false);
        } on MealPhotoFailure catch (failure) {
          if (failure.retryable ||
              failure.kind == MealPhotoFailureKind.sessionExpired ||
              failure.kind == MealPhotoFailureKind.queueStorage) {
            return;
          }
        } catch (_) {
          return;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> _change(
    List<QueuedMealPhoto> Function(List<QueuedMealPhoto>) update,
  ) async {
    await future;
    if (!ref.mounted) return;
    final entries = await _store.update(_uid, update);
    if (ref.mounted) _publish(entries);
  }

  void _publish(List<QueuedMealPhoto> entries) => state = AsyncData((
    entries: entries,
    sending: Set.unmodifiable(_sending.keys),
  ));
}

final mealPhotoQueueSyncProvider = Provider.autoDispose.family<void, String>((
  ref,
  uid,
) {
  final queue = mealPhotoQueueControllerProvider(uid);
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

  void updateTimer(AsyncValue<MealPhotoQueueState> value) {
    final pending =
        value.value?.entries.any((entry) => entry.blockedMessage == null) ==
        true;
    if (active && pending) {
      timer ??= Timer.periodic(const Duration(seconds: 30), (_) => sync());
    } else {
      stopTimer();
    }
  }

  ref.listen(queue, (previous, next) {
    updateTimer(next);
    if (previous?.hasValue != true && next.hasValue) scheduleMicrotask(sync);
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
