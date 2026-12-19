import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../viewmodel/admin/client_profile_controller.dart';
import '../widgets/status_badge.dart';
import '../widgets/deactivation_dialog.dart';
import '../widgets/payment_history_tile.dart';
import '../widgets/audit_log_tile.dart';
import '../../../widgets/empty_state_widget.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/admin/client_entity.dart';
import '../../../model/admin/staff_account_entity.dart';
import '../../../repo/admin/client_assignment_repository.dart';
import '../../../repo/admin/staff_account_repository.dart';
import '../../routes/app_routes.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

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

    // Show snack on success/error messages
    ref.listen<ClientProfileState>(clientProfileControllerProvider(clientId), (
      ClientProfileState? prev,
      ClientProfileState next,
    ) {
      if (next.successMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: Theme.of(context).colorScheme.onInverseSurface,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Flexible(child: Text(next.successMessage!)),
              ],
            ),
          ),
        );
        controller.clearMessages();
      }
      if (next.errorMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: Theme.of(context).colorScheme.onInverseSurface,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(next.errorMessage!)),
              ],
            ),
          ),
        );
        controller.clearMessages();
      }
    });

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: state.isLoading
          ? const FitLoadingState(label: 'Loading client profile')
          : client == null
          ? EmptyStateWidget(
              title: 'Client not found',
              subtitle: 'The client profile could not be loaded.',
              icon: Icons.person_off_outlined,
            )
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: CustomScrollView(
                  slivers: [
                    _buildSliverAppBar(context, state, controller),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          if (!client.isActive)
                            _DeactivationNotice(client: client),
                          const SizedBox(height: 20),
                          FilledButton.tonalIcon(
                            onPressed:
                                client.isActive &&
                                    client.assignedDietitianId.isNotEmpty
                                ? () => context.pushNamed(
                                    AppRoutes.adminClientPlansName,
                                    pathParameters: {'id': client.id},
                                  )
                                : null,
                            icon: const Icon(Icons.restaurant_menu_rounded),
                            label: const Text('View diet plans'),
                          ),
                          if (!client.isActive ||
                              client.assignedDietitianId.isEmpty)
                            Text(
                              !client.isActive
                                  ? 'Reactivate this client to view diet plans.'
                                  : 'Assign a dietitian to view diet plans.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          const SizedBox(height: 16),
                          _AssignmentSection(
                            state: state,
                            onAssign: () => _handleAssign(
                              context,
                              state.client!,
                              controller,
                            ),
                          ),
                          const SizedBox(height: 16),
                          _PersonalInfoSection(client: state.client!),
                          const SizedBox(height: 16),
                          _PackageSection(client: state.client!),
                          const SizedBox(height: 16),
                          _OnboardingSection(client: state.client!),
                          const SizedBox(height: 16),
                          ConsultationCard(
                            clientId: state.client!.id,
                            manage: true,
                            assigned: true,
                            compact: true,
                          ),
                          const SizedBox(height: 16),
                          if (state.client!.hasFinancialSummary)
                            _PaymentSummarySection(client: state.client!),
                          const SizedBox(height: 16),
                          _PaymentHistorySection(client: state.client!),
                          const SizedBox(height: 16),
                          _PackageHistorySection(client: state.client!),
                          if (state.auditLogs.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _AuditSection(state: state),
                          ],
                          const SizedBox(height: 24),
                          _ActionButton(
                            state: state,
                            onDeactivate: () =>
                                _handleDeactivate(context, controller),
                            onReactivate: () =>
                                _handleReactivate(context, controller),
                          ),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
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

  Widget _buildSliverAppBar(
    BuildContext context,
    ClientProfileState state,
    ClientProfileController controller,
  ) {
    final client = state.client!;
    return SliverAppBar(
      automaticallyImplyLeading: false,
      // Taller with large text so the name and status still fit.
      expandedHeight:
          136 + 64 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2.5),
      pinned: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      foregroundColor: Theme.of(context).colorScheme.onSurface,
      flexibleSpace: FlexibleSpaceBar(
        background: _ProfileHeader(client: client),
        collapseMode: CollapseMode.parallax,
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh client profile',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: controller.refresh,
        ),
        const TopBackButton(),
      ],
    );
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reactivate Account'),
        content: const Text(
          'Are you sure you want to reactivate this client\'s account?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reactivate'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.reactivateClient();
    }
  }
}

// ── Sections ────────────────────────────────────────────────────────────────

class _ProfileHeader extends StatelessWidget {
  final ClientEntity client;
  const _ProfileHeader({required this.client});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.surface,
            colors.primaryContainer.withValues(alpha: 0.7),
          ],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 60, 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: 34,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    client.initials,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: colors.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Text(
                        client.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    StatusBadge(status: client.status, large: true),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeactivationNotice extends StatelessWidget {
  final ClientEntity client;
  const _DeactivationNotice({required this.client});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = fitToneColors(context, FitTone.danger);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: FitCard(
        color: tone.background,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.block_rounded, color: tone.foreground, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Account Deactivated',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tone.foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (client.deactivationReason != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Reason: ${client.deactivationReason}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tone.foreground,
                        height: 1.5,
                      ),
                    ),
                  ],
                  if (client.deactivatedAt != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Deactivated on: ${DateFormat('dd MMM yyyy').format(client.deactivatedAt!)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tone.foreground,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonalInfoSection extends StatelessWidget {
  final ClientEntity client;
  const _PersonalInfoSection({required this.client});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Personal Information',
      icon: Icons.person_outline_rounded,
      children: [
        _InfoRow('Email', client.email, Icons.email_outlined),
        _InfoRow('Phone', client.phone, Icons.phone_outlined),
        _InfoRow(
          'Gender',
          client.gender.name[0].toUpperCase() + client.gender.name.substring(1),
          Icons.wc_rounded,
        ),
        _InfoRow(
          'Date of Birth',
          client.dateOfBirth == null
              ? 'Not provided'
              : '${DateFormat('dd MMM yyyy').format(client.dateOfBirth!)} (${client.age} yrs)',
          Icons.cake_outlined,
        ),
        _InfoRow('Address', client.address, Icons.location_on_outlined),
        _InfoRow(
          'Member Since',
          DateFormat('dd MMM yyyy').format(client.joinDate),
          Icons.calendar_today_outlined,
        ),
      ],
    );
  }
}

class _PackageSection extends StatelessWidget {
  final ClientEntity client;
  const _PackageSection({required this.client});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Current Package',
      icon: Icons.inventory_2_outlined,
      children: [
        _InfoRow('Package', client.packageName, Icons.inventory_2_outlined),
        if (client.packageStatus case final status?)
          _InfoRow(
            'Membership status',
            status[0].toUpperCase() + status.substring(1),
            Icons.schedule_outlined,
          ),
      ],
    );
  }
}

class _OnboardingSection extends StatelessWidget {
  final ClientEntity client;
  const _OnboardingSection({required this.client});

  @override
  Widget build(BuildContext context) {
    final progress = client.onboardingProgress;
    if (progress == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _SectionCard(
      title: 'Onboarding Progress',
      icon: Icons.timeline_rounded,
      children: [
        LinearProgressIndicator(
          value: progress.total == 0
              ? 0
              : progress.completedCount / progress.total,
          minHeight: 6,
          borderRadius: BorderRadius.circular(6),
        ),
        const SizedBox(height: 12),
        for (final step in progress.steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(
                  switch (step.state) {
                    OnboardingStepState.completed => Icons.check_circle_rounded,
                    OnboardingStepState.inProgress => Icons.pending_rounded,
                    OnboardingStepState.notStarted =>
                      Icons.radio_button_unchecked_rounded,
                    OnboardingStepState.locked => Icons.lock_outline_rounded,
                  },
                  size: 18,
                  color: step.state == OnboardingStepState.completed
                      ? colors.primary
                      : colors.outline,
                ),
                const SizedBox(width: 8),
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
    final hasDietitian = client.assignedDietitianId.isNotEmpty;
    return _SectionCard(
      title: 'Dietitian assignment',
      icon: Icons.medical_services_outlined,
      children: [
        Text(
          client.dietitianLabel,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (!client.isActive) ...[
          const SizedBox(height: 4),
          Text(
            'The assignment takes effect when the account is reactivated.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: !state.isAssigning && !state.isDeactivating
                ? onAssign
                : null,
            icon: state.isAssigning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.assignment_ind_outlined),
            label: Text(
              state.isAssigning
                  ? 'Saving assignment…'
                  : hasDietitian
                  ? 'Change dietitian'
                  : 'Assign dietitian',
            ),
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
        width: 360,
        child: dietitians.when(
          loading: () => const FitLoadingState(label: 'Loading dietitians'),
          error: (error, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(switch (error) {
                StaffAccountFailure(:final message) => message,
                ClientAssignmentFailure(:final message) => message,
                _ => 'Unable to load dietitians.',
              }),
              TextButton(
                onPressed: () => ref.invalidate(activeDietitiansProvider),
                child: const Text('Try again'),
              ),
            ],
          ),
          data: (options) => options.isEmpty
              ? const Text('No active dietitians are available.')
              : Column(
                  children: [
                    for (final option in options)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(option.dietitian.displayName),
                        subtitle: option.clientCountLabel == null
                            ? null
                            : Text(option.clientCountLabel!),
                        selected:
                            option.dietitian.uid == client.assignedDietitianId,
                        trailing:
                            option.dietitian.uid == client.assignedDietitianId
                            ? const Icon(
                                Icons.check,
                                semanticLabel: 'Currently assigned',
                              )
                            : null,
                        onTap:
                            option.dietitian.uid == client.assignedDietitianId
                            ? null
                            : () => Navigator.pop(context, option.dietitian),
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

class _PaymentSummarySection extends StatelessWidget {
  final ClientEntity client;
  const _PaymentSummarySection({required this.client});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Payment Summary',
      icon: Icons.account_balance_wallet_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: _SummaryCard(
                label: 'Total Paid',
                value: 'Rs. ${client.totalAmountPaid.toStringAsFixed(0)}',
                tone: FitTone.success,
                icon: Icons.check_circle_outline_rounded,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryCard(
                label: 'Outstanding',
                value: 'Rs. ${client.outstandingAmount.toStringAsFixed(0)}',
                tone: client.outstandingAmount > 0
                    ? FitTone.danger
                    : FitTone.neutral,
                icon: Icons.pending_outlined,
              ),
            ),
          ],
        ),
        if (client.lastPaymentDate != null) ...[
          const SizedBox(height: 10),
          _InfoRow(
            'Last Payment',
            DateFormat('dd MMM yyyy').format(client.lastPaymentDate!),
            Icons.payment_rounded,
          ),
        ],
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final FitTone tone;
  final IconData icon;

  const _SummaryCard({
    required this.label,
    required this.value,
    required this.tone,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = fitToneColors(context, tone);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: colors.foreground),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentHistorySection extends StatelessWidget {
  final ClientEntity client;
  const _PaymentHistorySection({required this.client});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Payment History',
      icon: Icons.history_rounded,
      children: [
        if (client.paymentHistory.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No payment records.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          ...client.paymentHistory.asMap().entries.map((entry) {
            final i = entry.key;
            final payment = entry.value;
            return PaymentHistoryTile(
              key: ValueKey('payment_history_${payment.id}'),
              payment: payment,
              isLast: i == client.paymentHistory.length - 1,
              onTap: payment.isPaymentRecord
                  ? () => context.pushNamed(
                      AppRoutes.paymentDetailsName,
                      pathParameters: {'id': payment.id},
                    )
                  : null,
            );
          }),
      ],
    );
  }
}

class _PackageHistorySection extends StatelessWidget {
  final ClientEntity client;
  const _PackageHistorySection({required this.client});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Package History',
      icon: Icons.swap_horiz_rounded,
      children: client.packageHistory.map((entry) {
        final isCurrent = entry.endDate == null;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          entry.packageName,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                color: isCurrent
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                fontWeight: isCurrent
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                        ),
                        if (isCurrent) const StatusChip(label: 'Current'),
                      ],
                    ),
                    Text(
                      isCurrent
                          ? 'Since ${DateFormat('dd MMM yyyy').format(entry.startDate)}'
                          : '${DateFormat('dd MMM yyyy').format(entry.startDate)} – ${DateFormat('dd MMM yyyy').format(entry.endDate!)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _AuditSection extends StatelessWidget {
  final ClientProfileState state;
  const _AuditSection({required this.state});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Admin Activity',
      icon: Icons.admin_panel_settings_outlined,
      children: state.auditLogs.asMap().entries.map((entry) {
        return AuditLogTile(
          log: entry.value,
          isLast: entry.key == state.auditLogs.length - 1,
        );
      }).toList(),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final ClientProfileState state;
  final VoidCallback onDeactivate;
  final VoidCallback onReactivate;

  const _ActionButton({
    required this.state,
    required this.onDeactivate,
    required this.onReactivate,
  });

  @override
  Widget build(BuildContext context) {
    if (state.isDeactivating) {
      return const Center(child: CircularProgressIndicator());
    }
    final isActive = state.client?.isActive ?? false;
    if (isActive) {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: state.isAssigning ? null : onDeactivate,
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          icon: const Icon(Icons.block_rounded),
          label: const Text('Deactivate Account'),
        ),
      );
    } else {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: state.isAssigning ? null : onReactivate,
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          icon: const Icon(Icons.check_circle_outline_rounded),
          label: const Text('Reactivate Account'),
        ),
      );
    }
  }
}

// ── Shared layout widgets ────────────────────────────────────────────────────

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return FitCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                IconBadge(icon: icon, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Divider(indent: 16, endIndent: 16, height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _InfoRow(this.label, this.value, this.icon);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // The label sits above the value so long values and large text never
    // squeeze into a fixed-width column.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: colors.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
