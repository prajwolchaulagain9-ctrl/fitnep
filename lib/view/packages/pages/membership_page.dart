import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../model/packages/package_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/payment_widgets.dart';

class MembershipPage extends ConsumerWidget {
  const MembershipPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memberships = ref.watch(packageMembershipsProvider);
    final payments = ref.watch(paymentHistoryProvider);
    return Scaffold(
      appBar: FitAppBar(
        title: 'My membership',
        actions: [
          IconButton(
            tooltip: 'Refresh membership and payments',
            onPressed: () {
              ref.invalidate(packageMembershipsProvider);
              ref.invalidate(paymentHistoryProvider);
              ref.invalidate(paymentCheckoutProvider);
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageScroll(
        children: [
          const SectionHeader(title: 'Your packages'),
          const SizedBox(height: AppSpacing.md),
          memberships.when(
            skipLoadingOnRefresh: false,
            loading: () => const FitLoadingState(),
            error: (error, stack) => FitInlineError(
              message: packageErrorMessage(
                error,
                'We couldn’t load your membership.',
              ),
              onRetry: () => ref.invalidate(packageMembershipsProvider),
            ),
            data: (items) {
              final pending = items.any(
                (item) => item.status == MembershipStatus.pending,
              );
              final current = items.any(
                (item) =>
                    item.status == MembershipStatus.active ||
                    item.status == MembershipStatus.scheduled,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (items.isEmpty)
                    const FitEmptyState(
                      icon: Icons.workspace_premium_outlined,
                      title: 'No membership yet',
                    ),
                  for (final item in items) ...[
                    MembershipCard(member: item),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  if (!pending && !items.any((item) => item.isOpenGoal))
                    FilledButton(
                      onPressed: () => context.push(AppRoutes.clientPackages),
                      child: Text(
                        current ? 'Choose another package' : 'View packages',
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Payment history'),
          const SizedBox(height: AppSpacing.md),
          payments.when(
            skipLoadingOnRefresh: false,
            loading: () => const FitLoadingState(),
            error: (error, stack) => FitInlineError(
              message: packageErrorMessage(
                error,
                'We couldn’t load your payment history.',
              ),
              onRetry: () => ref.invalidate(paymentHistoryProvider),
            ),
            data: (items) => items.isEmpty
                ? const FitEmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No payments yet',
                    message: 'No payment proofs have been submitted.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in items) PaymentListTile(payment: item),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
