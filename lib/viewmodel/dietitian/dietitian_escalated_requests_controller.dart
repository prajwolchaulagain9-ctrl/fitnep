import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/role_permissions.dart';
import '../../model/support_chat/support_chat_escalation_status.dart';
import '../../model/support_chat/support_conversation.dart';
import '../../repo/support_chat/support_chat_firestore_repository.dart';
import '../authorization/account_session.dart';

/// The dietitian's escalated support requests: conversations assigned to
/// this dietitian that have been escalated by staff support.
///
/// Each entry includes the client reference, escalation reason, date,
/// current status and unread indicator.
typedef DietitianEscalatedRequest = ({
  SupportConversation conversation,
  String clientName,
  bool hasUnread,
});

/// Controller for the dietitian's escalated support requests.
///
/// Loads the list of escalated conversations assigned to the signed-in
/// dietitian and provides status updates.
class DietitianEscalatedRequestsController
    extends AsyncNotifier<List<DietitianEscalatedRequest>> {
  String? _dietitianId;

  SupportChatFirestoreRepository get _repo =>
      ref.read(supportChatFirestoreRepositoryProvider);

  @override
  Future<List<DietitianEscalatedRequest>> build() async {
    final account = await ref.watch(accountSessionProvider.future);
    if (account == null || account.role != FitNepRole.dietitian) {
      return const [];
    }
    _dietitianId = account.id;

    final conversations = await _repo.escalatedConversationsStream(
      account.id,
    ).first;

    return [
      for (final conversation in conversations)
        (
          conversation: conversation,
          clientName: conversation.clientId,
          hasUnread: conversation.unreadCountFor(account.id) > 0,
        ),
    ];
  }

  /// Updates the escalation status of [conversationId] to [status].
  ///
  /// Only the assigned dietitian may change the status.
  Future<void> updateStatus({
    required String conversationId,
    required SupportChatEscalationStatus status,
  }) async {
    await _repo.updateEscalationStatus(
      conversationId: conversationId,
      status: status,
    );
    // Refresh the list after updating.
    if (_dietitianId != null) {
      final conversations = await _repo.escalatedConversationsStream(
        _dietitianId!,
      ).first;
      state = AsyncData([
        for (final conversation in conversations)
          (
            conversation: conversation,
            clientName: conversation.clientId,
            hasUnread: conversation.unreadCountFor(_dietitianId!) > 0,
          ),
      ]);
    }
  }
}

final dietitianEscalatedRequestsControllerProvider =
    AsyncNotifierProvider.autoDispose<
        DietitianEscalatedRequestsController,
        List<DietitianEscalatedRequest>>(
  DietitianEscalatedRequestsController.new,
  retry: (_, _) => null,
);
