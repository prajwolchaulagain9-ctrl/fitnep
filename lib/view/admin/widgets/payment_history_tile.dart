import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/admin/client_entity.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';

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

  FitTone get _tone => paymentHistoryTone(payment.status);

  String get _statusLabel {
    switch (payment.status) {
      case PaymentStatus.paid:
        return 'Paid';
      case PaymentStatus.pending:
        return 'Pending';
      case PaymentStatus.overdue:
        return 'Overdue';
      case PaymentStatus.rejected:
        return 'Rejected';
    }
  }

  IconData get _statusIcon {
    switch (payment.status) {
      case PaymentStatus.paid:
        return Icons.check_circle_outline_rounded;
      case PaymentStatus.pending:
        return Icons.schedule_rounded;
      case PaymentStatus.overdue:
      case PaymentStatus.rejected:
        return Icons.warning_amber_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          // Timeline dot + line
          Column(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: fitToneColors(context, _tone).foreground,
                  shape: BoxShape.circle,
                ),
              ),
              if (!isLast)
                Container(
                  width: 1.5,
                  height: 44,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
            ],
          ),
          const SizedBox(width: 14),

          // Content: amount and status wrap under the description so they
          // never squeeze it at narrow widths or with large text.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  payment.description,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  DateFormat('dd MMM yyyy').format(payment.date),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Rs. ${payment.amount.toStringAsFixed(0)}',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    StatusChip(
                      label: _statusLabel,
                      tone: _tone,
                      icon: _statusIcon,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      hint: 'Opens payment details',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
