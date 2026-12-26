import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../routes/app_routes.dart';
import '../../../model/packages/package_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../model/packages/payment_models.dart';
import '../../../model/shared/nepal_time.dart';
import 'package_card_header.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';

/// A payment or membership time, always in Nepal time.
String paymentDate(DateTime date) => formatDateTime(nepalWallClock(date));

String packageErrorMessage(Object error, String fallback) =>
    error is PackageFailure ? error.message : fallback;

class PaymentReference extends StatelessWidget {
  const PaymentReference({
    required this.reference,
    required this.qrPayload,
    super.key,
  });

  final String reference;
  final String qrPayload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Test QR · non-payable',
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          const Text(
            'Do not send money using this code.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Center(
            child: QrImageView(
              data: qrPayload,
              semanticsLabel: 'Non-payable test QR for reference $reference',
              size: 172,
              // Scanners need a light background, also in dark mode.
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Checkout reference',
            style: theme.textTheme.labelLarge,
            textAlign: TextAlign.center,
          ),
          SelectableText(reference, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class MembershipCard extends StatelessWidget {
  const MembershipCard({required this.member, super.key});

  final PackageMembership member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = member.status;
    // Dark mode: the active membership is on the featured surface.
    final featured =
        status == MembershipStatus.active &&
        theme.brightness == Brightness.dark;
    return FitCard(
      color: featured ? theme.colorScheme.surfaceContainerHigh : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PackageCardHeader(packageName: member.package.name),
          const SizedBox(height: 12),
          StatusChip(
            label: switch (status) {
              MembershipStatus.pending => 'Pending',
              MembershipStatus.scheduled => 'Scheduled',
              MembershipStatus.active => 'Active',
              MembershipStatus.expired =>
                member.package.goalBased ? 'Goal completed' : 'Expired',
            },
            tone: membershipStatusTone(status),
          ),
          const SizedBox(height: 8),
          Text(
            '${formatMoney(member.package.priceNpr)} · ${member.package.durationLabel}',
          ),
          const SizedBox(height: 8),
          if (status == MembershipStatus.pending) ...[
            const Text(
              'Your selection is saved. Your program starts after payment is verified.',
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => context.pushNamed(
                AppRoutes.clientCheckoutName,
                pathParameters: {'membershipId': member.id},
              ),
              child: const Text('Open checkout'),
            ),
          ] else ...[
            Text('Starts: ${paymentDate(member.startAt!)}'),
            if (member.endAt case final end?)
              Text(
                member.package.goalBased
                    ? 'Goal completed: ${paymentDate(end)}'
                    : 'Ends: ${paymentDate(end)}',
              ),
            const SizedBox(height: 8),
            Text(switch (status) {
              MembershipStatus.active =>
                member.package.goalBased
                    ? 'Active until your goal is confirmed'
                    : '${member.daysRemaining} days remaining',
              MembershipStatus.scheduled => 'Payment verified. This package starts after your earlier paid packages end.',
              _ =>
                member.package.goalBased
                    ? 'Your goal-based program is complete.'
                    : 'This package has ended.',
            }, style: theme.textTheme.titleMedium),
          ],
          const SizedBox(height: 12),
          Text(member.package.features.join('\n')),
        ],
      ),
    );
  }
}

class PaymentListTile extends StatelessWidget {
  const PaymentListTile({
    required this.payment,
    this.review = false,
    super.key,
  });

  final PackagePayment payment;
  final bool review;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FitCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: IconBadge(
          icon: Icons.receipt_long_outlined,
          tone: paymentStatusTone(payment.status),
        ),
        title: Text(payment.package.name),
        subtitle: Text(
          [
            if (review) payment.clientName,
            '${formatMoney(payment.amountNpr)} · ${payment.status.label}',
            review ? payment.reference : paymentDate(payment.createdAt),
            if (!review && payment.rejectionReason != null)
              payment.rejectionReason!,
          ].join('\n'),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.pushNamed(
          AppRoutes.paymentDetailsName,
          pathParameters: {'id': payment.id},
        ),
      ),
    ),
  );
}
