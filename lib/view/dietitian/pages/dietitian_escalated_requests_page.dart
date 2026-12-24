import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_chat_escalation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/status_badges.dart';

/// The dietitian's escalated support requests page.
///
/// Shows conversations escalated by staff support that are assigned to this
/// dietitian, with client name, escalation reason, date and status. Tapping a request opens the existing conversation.
class DietitianEscalatedRequestsPage extends ConsumerWidget {
  const DietitianEscalatedRequestsPage({super.key});

  static const keyPrefix = 'dietitian_escalated_requests';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(dietitianEscalatedRequestsControllerProvider);

    Future<void> refresh() async =>
        ref.refresh(dietitianEscalatedRequestsControllerProvider.future);

    return Scaffold(
      appBar: const FitAppBar(title: 'Escalated requests'),
      body: requests.when(
        data: (items) {
          if (items.isEmpty) {
            return FitPageList(
              onRefresh: refresh,
              children: const [
                FitEmptyState(
                  key: Key('${keyPrefix}_empty'),
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'No escalated requests',
                  message: 'New concerns from support staff will appear here.',
                ),
              ],
            );
          }
          return FitPageList.builder(
            onRefresh: refresh,
            key: const Key('${keyPrefix}_list'),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return _EscalatedRequestTile(conversation: item);
            },
          );
        },
        loading: () =>
            const FitLoadingState(label: 'Loading escalated requests'),
        error: (error, _) => FitErrorState(
          key: const Key('${keyPrefix}_error'),
          title: 'Could not load escalated requests',
          message: friendlyErrorMessage(
            error,
            action: 'load escalated requests',
          ),
          onRetry: () =>
              ref.invalidate(dietitianEscalatedRequestsControllerProvider),
        ),
      ),
    );
  }
}

/// One escalated request row in the dietitian's list.
class _EscalatedRequestTile extends StatelessWidget {
  const _EscalatedRequestTile({required this.conversation});

  final SupportChatEscalation conversation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = conversation.status;
    final tone = supportChatEscalationStatusTone(status);
    final label = supportChatEscalationStatusLabel(status);
    final icon = supportChatEscalationStatusIcon(status);

    return FitCard(
      key: Key(
        '${DietitianEscalatedRequestsPage.keyPrefix}_${conversation.clientId}',
      ),
      onTap: () =>
          context.push(AppRoutes.dietitianClientChat(conversation.clientId)),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        conversation.clientName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        conversation.reason ?? 'No reason provided',
                        style: theme.textTheme.bodyMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                StatusChip(
                  key: Key(
                    '${DietitianEscalatedRequestsPage.keyPrefix}_status_${conversation.clientId}',
                  ),
                  label: label,
                  tone: tone,
                  icon: icon,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Icon(
                  Icons.access_time_rounded,
                  size: AppSizes.iconSmall,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  _formatDate(conversation.escalatedAt.toLocal()),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    if (date.year == now.year &&
        date.month == now.month &&
        date.day == now.day) {
      return 'Today';
    }
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
