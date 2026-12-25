import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_chat_escalation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';

/// The dietitian's Staff support conversations.
///
/// Lists only clients with a concern that is open and shared with this
/// dietitian, from the same server list as Escalated requests. Other assigned
/// clients, staff messages, previews and unread counts are never shown: the
/// dietitian has no access to them. Tapping a row opens the read-only history.
class DietitianStaffSupportHistoryPage extends ConsumerWidget {
  const DietitianStaffSupportHistoryPage({super.key});

  static const keyPrefix = 'dietitian_staff_support_history';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = dietitianEscalatedRequestsControllerProvider;
    final concerns = ref.watch(provider);
    Future<void> refresh() => ref.refresh(provider.future);

    return Scaffold(
      appBar: FitAppBar(
        title: 'Staff support history',
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: concerns.isLoading
                ? null
                : () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: concerns.when(
        skipLoadingOnRefresh: false,
        loading: () =>
            const FitLoadingState(label: 'Loading staff support history'),
        error: (error, _) => FitErrorState(
          key: const Key('${keyPrefix}_error'),
          title: 'Could not load staff support history',
          message: friendlyErrorMessage(
            error,
            action: 'load staff support history',
          ),
          onRetry: () => ref.invalidate(provider),
        ),
        data: (items) => FitPageList(
          onRefresh: refresh,
          children: items.isEmpty
              ? const [
                  FitEmptyState(
                    key: Key('${keyPrefix}_empty'),
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'No shared conversations',
                    message:
                        'When support staff share a client’s concern with '
                        'you, it appears here until it is resolved or closed.',
                  ),
                ]
              : [
                  const FitNotice(
                    message:
                        'You see only what support staff shared with you, the '
                        'client’s direct replies and your own messages.',
                  ),
                  for (final item in items) _ConcernCard(item),
                ],
        ),
      ),
    );
  }
}

class _ConcernCard extends StatelessWidget {
  const _ConcernCard(this.concern);

  final SupportChatEscalation concern;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      key: Key(
        '${DietitianStaffSupportHistoryPage.keyPrefix}_${concern.clientId}',
      ),
      onTap: () =>
          context.push(AppRoutes.dietitianClientSupportPath(concern.clientId)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          FitAvatar(name: concern.clientName),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                Text(concern.clientName, style: theme.textTheme.titleMedium),
                if (concern.reason case final reason?)
                  Text(
                    reason,
                    style: theme.textTheme.bodyMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                Text(
                  'Shared ${formatDate(concern.escalatedAt.toLocal())}',
                  style: theme.textTheme.bodySmall,
                ),
                StatusChip(
                  label: supportChatEscalationStatusLabel(concern.status),
                  tone: supportChatEscalationStatusTone(concern.status),
                  icon: supportChatEscalationStatusIcon(concern.status),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
