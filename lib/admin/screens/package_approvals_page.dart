import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../packages/data/package_repository.dart';
import '../../packages/models/payment_models.dart';
import '../../packages/widgets/payment_widgets.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';

class PackageApprovalsPage extends ConsumerStatefulWidget {
  const PackageApprovalsPage({super.key});

  @override
  ConsumerState<PackageApprovalsPage> createState() =>
      _PackageApprovalsPageState();
}

class _PackageApprovalsPageState extends ConsumerState<PackageApprovalsPage> {
  PaymentStatus _status = PaymentStatus.pending;

  @override
  Widget build(BuildContext context) {
    final queue = paymentReviewQueueProvider(_status);
    final records = ref.watch(queue);
    return Scaffold(
      appBar: FitAppBar(
        title: 'Payment review',
        actions: [
          IconButton(
            tooltip: 'Refresh payments',
            onPressed: () => ref.invalidate(queue),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageList(
        children: [
          FitChoiceChips<PaymentStatus>(
            label: 'Payment status',
            options: PaymentStatus.values,
            selected: _status,
            labelOf: (status) => status.label,
            onSelected: (status) => setState(() => _status = status),
          ),
          const SizedBox(height: AppSpacing.lg),
          ...records.when(
            skipLoadingOnRefresh: false,
            loading: () => [const FitLoadingState(label: 'Loading payments…')],
            error: (error, stack) => [
              FitErrorState(
                title: 'Payments unavailable',
                message: packageErrorMessage(
                  error,
                  'We couldn’t load these payments.',
                ),
                onRetry: () => ref.invalidate(queue),
              ),
            ],
            data: (items) => items.isEmpty
                ? [
                    FitEmptyState(
                      icon: Icons.task_alt_rounded,
                      title: 'No payments',
                      message: switch (_status) {
                        PaymentStatus.pending =>
                          'No payments are awaiting verification.',
                        PaymentStatus.verified =>
                          'No payments have been verified.',
                        PaymentStatus.rejected =>
                          'No payments have been rejected.',
                      },
                    ),
                  ]
                : [
                    for (final item in items)
                      PaymentListTile(payment: item, review: true),
                  ],
          ),
        ],
      ),
    );
  }
}
