import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/support_chat/support_chat_escalation_audit.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_escalation_audit_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';

/// The dietitian's escalation audit history page.
///
/// Shows the complete chronological audit record for a conversation: who
/// escalated it, to which dietitian, when, and who resolved it. Only the
/// assigned dietitian may view this page.
class DietitianEscalationAuditPage extends ConsumerWidget {
  const DietitianEscalationAuditPage({required this.conversationId, super.key});

  final String conversationId;

  static const kPrefix = 'dietitian_escalation_audit';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(dietitianEscalationAuditControllerProvider).when(
      data: (records) {
        return Scaffold(
          appBar: const FitAppBar(title: 'Escalation History'),
          body: records.isEmpty
              ? const FitEmptyState(
                  key: Key('${DietitianEscalationAuditPage.kPrefix}_empty'),
                  icon: Icons.history_outlined,
                  title: 'No escalation history',
                  message:
                      'This conversation has no escalation audit records yet.',
                )
              : ListView.builder(
                  key: const Key('${DietitianEscalationAuditPage.kPrefix}_list'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  itemCount: records.length,
                  itemBuilder: (context, index) {
                    final record = records[index];
                    return _AuditRecordTile(record: record);
                  },
                ),
        );
      },
      loading: () => const FitLoadingState(label: 'Loading escalation history'),
      error: (error, _) => FitErrorState(
        key: const Key('${DietitianEscalationAuditPage.kPrefix}_error'),
        title: 'Could not load escalation history',
        message: friendlyErrorMessage(
          error,
          action: 'load escalation history',
        ),
        onRetry: () => ref.invalidate(dietitianEscalationAuditControllerProvider),
      ),
    );
  }
}

/// One audit record row showing who escalated/resolved and when.
class _AuditRecordTile extends StatelessWidget {
  const _AuditRecordTile({required this.record});

  final SupportChatEscalationAudit record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = record.status;
    final tone = supportChatEscalationStatusTone(status);
    final label = supportChatEscalationStatusLabel(status);
    final icon = supportChatEscalationStatusIcon(status);

    return FitCard(
      key: Key('${DietitianEscalationAuditPage.kPrefix}_${record.id}'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  child: Text(
                    record.escalatingStaffUid.isNotEmpty
                        ? record.escalatingStaffUid
                            .substring(0, 1)
                            .toUpperCase()
                        : '?',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        record.reason.isNotEmpty
                            ? record.reason
                            : 'Escalated to dietitian',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Escalated by staff · Assigned to dietitian',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                StatusChip(
                  key: Key(
                    '${DietitianEscalationAuditPage.kPrefix}_${record.id}_status',
                  ),
                  label: label,
                  tone: tone,
                  icon: icon,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.access_time_rounded,
                  size: AppSizes.iconSmall,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  '${record.escalatedAt.year}-'
                  '${record.escalatedAt.month.toString().padLeft(2, '0')}-'
                  '${record.escalatedAt.day.toString().padLeft(2, '0')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                if (record.isResolved) ...[
                  Icon(
                    Icons.check_circle_rounded,
                    size: AppSizes.iconSmall,
                    color: Colors.green,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Resolved',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
            if (record.resolvedAt != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    Icons.person_rounded,
                    size: AppSizes.iconSmall,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Resolved by dietitian',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${record.resolvedAt!.year}-'
                    '${record.resolvedAt!.month.toString().padLeft(2, '0')}-'
                    '${record.resolvedAt!.day.toString().padLeft(2, '0')}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
            if (record.resolutionSummary != null) ...[
              const SizedBox(height: 8),
              Text(
                'Resolution: ${record.resolutionSummary}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
