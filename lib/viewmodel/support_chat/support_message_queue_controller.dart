import 'dart:async';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/queued_support_message.dart';
import '../../repo/support_chat/support_chat_firestore_repository.dart';
import '../../repo/support_chat/support_message_queue_store.dart';
import '../shared/connection_status.dart';

/// The locally queued outgoing support messages for one account, grouped by
/// their delivery state.
typedef SupportQueueState = ({
  List<QueuedSupportMessage> entries,
  Set<String> sending,
});

/// A client-assigned message ID that is reused on every transmission retry,
/// so the server stores the same message at most once.
String newSupportMessageId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 31)}';

final supportMessageQueueControllerProvider = AsyncNotifierProvider.autoDispose
    .family<SupportMessageQueueController, SupportQueueState, String>(
      SupportMessageQueueController.new,
      retry: (_, _) => null,
    );

/// Sends and retries the account's queued support messages.
///
/// Every queued message keeps a single client-assigned [id] and
/// [createdAt] for its whole lifetime. Retries reuse that ID, so the server's
/// idempotent write never stores the same message twice.
class SupportMessageQueueController extends AsyncNotifier<SupportQueueState> {
  SupportMessageQueueController(this._uid);

  final String _uid;
  final _sending = <String, Future<void>>{};
  bool _flushing = false;

  SupportMessageQueueStore get _store => ref.read(supportMessageQueueStoreProvider);

  SupportChatFirestoreRepository get _repo =>
      ref.read(supportChatFirestoreRepositoryProvider);

  @override
  Future<SupportQueueState> build() async =>
      (entries: await _store.read(_uid), sending: const <String>{});

  /// Queues [text] in [conversationId] and tries to send it at once.
  ///
  /// The message is saved locally before transmission, so it survives a
  /// restart and is shown in the conversation immediately with a Sending
  /// indicator.
  Future<QueuedSupportMessage> queue({
    required String conversationId,
    required String text,
    String? senderId,
    String? senderRole,
    String? senderName,
  }) async {
    final trimmed = text.trim();

    final entry = QueuedSupportMessage(
      id: newSupportMessageId(),
      conversationId: conversationId,
      senderId: senderId ?? _uid,
      senderRole: senderRole ?? 'client',
      senderName: senderName ?? 'FitNep User',
      createdAt: DateTime.now(),
      text: trimmed,
      state: SupportMessageDeliveryState.sending,
    );

    await _change((entries) => [...entries, entry]);

    // Try to transmit right away when the backend is reachable.
    if (ref.mounted &&
        ref.read(connectionStatusProvider) == ConnectionStatus.online) {
      await send(entry.id);
    }
    return entry;
  }

  /// Sends (or retries) [id], reusing its original message ID so the server
  /// never stores the same message twice.
  Future<void> send(String id) async {
    if (_sending[id] case final existing?) return existing;
    final request = _send(id).whenComplete(() {
      _sending.remove(id);
      if (ref.mounted) {
        if (state.value case final current?) _publish(current.entries);
      }
    });
    _sending[id] = request;
    if (ref.mounted) {
      if (state.value case final current?) _publish(current.entries);
    }
    return request;
  }

  Future<void> _send(String id) async {
    final entry = (await _store.read(_uid))
        .where((item) => item.id == id)
        .firstOrNull;
    if (entry == null || !ref.mounted) return;

    try {
      await _repo.sendMessage(
        conversationId: entry.conversationId,
        text: entry.text,
        messageId: entry.id,
        createdAt: entry.createdAt,
        senderId: entry.senderId,
        senderRole: entry.senderRole,
        senderName: entry.senderName,
      );
      // Confirmed by the server: remove the queue entry. The Firestore stream
      // delivers the same message from now on, so it is never shown twice.
      if (ref.mounted) {
        await _change(
          (entries) => entries.where((item) => item.id != id).toList(),
        );
      }
    } on Object catch (error) {
      if (!ref.mounted) return;
      final message = friendlyError(error, action: 'send your message');
      await _change((entries) => [
        for (final item in entries)
          if (item.id == id)
            item.copyWith(
              state: SupportMessageDeliveryState.failed,
              error: message,
            )
          else
            item
      ]);
      // Keep the failure in the state so the UI can offer a retry.
      _publish((await _store.read(_uid)));
    }
  }

  /// Retries every queued message that is not already being sent. Called when
  /// connectivity returns, on a timer and when the app resumes.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final pending = state.asData?.value.entries.where((entry) {
        return entry.state != SupportMessageDeliveryState.sent &&
            _sending[entry.id] == null;
      }).toList() ?? const [];
      for (final entry in pending) {
        if (!ref.mounted) return;
        try {
          await send(entry.id);
        } catch (_) {
          // The entry already recorded the failure; keep flushing the rest.
        }
      }
    } finally {
      _flushing = false;
      // Drop entries the server has already confirmed; the stream delivers
      // them from now on.
      if (ref.mounted) {
        await _change((entries) => entries
            .where((entry) =>
                entry.state != SupportMessageDeliveryState.sent)
            .toList());
      }
    }
  }

  /// Removes a queued message without sending it. Only safe for messages that
  /// are not currently being transmitted.
  Future<void> remove(String id) async {
    if (_sending.containsKey(id)) return;
    await _change(
      (entries) => entries.where((entry) => entry.id != id).toList(),
    );
  }

  Future<void> _change(
    List<QueuedSupportMessage> Function(List<QueuedSupportMessage>) update,
  ) async {
    await future;
    if (!ref.mounted) return;
    final entries = await _store.update(_uid, update);
    if (ref.mounted) _publish(entries);
  }

  void _publish(List<QueuedSupportMessage> entries) => state = AsyncData((
    entries: entries,
    sending: Set.unmodifiable(_sending.keys),
  ));
}

/// Automatically retries pending support messages when the connection comes
/// back, on a timer while anything is pending, and when the app resumes.
final supportMessageQueueSyncProvider = Provider.autoDispose.family<void, String>(
  (ref, uid) {
    final queue = supportMessageQueueControllerProvider(uid);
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

    void updateTimer(AsyncValue<SupportQueueState> value) {
      final pending =
          value.value?.entries.any((entry) =>
              entry.state != SupportMessageDeliveryState.sent) ==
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
  },
);

/// Turns a queue or transmission failure into a user-facing sentence.
String friendlyError(Object error, {required String action}) {
  final generic = 'FitNep could not $action. Please try again.';
  switch (error) {
    case SupportMessageQueueFailure(:final message):
      return message.isNotEmpty ? message : generic;
    case FirebaseAuthException(code: 'network-request-failed'):
      return 'FitNep could not be reached while trying to $action. '
          'Check your connection and try again.';
    case TimeoutException():
      return 'FitNep took too long to respond while trying to $action. '
          'Please try again.';
    case Exception() || String():
      final text = error.toString();
      return _looksTechnical(text) ? generic : text;
    default:
      return generic;
  }
}

bool _looksTechnical(String text) =>
    text.trim().isEmpty ||
    RegExp(
      r'^(Exception|DioException|DioError|Instance of|Bad state|'
      r'FormatException|TimeoutException|SocketException|HttpException|'
      r'ClientException|PlatformException|FirebaseException|RangeError|'
      r'Invalid argument|Null check|NoSuchMethodError|LateInitializationError|'
      r"type '|\[)",
    ).hasMatch(text.trim());
