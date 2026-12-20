import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/admin/package_entity.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/admin/package_management_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../packages/widgets/package_card_header.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';

class PackageManagementPage extends ConsumerWidget {
  const PackageManagementPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(packageManagementControllerProvider);
    final controller = ref.read(packageManagementControllerProvider.notifier);

    return Scaffold(
      appBar: FitAppBar(
        title: 'Package management',
        actions: [
          IconButton(
            tooltip: 'Package approvals',
            onPressed: () => context.push(AppRoutes.adminPackageApprovals),
            icon: const Icon(Icons.verified_outlined),
          ),
          IconButton(
            key: const Key('package_history_button'),
            tooltip: 'Package history',
            onPressed: () => context.push(AppRoutes.adminPackageHistory),
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            tooltip: 'Refresh packages',
            onPressed: state.isLoading ? null : controller.refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: state.isCreating
            ? null
            : () async {
                final packageName = await context.push<String>(
                  AppRoutes.adminCreatePackage,
                );
                if (packageName != null && context.mounted) {
                  ScaffoldMessenger.of(context).showMessage(
                    '$packageName was created.',
                    tone: FitTone.success,
                  );
                }
              },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Create package'),
      ),
      body: _PackageListBody(state: state, onRefresh: controller.refresh),
    );
  }
}

class _PackageListBody extends StatelessWidget {
  final PackageManagementState state;
  final Future<void> Function() onRefresh;

  const _PackageListBody({required this.state, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final packages = state.packages;
    if (packages.isEmpty) {
      if (state.isLoading) {
        return const FitLoadingState(label: 'Loading packages...');
      }
      if (state.errorMessage case final message?) {
        return FitErrorState(
          icon: Icons.cloud_off_rounded,
          title: 'Failed to load packages',
          message: message,
          onRetry: onRefresh,
        );
      }
      return const FitEmptyState(
        icon: Icons.inventory_2_outlined,
        title: 'No packages yet',
        message: 'Create the first fitness package for FitNep customers.',
      );
    }
    return FitPageList.builder(
      onRefresh: onRefresh,
      hasFab: true,
      itemCount: packages.length,
      itemBuilder: (context, index) => _PackageCard(package: packages[index]),
    );
  }
}

class _PackageCard extends ConsumerWidget {
  final PackageEntity package;

  const _PackageCard({required this.package});

  Future<void> _edit(BuildContext context) async {
    final updated = await context.push<PackageEntity>(
      AppRoutes.adminEditPackage(package.id),
      extra: package,
    );
    if (updated != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showMessage('${updated.name} was updated.', tone: FitTone.success);
    }
  }

  Future<void> _toggleActive(
    BuildContext context,
    PackageManagementController controller,
  ) async {
    final willDeactivate = package.isActive;
    final confirmed = await confirmAction(
      context,
      title: willDeactivate ? 'Deactivate package?' : 'Reactivate package?',
      message: willDeactivate
          ? 'Customers will no longer see "${package.name}" in the package '
                'list. Existing purchases will remain intact.'
          : 'Customers will be able to see and purchase "${package.name}" '
                'again.',
      confirmLabel: willDeactivate ? 'Deactivate' : 'Reactivate',
      destructive: willDeactivate,
    );
    if (!confirmed || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await controller.setPackageActiveStatus(
        id: package.id,
        isActive: !package.isActive,
      );
      if (!context.mounted) return;
      messenger.showMessage(
        willDeactivate
            ? '${package.name} was deactivated.'
            : '${package.name} was reactivated.',
        tone: FitTone.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      messenger.showMessage(
        friendlyErrorMessage(error, action: 'update the package'),
        tone: FitTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(packageManagementControllerProvider.notifier);
    final isSaving = ref.watch(
      packageManagementControllerProvider.select((s) => s.isSaving),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final months = package.durationMonths;
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          // Inactive packages are marked by their status pill rather than
          // faded, so their text keeps full contrast.
          PackageCardHeader(
            packageName: package.name,
            active: package.isActive,
            subtitle: Text(
              months == null
                  ? 'Goal-based'
                  : '$months ${months == 1 ? 'month' : 'months'}',
              style: theme.textTheme.bodySmall,
            ),
            trailing: StatusChip(
              label: package.isActive ? 'Active' : 'Inactive',
              tone: catalogueStatusTone(active: package.isActive),
            ),
          ),
          Text(
            formatMoney(package.price),
            style: theme.textTheme.titleLarge?.copyWith(color: colors.primary),
          ),
          Text(
            package.featureDescription,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          FitButtonRow(
            children: [
              TextButton.icon(
                style: package.isActive
                    ? TextButton.styleFrom(foregroundColor: colors.error)
                    : null,
                onPressed: isSaving
                    ? null
                    : () => _toggleActive(context, controller),
                icon: Icon(
                  package.isActive
                      ? Icons.block_rounded
                      : Icons.check_circle_outline_rounded,
                ),
                label: Text(package.isActive ? 'Deactivate' : 'Reactivate'),
              ),
              OutlinedButton.icon(
                onPressed: isSaving ? null : () => _edit(context),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
