import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/admin/package_history_entity.dart';
import '../../../viewmodel/admin/package_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

class PackageHistoryPage extends ConsumerWidget {
  const PackageHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(packageHistoryControllerProvider);
    final controller = ref.read(packageHistoryControllerProvider.notifier);
    return Scaffold(
      appBar: FitAppBar(
        title: 'Package history',
        subtitle: '${state.history.length} changes recorded',
        actions: [
          IconButton(
            tooltip: 'Refresh history',
            onPressed: state.isLoading ? null : controller.refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _PackageHistoryBody(state: state, onRefresh: controller.refresh),
    );
  }
}

class _PackageHistoryBody extends StatelessWidget {
  final PackageHistoryState state;
  final Future<void> Function() onRefresh;

  const _PackageHistoryBody({required this.state, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final history = state.history;
    if (history.isEmpty) {
      if (state.isLoading) {
        return const FitLoadingState(label: 'Loading package history');
      }
      if (state.errorMessage case final message?) {
        return FitErrorState(
          icon: Icons.cloud_off_rounded,
          title: 'Failed to load package history',
          message: message,
          onRetry: onRefresh,
        );
      }
      return const FitEmptyState(
        icon: Icons.history_rounded,
        title: 'No package changes yet',
        message: 'Package creation and changes will appear here.',
      );
    }
    return FitPageList.builder(
      onRefresh: onRefresh,
      itemCount: history.length,
      itemBuilder: (context, index) =>
          _PackageHistoryCard(history: history[index]),
    );
  }
}

class _PackageHistoryCard extends StatelessWidget {
  final PackageHistoryEntity history;

  const _PackageHistoryCard({required this.history});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changes = _changes(history);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.md,
            children: [
              IconBadge(
                icon: _actionIcon(history.action),
                tone: _actionTone(history.action),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacing.hairline,
                  children: [
                    Text(
                      history.action.label,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(history.packageName, style: theme.textTheme.bodyLarge),
                    Text(
                      formatDateTime(history.changedAt.toLocal()),
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      'By ${history.adminName}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (changes.isNotEmpty) const Divider(height: 1),
          for (final change in changes) _ChangeRow(change: change),
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  final _DisplayChange change;

  const _ChangeRow({required this.change});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.xs,
    children: [
      Text(change.label, style: Theme.of(context).textTheme.titleSmall),
      if (change.previous case final previous?)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            Expanded(
              child: _ValueBox(label: 'Previous', value: previous),
            ),
            Expanded(
              child: _ValueBox(label: 'New', value: change.current),
            ),
          ],
        )
      else
        _ValueBox(label: 'New value', value: change.current),
    ],
  );
}

class _ValueBox extends StatelessWidget {
  final String label;
  final String value;

  const _ValueBox({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: AppRadius.small,
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelSmall),
            Text(value, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _DisplayChange {
  final String label;
  final String? previous;
  final String current;

  const _DisplayChange({
    required this.label,
    required this.previous,
    required this.current,
  });
}

List<_DisplayChange> _changes(PackageHistoryEntity history) {
  const fieldLabels = <String, String>{
    'name': 'Package name',
    'price': 'Price',
    'duration_months': 'Duration',
    'feature_description': 'Features',
    'is_active': 'Status',
  };
  final fields = <String>{
    ...?history.previousValues?.keys,
    ...history.newValues.keys,
  };
  return fieldLabels.keys
      .where(fields.contains)
      .map(
        (field) => _DisplayChange(
          label: fieldLabels[field]!,
          previous: history.previousValues?.containsKey(field) == true
              ? _formatValue(field, history.previousValues![field])
              : null,
          current: _formatValue(field, history.newValues[field]),
        ),
      )
      .toList(growable: false);
}

String _formatValue(String field, Object? value) {
  if (field == 'price' && value is num) return formatMoney(value);
  if (field == 'duration_months') {
    if (value == null) return 'Goal-based';
    if (value is num) {
      final months = value.toInt();
      return '$months ${months == 1 ? 'month' : 'months'}';
    }
  }
  if (field == 'is_active' && value is bool) {
    return value ? 'Active' : 'Inactive';
  }
  return value?.toString() ?? 'Not set';
}

FitTone _actionTone(PackageHistoryAction action) => switch (action) {
  PackageHistoryAction.created => FitTone.info,
  PackageHistoryAction.updated => FitTone.brand,
  PackageHistoryAction.activated => FitTone.success,
  PackageHistoryAction.deactivated => FitTone.danger,
};

IconData _actionIcon(PackageHistoryAction action) => switch (action) {
  PackageHistoryAction.created => Icons.add_box_outlined,
  PackageHistoryAction.updated => Icons.edit_outlined,
  PackageHistoryAction.activated => Icons.check_circle_outline_rounded,
  PackageHistoryAction.deactivated => Icons.block_rounded,
};
