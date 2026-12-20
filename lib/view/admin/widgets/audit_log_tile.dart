import 'package:flutter/material.dart';

import '../../../model/admin/audit_log_entity.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

class AuditLogTile extends StatelessWidget {
  final AuditLogEntity log;
  final bool isLast;

  const AuditLogTile({super.key, required this.log, this.isLast = false});

  FitTone get _tone => switch (log.actionType) {
    AuditActionType.clientDeactivated => FitTone.danger,
    AuditActionType.clientReactivated => FitTone.success,
    AuditActionType.packageChanged => FitTone.info,
    _ => FitTone.brand,
  };

  IconData get _actionIcon => switch (log.actionType) {
    AuditActionType.clientDeactivated => Icons.block_rounded,
    AuditActionType.clientReactivated => Icons.check_circle_outline_rounded,
    AuditActionType.packageChanged => Icons.inventory_2_outlined,
    AuditActionType.paymentRecorded => Icons.credit_card_rounded,
    AuditActionType.profileUpdated => Icons.edit_outlined,
    AuditActionType.authorizationDenied => Icons.lock_outline_rounded,
    AuditActionType.userRoleChanged => Icons.manage_accounts_outlined,
    AuditActionType.accountStatusChanged => Icons.person_outline_rounded,
    AuditActionType.clientAssignmentChanged => Icons.group_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final person = TextStyle(
      color: colors.onSurface,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.md,
            children: [
              IconBadge(icon: _actionIcon, tone: _tone),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacing.xxs,
                  children: [
                    Text(
                      log.actionType.displayName,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      _formatTimestamp(log.timestamp),
                      style: theme.textTheme.bodySmall,
                    ),
                    Text.rich(
                      TextSpan(
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        children: [
                          TextSpan(text: log.adminName, style: person),
                          const TextSpan(text: ' → '),
                          TextSpan(text: log.clientName, style: person),
                        ],
                      ),
                    ),
                    if (log.reason case final reason? when reason.isNotEmpty)
                      Text(
                        '“$reason”',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    if (log.details case final details?) Text(details),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!isLast) const Divider(height: 1),
      ],
    );
  }

  String _formatTimestamp(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return formatDateTime(dt);
  }
}
