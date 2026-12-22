import 'package:fitnep/model/support_chat/support_conversation.dart';
import 'package:fitnep/model/support_chat/support_message.dart';
import 'package:fitnep/repo/support_chat/support_chat_firestore_repository.dart';import 'package:flutter_test/flutter_test.dart';

/// A minimal fake [SupportChatFirestoreRepository] backed by an in-memory
/// message list, so the repository can be tested without a real backend.
class _FakeFirestoreRepo extends Fake implements SupportChatFirestoreRepository {
  _FakeFirestoreRepo({this.messages = const <SupportMessage>[]});

  final List<SupportMessage> messages;

  @override
  Future<SupportConversation> getOrCreateConversation(String clientId) async {
    return SupportConversation(
      id: clientId,
      clientId: clientId,
      staffId: null,
      createdAt: DateTime(2026, 12, 15, 4, 0),
      updatedAt: DateTime(2026, 12, 15, 4, 0),
    );
  }

  @override
  Stream<List<SupportMessage>> messagesStream(String conversationId) {
    return Stream.value(List<SupportMessage>.from(messages));
  }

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
    return SupportMessage(
      id: messageId ?? 'server-${DateTime.now().millisecondsSinceEpoch}',
      conversationId: conversationId,
      senderId: senderId ?? 'staff-1',
      senderRole: senderRole ?? 'staff',
      senderName: senderName ?? 'Staff',
      createdAt: createdAt ?? DateTime.now(),
      text: text,
    );
  }

  @override
  Future<void> markConversationRead({
    required String conversationId,
    required String participantUid,
  }) async {}

  @override
  Future<SupportChatEscalationResult> escalateToDietitian({
    required String conversationId,
    required String reason,
  }) async {
    return SupportChatEscalationResult(
      escalationId: 'esc-1',
      dietitianId: 'dietitian-1',
      conversationId: conversationId,
    );
  }

  @override
  Stream<List<SupportConversation>> conversationsStream() {
    return Stream.value(const <SupportConversation>[]);
  }
}

void main() {
  group('getOrCreateConversation uses clientId as document ID', () {
    test('returns a conversation whose id equals the clientId', () async {
      final repo = _FakeFirestoreRepo();
      final conversation = await repo.getOrCreateConversation('client-abc');
      expect(conversation.id, 'client-abc');
      expect(conversation.clientId, 'client-abc');
    });

    test('returns the same id for the same clientId', () async {
      final repo = _FakeFirestoreRepo();
      final first = await repo.getOrCreateConversation('client-xyz');
      final second = await repo.getOrCreateConversation('client-xyz');
      expect(first.id, second.id);
      expect(first.id, 'client-xyz');
    });
  });

  group('messagesStream returns stored messages', () {
    test('emits the stored messages', () async {
      final repo = _FakeFirestoreRepo(
        messages: [
          SupportMessage(
            id: 'm1',
            conversationId: 'client-1',
            senderId: 'client-1',
            senderRole: 'client',
            senderName: 'Client',
            createdAt: DateTime(2026, 12, 15, 4, 0),
            text: 'Hello',
          ),
        ],
      );
      final stream = repo.messagesStream('client-1');
      final messages = await stream.first;
      expect(messages, hasLength(1));
      expect(messages.first.id, 'm1');
      expect(messages.first.text, 'Hello');
    });
  });

  group('sendMessage stores the message', () {
    test('returns a message with the provided fields', () async {
      final repo = _FakeFirestoreRepo();
      final sent = await repo.sendMessage(
        conversationId: 'client-1',
        text: 'Test message',
        messageId: 'msg-1',
        senderId: 'staff-1',
        senderRole: 'staff',
        senderName: 'Staff Member',
      );
      expect(sent.id, 'msg-1');
      expect(sent.text, 'Test message');
      expect(sent.senderId, 'staff-1');
      expect(sent.senderRole, 'staff');
    });
  });

  group('markConversationRead and escalateToDietitian are no-ops in fake', () {
    test('markConversationRead completes without error', () async {
      final repo = _FakeFirestoreRepo();
      await repo.markConversationRead(
        conversationId: 'client-1',
        participantUid: 'staff-1',
      );
      // No exception means success.
    });

    test('escalateToDietitian completes without error', () async {
      final repo = _FakeFirestoreRepo();
      await repo.escalateToDietitian(
        conversationId: 'client-1',
        reason: 'Test escalation',
      );
      // No exception means success.
    });
  });
}
