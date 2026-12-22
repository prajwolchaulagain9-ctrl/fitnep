import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/status_badges.dart';

/// The dietitian's escalated support requests page.
///
/// Shows conversations escalated by staff support that are assigned to this
/// dietitian, with client reference, escalation reason, date, status and
/// unread indicator. Tapping a request opens the existing conversation.
class DietitianEscalatedRequestsPage extends ConsumerWidget {
  const DietitianEscalatedRequestsPage({super.key});

  static const keyPrefix = 'dietitian_escalated_requests';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(dietitianEscalatedRequestsControllerProvider);

    return Scaffold(
      appBar: const FitAppBar(title: 'Escalated Support Requests'),
      body: requests.when(
        data: (items) {
          if (items.isEmpty) {
            return const FitEmptyState(
              key: Key('${keyPrefix}_empty'),
              icon: Icons.chat_bubble_outline_rounded,
              title: 'No escalated requests',
              message:
                  'No support conversations have been escalated to you yet.',
            );
          }
          return ListView.builder(
            key: const Key('${keyPrefix}_list'),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return _EscalatedRequestTile(item: item);
            },
          );
        },
        loading: () => const FitLoadingState(label: 'Loading escalated requests'),
        error: (error, _) => FitErrorState(
          key: const Key('${keyPrefix}_error'),
          title: 'Could not load escalated requests',
          message: friendlyErrorMessage(
            error,
            action: 'load escalated requests',
          ),
          onRetry: () => ref.invalidate(
            dietitianEscalatedRequestsControllerProvider,
          ),
        ),
      ),
    );
  }
}

/// One escalated request row in the dietitian's list.
class _EscalatedRequestTile extends ConsumerWidget {
  const _EscalatedRequestTile({required this.item});

  final DietitianEscalatedRequest item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversation = item.conversation;
    final theme = Theme.of(context);
    final status = conversation.status;
    final tone = supportChatEscalationStatusTone(status);
    final label = supportChatEscalationStatusLabel(status);
    final icon = supportChatEscalationStatusIcon(status);

    return FitCard(
      key: Key('${DietitianEscalatedRequestsPage.keyPrefix}_${conversation.id}'),
      onTap: () => context.push(
        AppRoutes.dietitianClientChat(conversation.clientId),
        extra: conversation.clientId,
      ),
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
                        item.clientName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        conversation.escalationReason ?? 'No reason provided',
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
                    '${DietitianEscalatedRequestsPage.keyPrefix}_status_${conversation.id}',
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
                  conversation.escalatedAt != null
                      ? _formatDate(conversation.escalatedAt!)
                      : '–',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                if (item.hasUnread) ...[
                  Icon(
                    Icons.circle_rounded,
                    size: 8,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Unread',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    if (date.year == now.year && date.month == now.month &&
        date.day == now.day) {
      return 'Today';
    }
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
