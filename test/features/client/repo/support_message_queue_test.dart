import 'package:fitnep/model/support_chat/queued_support_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/repo/support_chat/support_message_queue_store.dart';
import 'package:fitnep/viewmodel/support_chat/support_message_queue_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/support_chat_server.dart';

const _client = 'asha';
const _first = 'support-message-00001';
const _second = 'support-message-00002';
final _provider = supportMessageQueueControllerProvider(_client);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'restores a queued message with its original ID and reply target',
    () async {
      final server = _server();
      final queue = _container(server).read(_provider.notifier);
      await queue.queue(
        requestId: _first,
        text: 'Hello offline',
        replyToMessageId: 'original',
      );
      expect(server.sent, isEmpty);
      final restarted = await _container(server).read(_provider.future);
      final entry = restarted.entries.single;
      expect(entry.id, _first);
      expect(entry.text, 'Hello offline');
      expect(entry.replyToMessageId, 'original');
      expect(entry.state, SupportMessageDeliveryState.sending);
    },
  );

  test('a restored legacy queue now sends to the same API as staff', () async {
    final server = _server();
    await SupportMessageQueueStore().update(
      _client,
      (_) => [
        QueuedSupportMessage(
          id: _first,
          conversationId: 'old-random-firestore-id',
          senderId: _client,
          senderRole: 'client',
          senderName: 'Asha',
          createdAt: DateTime(2026),
          text: 'Queued before the upgrade',
          state: SupportMessageDeliveryState.sending,
        ),
      ],
    );
    final container = _container(server);
    await container.read(_provider.notifier).flush();
    expect(server.requests.single.path, 'support-chat/asha/messages');
    expect(server.sent.single['request_id'], _first);
    expect(
      container.read(_provider).requireValue.confirmed?.text,
      'Queued before the upgrade',
    );
    expect(await SupportMessageQueueStore().read(_client), isEmpty);
  });

  test(
    'lost confirmation reuses the same request ID and stores one message',
    () async {
      final server = _server()..loseNextSendResponse = true;
      final queue = _container(server).read(_provider.notifier);
      await queue.queue(requestId: _first, text: 'Retry me');
      await queue.flush();
      final waiting = (await SupportMessageQueueStore().read(_client)).single;
      expect(waiting.id, _first);
      expect(waiting.state, SupportMessageDeliveryState.sending);
      await Future.wait([queue.send(_first), queue.send(_first)]);
      expect(server.sent.map((item) => item['request_id']), [_first, _first]);
      expect(server.pages[null]!.$1, hasLength(1));
      expect(await SupportMessageQueueStore().read(_client), isEmpty);
    },
  );

  test('a denied send stays in the outbox until an explicit retry', () async {
    final server = _server()
      ..sendStatus = 403
      ..sendCode = 'support-chat-sharing-required';
    final queue = _container(server).read(_provider.notifier);
    await queue.queue(requestId: _first, text: 'First');
    await queue.flush();
    final blocked = (await SupportMessageQueueStore().read(_client)).single;
    expect(blocked.state, SupportMessageDeliveryState.failed);
    await queue.flush();
    expect(server.sent, hasLength(1));
    server.sendStatus = 201;
    await queue.send(_first);
    expect(server.sent.map((item) => item['request_id']), [_first, _first]);
    expect(await SupportMessageQueueStore().read(_client), isEmpty);
  });

  test(
    'repeated taps keep one entry and independent drafts keep their IDs',
    () async {
      final server = _server();
      final queue = _container(server).read(_provider.notifier);
      await Future.wait([
        queue.queue(requestId: _first, text: 'First'),
        queue.queue(requestId: _first, text: 'First'),
        queue.queue(requestId: _second, text: 'Second'),
      ]);
      await queue.flush();
      expect(server.sent.map((item) => item['request_id']), [_first, _second]);
      expect(await SupportMessageQueueStore().read(_client), isEmpty);
    },
  );
}

FakeSupportChatServer _server() =>
    FakeSupportChatServer(senderId: _client, senderRole: 'client');

ProviderContainer _container(FakeSupportChatServer server) {
  final container = ProviderContainer(
    overrides: [
      supportChatRepositoryProvider.overrideWithValue(server.repository),
    ],
  );
  addTearDown(container.dispose);
  container.listen(_provider, (_, _) {});
  return container;
}
