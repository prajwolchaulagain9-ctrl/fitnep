import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/packages/package_models.dart';
import '../../../model/packages/payment_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../widgets/app_page.dart';
import '../../routes/app_routes.dart';
import 'journey_step_heading.dart';

class ClientEnrollmentOverview extends ConsumerWidget {
  const ClientEnrollmentOverview({
    super.key,
    required this.intakeComplete,
    required this.onOpenIntake,
    required this.onDashboard,
    required this.saving,
    this.error,
  });

  final bool intakeComplete;
  final VoidCallback onOpenIntake;
  final VoidCallback onDashboard;
  final bool saving;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memberships = ref.watch(packageMembershipsProvider);
    final records = memberships.asData?.value ?? [];
    final confirmed = records
        .where(
          (record) =>
              record.status == MembershipStatus.active ||
              record.status == MembershipStatus.scheduled,
        )
        .firstOrNull;
    final pending = records
        .where((record) => record.status == MembershipStatus.pending)
        .firstOrNull;
    final checkout = confirmed == null && pending != null
        ? ref.watch(paymentCheckoutProvider)
        : null;
    final checkoutRecord = checkout?.asData?.value;
    final paymentStatus = checkoutRecord?.membershipId == pending?.id
        ? checkoutRecord?.paymentStatus
        : null;
    final loading = memberships.isLoading || checkout?.isLoading == true;
    final checkoutChanged =
        checkout != null &&
        !loading &&
        (checkoutRecord?.membershipId != pending?.id ||
            paymentStatus == PaymentStatus.verified);
    final statusUnavailable =
        memberships.hasError || checkout?.hasError == true || checkoutChanged;
    final canContinue =
        !loading &&
        !statusUnavailable &&
        (confirmed != null || paymentStatus == PaymentStatus.pending);
    final selected = confirmed ?? pending;
    final packageName = selected?.package.name;

    void refresh() {
      ref.invalidate(packageMembershipsProvider);
      ref.invalidate(paymentCheckoutProvider);
    }

    Future<void> openPayment() async {
      if (pending == null) return;
      await context.pushNamed<void>(
        AppRoutes.clientCheckoutName,
        pathParameters: {'membershipId': pending.id},
      );
      if (context.mounted) refresh();
    }

    Future<void> openPackages() async {
      await context.pushNamed<void>(
        AppRoutes.clientPackagesName,
        extra: intakeComplete ? AppRoutes.packagesFromInitialOnboarding : null,
      );
      if (context.mounted) refresh();
    }

    final ({String label, IconData icon, VoidCallback onPressed})? nextAction;
    if (loading) {
      nextAction = null;
    } else if (statusUnavailable) {
      nextAction = (
        label: 'Retry status check',
        icon: Icons.refresh_rounded,
        onPressed: refresh,
      );
    } else if (selected == null) {
      nextAction = (
        label: 'Choose a program',
        icon: Icons.arrow_forward_rounded,
        onPressed: openPackages,
      );
    } else if (confirmed == null && paymentStatus != PaymentStatus.pending) {
      nextAction = (
        label: paymentStatus == PaymentStatus.rejected
            ? 'Update payment proof'
            : 'Continue to payment',
        icon: Icons.receipt_long_outlined,
        onPressed: openPayment,
      );
    } else if (!intakeComplete) {
      nextAction = (
        label: 'Continue to health intake',
        icon: Icons.assignment_outlined,
        onPressed: onOpenIntake,
      );
    } else {
      nextAction = (
        label: 'Go to dashboard',
        icon: Icons.arrow_forward_rounded,
        onPressed: onDashboard,
      );
    }

    final theme = Theme.of(context);
    return AppPage(
      title: 'Set up FitNEP',
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          JourneyStepHeading(
            icon: Icons.route_outlined,
            title: intakeComplete
                ? 'Health intake submitted'
                : 'Your FitNEP journey',
            description: intakeComplete
                ? 'You can update your answers anytime in My profile.'
                : 'Choose a program, send your payment proof, and tell your care team about your health.',
          ),
          if (loading)
            const LinearProgressIndicator(
              semanticsLabel: 'Checking program status',
            ),
          if (statusUnavailable)
            Semantics(
              liveRegion: true,
              child: Text(
                checkoutChanged && !checkout.hasError
                    ? 'Your checkout may have changed. Refresh to see the latest status.'
                    : 'We couldn’t check your program or payment status.',
              ),
            ),
          if (nextAction != null)
            FilledButton.icon(
              onPressed: saving ? null : nextAction.onPressed,
              icon: Icon(nextAction.icon),
              iconAlignment: IconAlignment.end,
              label: Text(nextAction.label),
            ),
          if (!intakeComplete && !canContinue)
            OutlinedButton(
              onPressed: saving ? null : onOpenIntake,
              child: const Text('Continue to health intake'),
            ),
          if (!intakeComplete || !canContinue)
            TextButton(
              onPressed: saving ? null : onDashboard,
              child: Text(intakeComplete ? 'Go to dashboard' : 'Do it later'),
            ),
          if (saving)
            const LinearProgressIndicator(semanticsLabel: 'Saving setup'),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  _Milestone(
                    icon: Icons.inventory_2_outlined,
                    title: 'Program',
                    detail:
                        packageName ??
                        (loading || statusUnavailable
                            ? 'Check program status'
                            : 'Choose a program that fits your goals'),
                    complete: selected != null,
                  ),
                  _Milestone(
                    icon: Icons.receipt_long_outlined,
                    title: 'Payment verification',
                    detail: confirmed != null
                        ? 'Payment verified'
                        : switch (paymentStatus) {
                            PaymentStatus.pending => 'Proof under review',
                            PaymentStatus.rejected =>
                              'New payment proof needed',
                            _ =>
                              loading || statusUnavailable
                                  ? 'Check payment status'
                                  : 'Submit payment proof for review',
                          },
                    complete: confirmed != null,
                    action: paymentStatus == PaymentStatus.pending
                        ? Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: saving ? null : openPayment,
                                child: const Text('View payment'),
                              ),
                              TextButton(
                                onPressed: saving || loading ? null : refresh,
                                child: const Text('Refresh status'),
                              ),
                            ],
                          )
                        : null,
                  ),
                  _Milestone(
                    icon: Icons.assignment_outlined,
                    title: 'Health intake',
                    detail: intakeComplete
                        ? 'Submitted'
                        : 'Share your measurements and health history',
                    complete: intakeComplete,
                  ),
                  _Milestone(
                    icon: Icons.event_available_outlined,
                    title: 'Dietitian consultation',
                    detail: confirmed != null && intakeComplete
                        ? 'Your care team can arrange your consultation'
                        : 'After payment verification and health intake',
                  ),
                  const _Milestone(
                    icon: Icons.restaurant_menu_rounded,
                    title: 'Personalized meal plan',
                    detail:
                        'Prepared by your dietitian after your consultation',
                  ),
                  const _Milestone(
                    icon: Icons.trending_up_rounded,
                    title: 'Progress review',
                    detail: 'Review your progress and adjust your plan with your care team',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Milestone extends StatelessWidget {
  const _Milestone({
    required this.icon,
    required this.title,
    required this.detail,
    this.complete = false,
    this.action,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool complete;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      leading: DecoratedBox(
        decoration: BoxDecoration(
          color: complete ? colors.primaryContainer : colors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: SizedBox.square(
          dimension: 40,
          child: Icon(
            complete ? Icons.check_rounded : icon,
            size: 20,
            color: complete
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
            semanticLabel: complete ? 'Complete' : null,
          ),
        ),
      ),
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(detail), ?action],
      ),
    );
  }
}
