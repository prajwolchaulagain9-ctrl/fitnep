import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../model/support_chat/queued_support_message.dart';
import '../../model/shared/app_config.dart';

const maxQueuedSupportMessages = 50;

final supportMessageQueueStoreProvider = Provider<SupportMessageQueueStore>(
  (ref) => SupportMessageQueueStore(),
);

/// Persists the client's outgoing support message queue on this device, so
/// pending messages survive temporary application restarts.
class SupportMessageQueueStore {
  SupportMessageQueueStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;
  Future<void> _writes = Future.value();

  String _key(String uid) =>
      'fitnep_support_message_queue_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  Future<List<QueuedSupportMessage>> read(String uid) async {
    await _writes;
    return _read(uid);
  }

  Future<List<QueuedSupportMessage>> update(
    String uid,
    List<QueuedSupportMessage> Function(List<QueuedSupportMessage>) change,
  ) {
    final operation = _writes.then((_) async {
      final current = await _read(uid);
      final next = change(current);
      if (identical(next, current)) return current;
      try {
        final key = _key(uid);
        if (next.isEmpty) {
          await _storage.delete(key: key);
        } else {
          await _storage.write(
            key: key,
            value: jsonEncode([for (final entry in next) entry.toJson()]),
          );
        }
      } catch (_) {
        throw _storageFailure;
      }
      return List<QueuedSupportMessage>.unmodifiable(next);
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<List<QueuedSupportMessage>> _read(String uid) async {
    try {
      final value = await _storage.read(key: _key(uid));
      if (value == null) return const [];
      final list = jsonDecode(value) as List;
      return List<QueuedSupportMessage>.unmodifiable(
        list.map(
          (entry) => QueuedSupportMessage.fromJson(
            Map<String, dynamic>.from(entry),
          ),
        ),
      );
    } catch (_) {
      throw _storageFailure;
    }
  }
}

class SupportMessageQueueFailure implements Exception {
  const SupportMessageQueueFailure(this.kind, this.message);

  final SupportMessageQueueFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

enum SupportMessageQueueFailureKind {
  storage,
}

const _storageFailure = SupportMessageQueueFailure(
  SupportMessageQueueFailureKind.storage,
  'Could not save the message queue on this device. Please try again.',
);
