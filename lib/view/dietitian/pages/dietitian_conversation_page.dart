import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../model/support_chat/support_conversation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_escalation_audit_controller.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/status_badges.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

/// The dietitian's view of an existing support conversation.
///
/// Loads the existing conversation (created when staff escalated) without
/// creating a new one. The dietitian can read permitted context, reply to
/// the client, and view message history in the same thread.
class DietitianConversationPage extends ConsumerWidget {
  const DietitianConversationPage({required this.clientId, super.key});

  final String clientId;

  static const keyPrefix = 'dietitian_conversation';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider);
    final viewerId = session.value?.uid ?? '';

    return session.when(
      data: (_) => _ConversationBody(
        clientId: clientId,
        viewerId: viewerId,
      ),
      loading: () => const Center(child: FitLoadingState(label: 'Loading…')),
      error: (error, _) => Center(
        child: FitErrorState(
          title: 'Could not load conversation',
          message: friendlyErrorMessage(error, action: 'load conversation'),
        ),
      ),
    );
  }
}

/// The conversation body for the dietitian.
class _ConversationBody extends ConsumerStatefulWidget {
  const _ConversationBody({
    required this.clientId,
    required this.viewerId,
  });

  final String clientId;
  final String viewerId;

  @override
  ConsumerState<_ConversationBody> createState() => _ConversationBodyState();
}

class _ConversationBodyState extends ConsumerState<_ConversationBody> {
  SupportConversation? _conversation;

  @override
  void initState() {
    super.initState();
    _loadConversation();
  }

  Future<void> _loadConversation() async {
    try {
      final conversations = await ref
          .read(dietitianEscalatedConversationsProvider(widget.viewerId).future);
      if (mounted && conversations.isNotEmpty) {
        setState(() => _conversation = conversations.first);
        // Mark the conversation as read when the dietitian opens it.
        unawaited(ref
            .read(supportChatControllerProvider.notifier)
            .markConversationRead(
              conversationId: _conversation!.id,
              participantUid: widget.viewerId,
            ));
      }
    } catch (_) {
      // Conversation may not exist yet or dietitian may not be assigned.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Escalation context banner.
        if (_conversation != null &&
            _conversation!.escalationReason != null)
          _EscalationContextBanner(
            reason: _conversation!.escalationReason!,
            escalatedAt: _conversation!.escalatedAt,
            status: _conversation!.status,
          ),
        if (_conversation != null &&
            _conversation!.status != SupportChatEscalationStatus.notEscalated)
          _ConversationActions(
            conversation: _conversation!,
            viewerId: widget.viewerId,
            onResolve: _showResolveDialog,
          ),
        Expanded(
          child: SupportChatThreadView(
            key: const Key('${DietitianConversationPage.keyPrefix}_thread'),
            clientId: widget.clientId,
            viewerId: widget.viewerId,
            onOpenPhoto: (recordId) => context.pushNamed(
              AppRoutes.assignedClientMealPhotoPreviewName,
              pathParameters: {'id': widget.clientId, 'photoId': recordId},
            ),
            title: 'Support Conversation',
          ),
        ),
      ],
    );
  }

  Future<void> _showResolveDialog() async {
    final controller = TextEditingController();
    final resolved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resolve Escalation'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Provide a resolution summary for this escalation:',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                hintText: 'Resolution summary',
              ),
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('dietitian_conversation_resolve_confirm'),
            onPressed: controller.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Resolve'),
          ),
        ],
      ),
    );

    if (resolved != null && mounted) {
      await _resolveEscalation(resolved);
    }
  }

  Future<void> _resolveEscalation(String summary) async {
    final controller = ref.read(
      dietitianEscalationAuditControllerProvider.notifier,
    );
    try {
      await controller.resolveEscalation(
        conversationId: _conversation!.id,
        dietitianUid: widget.viewerId,
        resolutionSummary: summary,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        'Escalation resolved.',
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'resolve escalation'),
        tone: FitTone.danger,
      );
    }
  }
}

/// Escalation context banner shown above the conversation.
class _EscalationContextBanner extends StatelessWidget {
  const _EscalationContextBanner({
    required this.reason,
    required this.escalatedAt,
    required this.status,
  });

  final String reason;
  final DateTime? escalatedAt;
  final SupportChatEscalationStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = supportChatEscalationStatusTone(status);
    final label = supportChatEscalationStatusLabel(status);

    return Semantics(
      button: true,
      child: Material(
        color: theme.colorScheme.tertiaryContainer,
        child: InkWell(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.notification_important_rounded,
                      size: AppSizes.iconSmall,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Escalated to Dietitian',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  reason,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                ),
                if (escalatedAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Escalated on ${_formatDate(escalatedAt!)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                StatusChip(
                  label: label,
                  tone: tone,
                  icon: supportChatEscalationStatusIcon(status),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}

/// Action buttons for the dietitian conversation: resolve and audit history.
class _ConversationActions extends ConsumerWidget {
  const _ConversationActions({
    required this.conversation,
    required this.viewerId,
    required this.onResolve,
  });

  final SupportConversation conversation;
  final String viewerId;
  final Future<void> Function() onResolve;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          if (conversation.status != SupportChatEscalationStatus.resolved)
            OutlinedButton.icon(
              key: const Key('dietitian_conversation_resolve'),
              onPressed: onResolve,
              icon: const Icon(Icons.check_circle_rounded, size: 18),
              label: const Text('Resolve Escalation'),
            ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const Key('dietitian_conversation_audit'),
            onPressed: () => context.push(
              AppRoutes.dietitianEscalationAuditPath(conversation.id),
              extra: conversation.clientId,
            ),
            icon: const Icon(Icons.history_rounded, size: 18),
            label: const Text('Audit History'),
          ),
        ],
      ),
    );
  }
}
