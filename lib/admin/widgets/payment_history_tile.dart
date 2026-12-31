import 'package:flutter/material.dart';

import '../models/client_entity.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../shared/widgets/status_badges.dart';

class PaymentHistoryTile extends StatelessWidget {
  final PaymentHistoryEntry payment;
  final bool isLast;

  /// Opens the payment's details. Only real payment records get one; older
  /// client-profile entries have no details page and stay display-only.
  final VoidCallback? onTap;

  const PaymentHistoryTile({
    super.key,
    required this.payment,
    this.isLast = false,
    this.onTap,
  });

  String get _statusLabel => switch (payment.status) {
    PaymentStatus.paid => 'Paid',
    PaymentStatus.pending => 'Pending',
    PaymentStatus.overdue => 'Overdue',
    PaymentStatus.rejected => 'Rejected',
  };

  IconData get _statusIcon => switch (payment.status) {
    PaymentStatus.paid => Icons.check_circle_outline_rounded,
    PaymentStatus.pending => Icons.schedule_rounded,
    PaymentStatus.overdue ||
    PaymentStatus.rejected => Icons.warning_amber_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Row(
        children: [
          // Content: amount and status wrap under the description so they
          // never squeeze it at narrow widths or with large text.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                Text(payment.description, style: theme.textTheme.titleSmall),
                Text(
                  formatDate(payment.date),
                  style: theme.textTheme.bodySmall,
                ),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      formatMoney(payment.amount),
                      style: theme.textTheme.titleMedium,
                    ),
                    StatusChip(
                      label: _statusLabel,
                      tone: paymentHistoryTone(payment.status),
                      icon: _statusIcon,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (onTap != null)
            Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onTap == null)
          row
        else
          Semantics(
            button: true,
            hint: 'Opens payment details',
            child: InkWell(
              borderRadius: AppRadius.medium,
              onTap: onTap,
              child: row,
            ),
          ),
        if (!isLast) const Divider(height: 1),
      ],
    );
  }
}
