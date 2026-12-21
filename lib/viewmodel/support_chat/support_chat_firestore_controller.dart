import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/support_conversation.dart';
import '../../model/support_chat/support_message.dart';
import '../../repo/support_chat/support_chat_firestore_repository.dart';

/// Provider for the current user's support conversations stream.
final supportConversationsProvider =
    StreamProvider.autoDispose<List<SupportConversation>>((ref) {
  final repo = ref.watch(supportChatFirestoreRepositoryProvider);
  return repo.conversationsStream();
});

/// Provider for unread counts across all conversations of the current user.
final supportUnreadCountsProvider =
    StreamProvider.autoDispose<Map<String, int>>((ref) {
  final repo = ref.watch(supportChatFirestoreRepositoryProvider);
  return repo.unreadCountsStream();
});

/// Provider for a conversation's messages stream (newest first).
final supportMessagesProvider = StreamProvider.autoDispose
    .family<List<SupportMessage>, String>((ref, conversationId) {
  final repo = ref.watch(supportChatFirestoreRepositoryProvider);
  return repo.messagesStream(conversationId);
});

/// Controller for sending messages and marking conversations read.
class SupportChatController extends Notifier<AsyncValue<void>> {
  SupportChatController();

  @override
  AsyncValue<void> build() => const AsyncValue.data(null);

  SupportChatFirestoreRepository get _repo =>
      ref.read(supportChatFirestoreRepositoryProvider);

  /// Send a message in [conversationId].
  Future<void> sendMessage({
    required String conversationId,
    required String text,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _repo.sendMessage(
        conversationId: conversationId,
        text: text,
      );
      state = const AsyncValue.data(null);
    } catch (error, stack) {
      state = AsyncValue.error(error, stack);
      rethrow;
    }
  }

  /// Mark all messages in [conversationId] as read by [participantUid].
  Future<void> markConversationRead({
    required String conversationId,
    required String participantUid,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _repo.markConversationRead(
        conversationId: conversationId,
        participantUid: participantUid,
      );
      state = const AsyncValue.data(null);
    } catch (error, stack) {
      state = AsyncValue.error(error, stack);
    }
  }

  /// Get or create the client's conversation.
  Future<SupportConversation> getOrCreateConversation(
    String clientId,
  ) async {
    return _repo.getOrCreateConversation(clientId);
  }
}

/// Provider for the support chat controller.
final supportChatControllerProvider =
    NotifierProvider<SupportChatController, AsyncValue<void>>(
  SupportChatController.new,
);
