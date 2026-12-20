import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/admin/client_entity.dart';
import '../../../model/admin/staff_account_entity.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../repo/admin/client_assignment_repository.dart';
import '../../../repo/admin/staff_account_repository.dart';
import '../../../viewmodel/admin/client_profile_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/person_header.dart';
import '../../shared/status_badges.dart';
import '../widgets/audit_log_tile.dart';
import '../widgets/deactivation_dialog.dart';
import '../widgets/payment_history_tile.dart';

class ClientProfilePage extends ConsumerWidget {
  final String clientId;
  const ClientProfilePage({super.key, required this.clientId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(clientProfileControllerProvider(clientId));
    final client = state.client;
    final controller = ref.read(
      clientProfileControllerProvider(clientId).notifier,
    );

    ref.listen<ClientProfileState>(clientProfileControllerProvider(clientId), (
      ClientProfileState? prev,
      ClientProfileState next,
    ) {
      final messenger = ScaffoldMessenger.of(context);
      if (next.successMessage case final message?) {
        messenger.showMessage(message, tone: FitTone.success);
        controller.clearMessages();
      }
      if (next.errorMessage case final message?) {
        messenger.showMessage(message, tone: FitTone.danger);
        controller.clearMessages();
      }
    });

    return Scaffold(
      appBar: FitAppBar(
        title: 'Client profile',
        actions: [
          IconButton(
            tooltip: 'Refresh client profile',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: state.isLoading ? null : controller.refresh,
          ),
        ],
      ),
      body: state.isLoading
          ? const FitLoadingState(label: 'Loading client profile')
          : client == null
          ? FitErrorState(
              title: 'Client not found',
              message: 'The client profile could not be loaded.',
              icon: Icons.person_off_outlined,
              onRetry: controller.refresh,
            )
          : FitPageList(
              children: [
                PersonHeader(
                  name: client.name,
                  chips: [
                    AccountStatusChip(
                      active: client.isActive,
                      icon: client.isActive
                          ? Icons.check_circle_outline_rounded
                          : Icons.block_rounded,
                    ),
                  ],
                ),
                if (!client.isActive) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _DeactivationNotice(client: client),
                ],
                const SizedBox(height: AppSpacing.lg),
                _DietPlansButton(client: client),
                const SizedBox(height: AppSpacing.section),
                _AssignmentSection(
                  state: state,
                  onAssign: () => _handleAssign(context, client, controller),
                ),
                const SizedBox(height: AppSpacing.section),
                _PersonalInfoSection(client: client),
                const SizedBox(height: AppSpacing.section),
                _PackageSection(client: client),
                if (client.onboardingProgress case final progress?) ...[
                  const SizedBox(height: AppSpacing.section),
                  _OnboardingSection(progress: progress),
                ],
                const SizedBox(height: AppSpacing.section),
                ConsultationCard(
                  clientId: client.id,
                  manage: true,
                  assigned: true,
                ),
                if (client.hasFinancialSummary) ...[
                  const SizedBox(height: AppSpacing.section),
                  _PaymentSummarySection(client: client),
                ],
                const SizedBox(height: AppSpacing.section),
                _PaymentHistorySection(client: client),
                const SizedBox(height: AppSpacing.section),
                _PackageHistorySection(client: client),
                if (state.auditLogs.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.section),
                  FitSection(
                    title: 'Admin activity',
                    children: [
                      for (final (index, log) in state.auditLogs.indexed)
                        AuditLogTile(
                          log: log,
                          isLast: index == state.auditLogs.length - 1,
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.section),
                _AccountStatusButton(
                  state: state,
                  onDeactivate: () => _handleDeactivate(context, controller),
                  onReactivate: () => _handleReactivate(context, controller),
                ),
              ],
            ),
    );
  }

  Future<void> _handleAssign(
    BuildContext context,
    ClientEntity client,
    ClientProfileController controller,
  ) async {
    final selected = await showDialog<StaffAccount>(
      context: context,
      builder: (_) => _DietitianPicker(client: client),
    );
    if (selected != null && context.mounted) {
      await controller.assignDietitian(selected);
    }
  }

  Future<void> _handleDeactivate(
    BuildContext context,
    ClientProfileController controller,
  ) async {
    final reason = await showDeactivationDialog(context);
    if (reason != null && reason.isNotEmpty) {
      await controller.deactivateClient(reason);
    }
  }

  Future<void> _handleReactivate(
    BuildContext context,
    ClientProfileController controller,
  ) async {
    final confirmed = await confirmAction(
      context,
      title: 'Reactivate account?',
      message: 'The client can sign in and use the app again.',
      confirmLabel: 'Reactivate',
    );
    if (confirmed) await controller.reactivateClient();
  }
}

class _DeactivationNotice extends StatelessWidget {
  final ClientEntity client;
  const _DeactivationNotice({required this.client});

  @override
  Widget build(BuildContext context) => FitNotice(
    tone: FitTone.danger,
    icon: Icons.block_rounded,
    title: 'Account deactivated',
    message: [
      if (client.deactivationReason case final reason?) 'Reason: $reason',
      if (client.deactivatedAt case final date?)
        'Deactivated on ${formatDate(date)}',
    ].join('\n'),
  );
}

class _DietPlansButton extends StatelessWidget {
  final ClientEntity client;
  const _DietPlansButton({required this.client});

  @override
  Widget build(BuildContext context) {
    final blocked = !client.isActive
        ? 'Reactivate this client to view diet plans.'
        : client.assignedDietitianId.isEmpty
        ? 'Assign a dietitian to view diet plans.'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.xs,
      children: [
        FilledButton.icon(
          onPressed: blocked != null
              ? null
              : () => context.pushNamed(
                  AppRoutes.adminClientPlansName,
                  pathParameters: {'id': client.id},
                ),
          icon: const Icon(Icons.restaurant_menu_rounded),
          label: const Text('View diet plans'),
        ),
        if (blocked != null)
          Text(
            blocked,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

class _PersonalInfoSection extends StatelessWidget {
  final ClientEntity client;
  const _PersonalInfoSection({required this.client});

  @override
  Widget build(BuildContext context) {
    final gender = client.gender.name;
    return FitSection(
      title: 'Personal information',
      children: [
        FitDetailRow(
          label: 'Email',
          value: client.email,
          icon: Icons.email_outlined,
        ),
        FitDetailRow(
          label: 'Phone',
          value: client.phone,
          icon: Icons.phone_outlined,
        ),
        FitDetailRow(
          label: 'Gender',
          value: gender[0].toUpperCase() + gender.substring(1),
          icon: Icons.wc_rounded,
        ),
        FitDetailRow(
          label: 'Date of birth',
          value: client.dateOfBirth == null
              ? 'Not provided'
              : '${formatDate(client.dateOfBirth!)} (${client.age} yrs)',
          icon: Icons.cake_outlined,
        ),
        FitDetailRow(
          label: 'Address',
          value: client.address,
          icon: Icons.location_on_outlined,
        ),
        FitDetailRow(
          label: 'Member since',
          value: formatDate(client.joinDate),
          icon: Icons.calendar_today_outlined,
        ),
      ],
    );
  }
}

class _PackageSection extends StatelessWidget {
  final ClientEntity client;
  const _PackageSection({required this.client});

  @override
  Widget build(BuildContext context) => FitSection(
    title: 'Current package',
    children: [
      FitDetailRow(
        label: 'Package',
        value: client.packageName,
        icon: Icons.inventory_2_outlined,
      ),
      if (client.packageStatus case final status?)
        FitDetailRow(
          label: 'Membership status',
          value: status[0].toUpperCase() + status.substring(1),
          icon: Icons.schedule_rounded,
        ),
    ],
  );
}

class _OnboardingSection extends StatelessWidget {
  final ClientOnboardingJourney progress;
  const _OnboardingSection({required this.progress});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FitSection(
      title: 'Onboarding progress',
      children: [
        LinearProgressIndicator(
          value: progress.total == 0
              ? 0
              : progress.completedCount / progress.total,
          semanticsLabel: 'Onboarding progress',
        ),
        const SizedBox(height: AppSpacing.md),
        for (final step in progress.steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
            child: Row(
              spacing: AppSpacing.sm,
              children: [
                Icon(
                  switch (step.state) {
                    OnboardingStepState.completed => Icons.check_circle_rounded,
                    OnboardingStepState.inProgress => Icons.pending_rounded,
                    OnboardingStepState.notStarted =>
                      Icons.radio_button_unchecked_rounded,
                    OnboardingStepState.locked => Icons.lock_outline_rounded,
                  },
                  size: AppSizes.iconSmall,
                  color: step.state == OnboardingStepState.completed
                      ? colors.primary
                      : colors.outline,
                ),
                Expanded(child: Text(step.label)),
                Text(
                  step.redacted ? 'Not shared' : step.state.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AssignmentSection extends StatelessWidget {
  const _AssignmentSection({required this.state, required this.onAssign});

  final ClientProfileState state;
  final VoidCallback onAssign;

  @override
  Widget build(BuildContext context) {
    final client = state.client!;
    final theme = Theme.of(context);
    return FitSection(
      title: 'Dietitian assignment',
      children: [
        Text(client.dietitianLabel, style: theme.textTheme.titleMedium),
        if (!client.isActive) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'The assignment takes effect when the account is reactivated.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        OutlinedButton.icon(
          onPressed: !state.isAssigning && !state.isDeactivating
              ? onAssign
              : null,
          icon: state.isAssigning
              ? const FitSpinner()
              : const Icon(Icons.assignment_ind_outlined),
          label: Text(
            state.isAssigning
                ? 'Saving assignment…'
                : client.assignedDietitianId.isNotEmpty
                ? 'Change dietitian'
                : 'Assign dietitian',
          ),
        ),
      ],
    );
  }
}

class _DietitianPicker extends ConsumerWidget {
  const _DietitianPicker({required this.client});

  final ClientEntity client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dietitians = ref.watch(activeDietitiansProvider);
    return AlertDialog(
      title: Text(
        client.assignedDietitianId.isEmpty
            ? 'Assign dietitian'
            : 'Change dietitian',
      ),
      scrollable: true,
      content: SizedBox(
        width: AppLayout.dialogWidth,
        child: dietitians.when(
          loading: () => const FitLoadingState(label: 'Loading dietitians'),
          error: (error, _) => FitInlineError(
            message: switch (error) {
              StaffAccountFailure(:final message) => message,
              ClientAssignmentFailure(:final message) => message,
              _ => 'Unable to load dietitians.',
            },
            onRetry: () => ref.invalidate(activeDietitiansProvider),
          ),
          data: (options) => options.isEmpty
              ? const Text('No active dietitians are available.')
              : Column(
                  children: [
                    for (final option in options)
                      _DietitianOption(
                        option: option,
                        assigned:
                            option.dietitian.uid == client.assignedDietitianId,
                      ),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _DietitianOption extends StatelessWidget {
  const _DietitianOption({required this.option, required this.assigned});

  final DietitianAssignmentOption option;
  final bool assigned;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(option.dietitian.displayName),
    subtitle: option.clientCountLabel == null
        ? null
        : Text(option.clientCountLabel!),
    selected: assigned,
    trailing: assigned
        ? const Icon(Icons.check_rounded, semanticLabel: 'Currently assigned')
        : null,
    onTap: assigned ? null : () => Navigator.pop(context, option.dietitian),
  );
}

class _PaymentSummarySection extends StatelessWidget {
  final ClientEntity client;
  const _PaymentSummarySection({required this.client});

  @override
  Widget build(BuildContext context) {
    final lastPayment = client.lastPaymentDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        const SectionHeader(title: 'Payment summary'),
        FitTileGrid(
          children: [
            StatTile(
              icon: Icons.check_circle_outline_rounded,
              label: 'Total paid',
              value: formatMoney(client.totalAmountPaid),
              caption: lastPayment == null
                  ? null
                  : 'Last payment ${formatDate(lastPayment)}',
              captionMaxLines: 2,
              tone: FitTone.success,
            ),
            StatTile(
              icon: Icons.pending_outlined,
              label: 'Outstanding',
              value: formatMoney(client.outstandingAmount),
              tone: client.outstandingAmount > 0
                  ? FitTone.danger
                  : FitTone.neutral,
            ),
          ],
        ),
      ],
    );
  }
}

class _PaymentHistorySection extends StatelessWidget {
  final ClientEntity client;
  const _PaymentHistorySection({required this.client});

  @override
  Widget build(BuildContext context) => FitSection(
    title: 'Payment history',
    children: [
      if (client.paymentHistory.isEmpty) const Text('No payment records.'),
      for (final (index, payment) in client.paymentHistory.indexed)
        PaymentHistoryTile(
          key: ValueKey('payment_history_${payment.id}'),
          payment: payment,
          isLast: index == client.paymentHistory.length - 1,
          onTap: payment.isPaymentRecord
              ? () => context.pushNamed(
                  AppRoutes.paymentDetailsName,
                  pathParameters: {'id': payment.id},
                )
              : null,
        ),
    ],
  );
}

class _PackageHistorySection extends StatelessWidget {
  final ClientEntity client;
  const _PackageHistorySection({required this.client});

  @override
  Widget build(BuildContext context) => FitSection(
    title: 'Package history',
    children: [
      if (client.packageHistory.isEmpty) const Text('No package history yet.'),
      for (final entry in client.packageHistory) _PackageHistoryRow(entry),
    ],
  );
}

class _PackageHistoryRow extends StatelessWidget {
  const _PackageHistoryRow(this.entry);

  final PackageHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final end = entry.endDate;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.hairline,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(entry.packageName, style: theme.textTheme.titleSmall),
              if (end == null) const StatusChip(label: 'Current'),
            ],
          ),
          Text(
            end == null
                ? 'Since ${formatDate(entry.startDate)}'
                : '${formatDate(entry.startDate)} – ${formatDate(end)}',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _AccountStatusButton extends StatelessWidget {
  final ClientProfileState state;
  final VoidCallback onDeactivate;
  final VoidCallback onReactivate;

  const _AccountStatusButton({
    required this.state,
    required this.onDeactivate,
    required this.onReactivate,
  });

  @override
  Widget build(BuildContext context) {
    if (state.isDeactivating) return const FitLoadingState();
    if (state.client?.isActive ?? false) {
      return FilledButton.icon(
        onPressed: state.isAssigning ? null : onDeactivate,
        style: destructiveButtonStyle(context),
        icon: const Icon(Icons.block_rounded),
        label: const Text('Deactivate account'),
      );
    }
    return FilledButton.icon(
      onPressed: state.isAssigning ? null : onReactivate,
      icon: const Icon(Icons.check_circle_outline_rounded),
      label: const Text('Reactivate account'),
    );
  }
}
