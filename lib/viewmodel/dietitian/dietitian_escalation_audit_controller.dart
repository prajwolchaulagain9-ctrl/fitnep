import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/support_chat_escalation_audit.dart';
import '../../repo/support_chat/support_chat_firestore_repository.dart';

/// Controller for the dietitian's escalation audit history.
///
/// Loads the audit records for [conversationId] and provides resolution
/// updates.
class DietitianEscalationAuditController
    extends AsyncNotifier<List<SupportChatEscalationAudit>> {
  String? _conversationId;

  SupportChatFirestoreRepository get _repo =>
      ref.read(supportChatFirestoreRepositoryProvider);

  @override
  Future<List<SupportChatEscalationAudit>> build() async {
    if (_conversationId == null) {
      return const [];
    }
    return _repo.escalationAuditStream(_conversationId!).first;
  }

  /// Sets the conversation ID and refreshes the audit history.
  void setConversationId(String conversationId) {
    _conversationId = conversationId;
    ref.invalidateSelf();
  }

  /// Resolves the escalation for [conversationId] with [summary].
  ///
  /// Only the assigned dietitian may resolve an escalation. All authorization
  /// and record-keeping are performed server-side by the Cloud Function.
  Future<SupportChatEscalationResult> resolveEscalation({
    required String conversationId,
    required String dietitianUid,
    required String resolutionSummary,
  }) async {
    final result = await _repo.resolveEscalation(
      conversationId: conversationId,
      dietitianUid: dietitianUid,
      resolutionSummary: resolutionSummary,
    );
    // Refresh the audit history.
    if (_conversationId != null) {
      state = AsyncData(await _repo.escalationAuditStream(
        _conversationId!,
      ).first);
    }
    return result;
  }
}

final dietitianEscalationAuditControllerProvider =
    AsyncNotifierProvider.autoDispose<
        DietitianEscalationAuditController,
        List<SupportChatEscalationAudit>>(
  DietitianEscalationAuditController.new,
  retry: (_, _) => null,
);
