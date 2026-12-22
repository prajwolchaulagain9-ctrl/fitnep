import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_conversation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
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
          .read(dietitianEscalatedConversationsProvider(widget.clientId).future);
      if (mounted && conversations.isNotEmpty) {
        setState(() => _conversation = conversations.first);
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
}

/// Escalation context banner shown above the conversation.
class _EscalationContextBanner extends StatelessWidget {
  const _EscalationContextBanner({
    required this.reason,
    required this.escalatedAt,
  });

  final String reason;
  final DateTime? escalatedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
