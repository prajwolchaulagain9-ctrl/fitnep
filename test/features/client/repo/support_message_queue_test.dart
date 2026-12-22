import 'dart:async';

import 'package:fitnep/model/support_chat/queued_support_message.dart';
import 'package:fitnep/model/support_chat/support_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_firestore_repository.dart';
import 'package:fitnep/repo/support_chat/support_message_queue_store.dart';
import 'package:fitnep/viewmodel/support_chat/support_message_queue_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _client = 'client-1';
final _provider = supportMessageQueueControllerProvider(_client);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'queues a message offline and restores it after restart with the same '
    'ID, text and original timestamp',
    () async {
      final repo = _FakeRepo();
      repo.alwaysFail = true;
      final container = _container(repo);
      container.read(connectionStatusProvider.notifier).reportFailure();
      addTearDown(container.dispose);

      final queue = container.read(_provider.notifier);
      final entry = await queue.queue(
        conversationId: 'conv-1',
        text: 'Hello offline',
      );

      // Nothing is transmitted while offline.
      expect(repo.sends, isEmpty);

      // Saved locally with a Sending state.
      final stored = (await SupportMessageQueueStore().read(_client)).single;
      expect(stored.id, entry.id);
      expect(stored.text, 'Hello offline');
      expect(stored.createdAt, entry.createdAt);
      expect(stored.state, SupportMessageDeliveryState.sending);

      // Simulate an application restart: a new container over the same storage.
      final restarted = _container(repo);
      addTearDown(restarted.dispose);
      final restored = (await restarted.read(_provider.future)).entries.single;
      expect(restored.id, entry.id);
      expect(restored.text, 'Hello offline');
      expect(restored.createdAt, entry.createdAt);
      expect(restored.state, SupportMessageDeliveryState.sending);
    },
  );

  test(
    'reconnecting flushes the queue once per message, reusing the original ID',
    () async {
      final repo = _FakeRepo();
      final container = _container(repo);
      container.read(connectionStatusProvider.notifier).reportFailure();
      addTearDown(container.dispose);

      final queue = container.read(_provider.notifier);
      final first = await queue.queue(
        conversationId: 'conv-1',
        text: 'First message',
      );
      final second = await queue.queue(
        conversationId: 'conv-1',
        text: 'Second message',
      );
      expect(repo.sends, isEmpty);

      // Back online: both pending messages are flushed.
      container.read(connectionStatusProvider.notifier).reportSuccess();
      await container.read(_provider.notifier).flush();

      expect(repo.sends, hasLength(2));
      expect(repo.sends[0].messageId, first.id);
      expect(repo.sends[1].messageId, second.id);
      expect(repo.sends.every((s) => s.conversationId == 'conv-1'), isTrue);

      expect(await SupportMessageQueueStore().read(_client), isEmpty);
    },
  );

  test(
    'a failed message stays queued and retries with the same ID instead of a '
    'new one',
    () async {
      final repo = _FakeRepo();
      final container = _container(repo);
      container.read(connectionStatusProvider.notifier).reportFailure();
      addTearDown(container.dispose);

      final queue = container.read(_provider.notifier);
      // Queued while offline: saved locally, not transmitted.
      final entry = await queue.queue(
        conversationId: 'conv-1',
        text: 'Retry me',
      );
      expect(repo.sends, isEmpty);
      final saved = (await SupportMessageQueueStore().read(_client)).single;
      expect(saved.id, entry.id);
      expect(saved.state, SupportMessageDeliveryState.sending);

      // Back online, but the server fails: message stays queued as Failed.
      container.read(connectionStatusProvider.notifier).reportSuccess();
      repo.fail();
      await queue.send(entry.id);
      final failed = (await SupportMessageQueueStore().read(_client)).single;
      expect(failed.id, entry.id);
      expect(failed.state, SupportMessageDeliveryState.failed);
      expect(repo.sends, hasLength(1));
      expect(repo.sends.single.messageId, entry.id);

      // Retry reuses the original message ID: never a new one.
      repo.clearFailure();
      repo.sends.clear();
      await queue.send(entry.id);
      expect(repo.sends, hasLength(1));
      expect(repo.sends.single.messageId, entry.id);

      expect(await SupportMessageQueueStore().read(_client), isEmpty);
    },
  );

  test(
    'two different messages keep their own IDs and are never duplicated',
    () async {
      final repo = _FakeRepo();
      final container = _container(repo);
      container.read(connectionStatusProvider.notifier).reportFailure();
      addTearDown(container.dispose);

      final queue = container.read(_provider.notifier);
      final a = await queue.queue(conversationId: 'conv-1', text: 'A');
      final b = await queue.queue(conversationId: 'conv-1', text: 'B');
      expect(a.id, isNot(b.id));
      expect(repo.sends, isEmpty);

      // Back online: both flush once each, with their own IDs.
      container.read(connectionStatusProvider.notifier).reportSuccess();
      await container.read(_provider.notifier).flush();

      expect(repo.sends, hasLength(2));
      expect({repo.sends[0].messageId, repo.sends[1].messageId}, {a.id, b.id});

      expect(await SupportMessageQueueStore().read(_client), isEmpty);
    },
  );
}

ProviderContainer _container(_FakeRepo repo) {
  final container = ProviderContainer(
    overrides: [
      supportChatFirestoreRepositoryProvider.overrideWithValue(repo),
    ],
  );
  container.listen(_provider, (_, _) {});
  return container;
}

class _Send {
  _Send({
    required this.conversationId,
    required this.text,
    this.messageId,
    this.createdAt,
  });

  final String conversationId;
  final String text;
  final String? messageId;
  final DateTime? createdAt;
}

class _FakeRepo extends Fake implements SupportChatFirestoreRepository {
  _FakeRepo();

  final sends = <_Send>[];
  final replies = <Completer<SupportMessage>>[];
  Exception? failure;
  bool alwaysFail = false;

  @override
  Future<SupportMessage> sendMessage({
    required String conversationId,
    required String text,
    String? messageId,
    DateTime? createdAt,
    String? senderId,
    String? senderRole,
    String? senderName,
  }) async {
    sends.add(
      _Send(
        conversationId: conversationId,
        text: text,
        messageId: messageId,
        createdAt: createdAt,
      ),
    );
    if (alwaysFail || failure != null) {
      throw failure ?? Exception('send failed');
    }
    return SupportMessage(
      id: messageId ?? 'server-${sends.length}',
      conversationId: conversationId,
      senderId: senderId ?? _client,
      senderRole: senderRole ?? 'client',
      senderName: senderName ?? 'Asha',
      createdAt: createdAt ?? DateTime.now(),
      text: text,
      readBy: const {},
    );
  }

  void fail([Exception? error]) {
    failure = error ?? Exception('send failed');
  }

  void clearFailure() {
    failure = null;
  }
}
