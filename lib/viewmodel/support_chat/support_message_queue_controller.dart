import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/queued_support_message.dart';
import '../../model/support_chat/support_chat_message.dart';
import '../../repo/shared/friendly_error.dart';
import '../../repo/support_chat/support_chat_repository.dart';
import '../../repo/support_chat/support_message_queue_store.dart';
import '../shared/connection_status.dart';

typedef SupportQueueState = ({
  List<QueuedSupportMessage> entries,
  Set<String> sending,
  SupportChatMessage? confirmed,
});

final supportMessageQueueControllerProvider = AsyncNotifierProvider.autoDispose
    .family<SupportMessageQueueController, SupportQueueState, String>(
      SupportMessageQueueController.new,
      retry: (_, _) => null,
    );

/// Retries the client's pending text through the same authorized, idempotent
/// API as an online send. The storage key and request IDs survive upgrades.
class SupportMessageQueueController extends AsyncNotifier<SupportQueueState> {
  SupportMessageQueueController(this._uid);

  final String _uid;
  final _sending = <String, Future<Object?>>{};
  bool _flushing = false;

  SupportMessageQueueStore get _store =>
      ref.read(supportMessageQueueStoreProvider);

  @override
  Future<SupportQueueState> build() async => (
    entries: _forClient(await _store.read(_uid)),
    sending: const <String>{},
    confirmed: null,
  );

  List<QueuedSupportMessage> _forClient(List<QueuedSupportMessage> entries) =>
      entries
          .where(
            (entry) =>
                entry.senderId == _uid &&
                entry.senderRole == 'client' &&
                entry.state != SupportMessageDeliveryState.sent,
          )
          .toList(growable: false);

  Future<void> queue({
    required String requestId,
    required String text,
    String? replyToMessageId,
  }) async {
    await _change((entries) {
      if (entries.any((entry) => entry.id == requestId)) return entries;
      if (_forClient(entries).length >= maxQueuedSupportMessages) {
        throw const SupportMessageQueueFailure(
          SupportMessageQueueFailureKind.storage,
          'The outbox is full. Retry or remove a queued message first.',
        );
      }
      return [
        ...entries,
        QueuedSupportMessage(
          id: requestId,
          conversationId: _uid,
          senderId: _uid,
          senderRole: 'client',
          senderName: 'You',
          createdAt: DateTime.now(),
          text: text,
          replyToMessageId: replyToMessageId,
          state: SupportMessageDeliveryState.sending,
        ),
      ];
    });
  }

  Future<Object?> send(String id) async {
    if (_sending[id] case final active?) return active;
    final keepAlive = ref.keepAlive();
    final request = _submit(id).whenComplete(() {
      _sending.remove(id);
      if (ref.mounted) {
        if (state.value case final current?) _publish(current.entries);
      }
      keepAlive.close();
    });
    _sending[id] = request;
    if (state.value case final current?) _publish(current.entries);
    return request;
  }

  Future<Object?> _submit(String id) async {
    final entries = _forClient(await _store.read(_uid));
    final entry = entries.where((item) => item.id == id).firstOrNull;
    if (entry == null || !ref.mounted) return null;
    final repository = ref.read(supportChatRepositoryProvider);
    SupportChatMessage message;
    try {
      // Old builds saved a random Firestore conversation ID. Each queued
      // client's messages belong to their single API thread, keyed by UID.
      message = await repository.send(
        _uid,
        viewerId: _uid,
        text: entry.text,
        requestId: entry.id,
        replyToMessageId: entry.replyToMessageId,
      );
    } catch (error) {
      if (error is SupportChatFailure &&
          error.kind == SupportChatFailureKind.messageRemoved) {
        await _change(
          (entries) => entries.where((item) => item.id != id).toList(),
        );
        return null;
      }
      final waiting = error is SupportChatFailure && error.canQueueOffline;
      await _change(
        (entries) => [
          for (final item in entries)
            if (item.id == id)
              item.copyWith(
                state: waiting
                    ? SupportMessageDeliveryState.sending
                    : SupportMessageDeliveryState.failed,
                error: waiting
                    ? null
                    : friendlyErrorMessage(error, action: 'send this message'),
              )
            else
              item,
        ],
      );
      return error;
    }
    await _change(
      (entries) => entries.where((item) => item.id != id).toList(),
      confirmed: message,
    );
    return null;
  }

  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final pending = (await future).entries.where(
        (entry) => entry.state == SupportMessageDeliveryState.sending,
      );
      for (final entry in pending) {
        if (!ref.mounted) return;
        await send(entry.id);
        if (ref.read(connectionStatusProvider) ==
            ConnectionStatus.unreachable) {
          break;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> remove(String id) async {
    if (_sending.containsKey(id)) return;
    await _change(
      (entries) => entries.where((entry) => entry.id != id).toList(),
    );
  }

  Future<void> _change(
    List<QueuedSupportMessage> Function(List<QueuedSupportMessage>) update, {
    SupportChatMessage? confirmed,
  }) async {
    final entries = await _store.update(_uid, update);
    if (!ref.mounted) return;
    // Let the initial read finish before publishing a mutation.
    await future;
    if (ref.mounted) _publish(entries, confirmed: confirmed);
  }

  void _publish(
    List<QueuedSupportMessage> entries, {
    SupportChatMessage? confirmed,
  }) => state = AsyncData((
    entries: _forClient(entries),
    sending: Set.unmodifiable(_sending.keys),
    confirmed: confirmed ?? state.value?.confirmed,
  ));
}

/// Retry when the client reopens the thread, returns to the app, or reconnects.
final supportMessageQueueSyncProvider = Provider.autoDispose
    .family<void, String>((ref, uid) {
      final queue = supportMessageQueueControllerProvider(uid);
      Timer? timer;
      var active = true;

      Future<void> sync() async {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (!active ||
            !ref.mounted ||
            (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
          return;
        }
        try {
          await ref.read(queue.notifier).flush();
        } catch (_) {
          // The encrypted queue remains intact after a local storage error.
        }
      }

      void stopTimer() {
        timer?.cancel();
        timer = null;
      }

      void updateTimer(AsyncValue<SupportQueueState> value) {
        final pending =
            value.value?.entries.any(
              (entry) => entry.state == SupportMessageDeliveryState.sending,
            ) ??
            false;
        if (active && pending) {
          timer ??= Timer.periodic(
            const Duration(seconds: 30),
            (_) => unawaited(sync()),
          );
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
        scheduleMicrotask(() {
          if (!active || !ref.mounted) return;
          updateTimer(ref.read(queue));
          unawaited(sync());
        });
      });
      ref.onDispose(stopTimer);
      ref.onDispose(lifecycle.dispose);
    });
