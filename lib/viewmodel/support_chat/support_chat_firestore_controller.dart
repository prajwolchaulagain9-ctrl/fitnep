import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/queued_support_message.dart';
import '../../model/support_chat/support_conversation.dart';
import '../../model/support_chat/support_message.dart';
import '../../repo/support_chat/support_chat_firestore_repository.dart';
import '../../repo/shared/firebase_providers.dart';
import 'support_message_queue_controller.dart';

/// A message shown in the conversation thread together with its delivery
/// state. [deliveryState] is null for server-confirmed messages.
typedef SupportChatItem = ({
  SupportMessage message,
  SupportMessageDeliveryState? deliveryState,
});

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

/// Provider for escalated conversations assigned to the given dietitian.
///
/// Returns an empty list when the current user is not a dietitian or has no
/// escalated conversations.
final dietitianEscalatedConversationsProvider =
    StreamProvider.autoDispose.family<List<SupportConversation>, String>(
  (ref, dietitianId) {
    final repo = ref.watch(supportChatFirestoreRepositoryProvider);
    return repo.escalatedConversationsStream(dietitianId);
  },
);

/// Provider for a conversation's messages stream (newest first).
final supportMessagesProvider = StreamProvider.autoDispose
    .family<List<SupportMessage>, String>((ref, conversationId) {
  final repo = ref.watch(supportChatFirestoreRepositoryProvider);
  return repo.messagesStream(conversationId);
});

/// Provider for a single support conversation stream by client ID.
///
/// Used by the client's support chat page to show real-time escalation
/// status updates.
final supportConversationProvider =
    StreamProvider.family<SupportConversation?, String>((ref, clientId) {
  final repo = ref.watch(supportChatFirestoreRepositoryProvider);
  return repo.conversationStream(clientId);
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

/// The messages shown in [conversationId]: server-confirmed messages merged
/// with locally queued ones, deduplicated by id. Locally queued messages keep
/// a delivery state so the UI can show Sending / Sent / Failed. Reading this
/// provider also activates the automatic retry sync for the account.
final supportThreadProvider = Provider.family<List<SupportChatItem>, String>(
  (ref, conversationId) {
    final uid = ref.watch(firebaseAuthProvider).currentUser?.uid ?? '';
    // Keep the retry sync active while this conversation is open.
    ref.watch(supportMessageQueueSyncProvider(uid));
    final server = ref.watch(supportMessagesProvider(conversationId));
    final queue = ref.watch(supportMessageQueueControllerProvider(uid));

    return server.when(
      data: (serverMessages) {
        final serverIds = {for (final message in serverMessages) message.id};
        final queued = queue.value?.entries ?? const [];
        final pending = queued.where((entry) => !serverIds.contains(entry.id));
        final items = <SupportChatItem>[
          for (final message in serverMessages)
            (message: message, deliveryState: null as SupportMessageDeliveryState?),
          for (final entry in pending)
            (message: entry.toMessage(), deliveryState: entry.state),
        ];
        items.sort((a, b) =>
            b.message.createdAt.compareTo(a.message.createdAt));
        return items;
      },
      loading: () {
        // Show locally queued messages at once, even while the stream loads.
        final queued = queue.value?.entries ?? const [];
        return [
          for (final entry in queued)
            (message: entry.toMessage(), deliveryState: entry.state),
        ];
      },
      error: (_, _) {
        // The stream may fail offline; keep the queued messages visible.
        final queued = queue.value?.entries ?? const [];
        return [
          for (final entry in queued)
            (message: entry.toMessage(), deliveryState: entry.state),
        ];
      },
    );
  },
);
