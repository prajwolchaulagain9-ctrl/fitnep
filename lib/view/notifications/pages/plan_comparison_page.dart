import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/diet_plan_comparison.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/authorization/diet_plan_versions.dart';
import '../../../widgets/loading_message.dart';
import '../../routes/route_access_gate.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

String dietPlanVersionDateLabel(Map<String, dynamic> version) {
  final date = dietPlanVersionSavedAt(version);
  return date == null
      ? 'Date not recorded'
      : DateFormat.yMMMMd().format(date.toLocal());
}

final _comparisonProvider = FutureProvider.autoDispose.family((
  ref,
  ({String planId, int older, int newer}) request,
) async {
  final repository = ref.watch(authorizationRepositoryProvider);
  final versions = await Future.wait([
    fetchDietPlanVersion(repository, request.planId, request.older),
    fetchDietPlanVersion(repository, request.planId, request.newer),
  ]);
  final olderVersion = versions.first;
  final newerVersion = versions.last;
  if (olderVersion['client_id'] != null &&
      newerVersion['client_id'] != null &&
      olderVersion['client_id'] != newerVersion['client_id']) {
    throw const FormatException(
      'These saved versions belong to different clients.',
    );
  }
  for (final version in versions) {
    for (final key in const ['id', 'plan_id']) {
      final value = version[key];
      if (value != null && value != request.planId) {
        throw const FormatException(
          'The saved versions belong to another plan.',
        );
      }
    }
  }
  return (
    versions: versions,
    comparison: compareDietPlanVersionsDetailed(olderVersion, newerVersion),
  );
}, retry: (retryCount, error) => null);

class PlanComparisonPage extends ConsumerWidget {
  const PlanComparisonPage({
    super.key,
    required this.planId,
    required this.older,
    required this.newer,
  }) : assert(older < newer);

  final String planId;
  final int older;
  final int newer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final request = _comparisonProvider((
      planId: planId,
      older: older,
      newer: newer,
    ));
    final allowed =
        ref.watch(routeSessionProvider).value?.role == FitNepRole.dietitian;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Plan Comparison'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: !allowed
            ? const Center(
                child: Text('Only dietitians can compare plan versions.'),
              )
            : ref
                  .watch(request)
                  .when(
                    loading: () => const LoadingMessage(
                      message: 'Loading saved plan versions...',
                    ),
                    error: (_, _) => FitErrorState(
                      title: 'Versions unavailable',
                      message: 'One or both saved versions are unavailable.',
                      onRetry: () => ref.invalidate(request),
                    ),
                    data: (comparison) => ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final (index, version)
                            in comparison.versions.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _VersionSummaryCard(
                              label: index == 0 ? 'Older' : 'Newer',
                              version: version,
                            ),
                          ),
                        const SizedBox(height: 8),
                        if (comparison.comparison.changes.isEmpty)
                          const ListTile(
                            title: Text(
                              'No differences between these versions.',
                            ),
                          ),
                        for (final kind in const [
                          DietPlanChangeKind.added,
                          DietPlanChangeKind.removed,
                          DietPlanChangeKind.changed,
                          DietPlanChangeKind.unchanged,
                        ])
                          _ChangeSection(
                            kind: kind,
                            changes: kind == DietPlanChangeKind.unchanged
                                ? comparison.comparison.unchanged
                                : comparison.comparison.changes
                                      .where((change) => change.kind == kind)
                                      .toList(),
                          ),
                      ],
                    ),
                  ),
      ),
    );
  }
}

class _VersionSummaryCard extends StatelessWidget {
  const _VersionSummaryCard({required this.label, required this.version});

  final String label;
  final Map<String, dynamic> version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = version['status'];
    final savedBy = version['saved_by_name'];
    final reason = version['revision_reason'];
    return Card(
      child: ListTile(
        title: Text('$label \u00b7 Version ${version['version']}'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(dietPlanVersionDateLabel(version)),
            if (status is String && status.trim().isNotEmpty)
              Text('Status: ${status.trim()}'),
            if (savedBy is String && savedBy.trim().isNotEmpty)
              Text('Saved by: ${savedBy.trim()}'),
            if (reason is String && reason.trim().isNotEmpty)
              Text(
                'Reason for revision: ${reason.trim()}',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}

class _ChangeSection extends StatelessWidget {
  const _ChangeSection({required this.kind, required this.changes});

  final DietPlanChangeKind kind;
  final List<DietPlanChange> changes;

  @override
  Widget build(BuildContext context) {
    final (title, icon, tone) = switch (kind) {
      DietPlanChangeKind.added => (
        'Added items',
        Icons.add_circle_outline,
        FitTone.success,
      ),
      DietPlanChangeKind.removed => (
        'Removed items',
        Icons.remove_circle_outline,
        FitTone.danger,
      ),
      DietPlanChangeKind.changed => (
        'Changed items',
        Icons.edit_outlined,
        FitTone.warning,
      ),
      DietPlanChangeKind.unchanged => (
        'Unchanged items',
        Icons.check_circle_outline,
        FitTone.info,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Column(
          children: [
            ListTile(
              leading: IconBadge(icon: icon, tone: tone, size: 36),
              title: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (changes.isEmpty)
              const ListTile(title: Text('None'))
            else
              for (final change in changes) ...[
                const Divider(),
                ListTile(
                  dense: true,
                  title: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(change.label),
                      _ChangeBadge(label: kind.label, tone: tone),
                      if (change.category != DietPlanChangeCategory.plan)
                        Text(
                          change.category.label,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                    ],
                  ),
                  subtitle: Text(switch (kind) {
                    DietPlanChangeKind.added => change.after!,
                    DietPlanChangeKind.removed => change.before!,
                    DietPlanChangeKind.changed =>
                      'Before: ${change.before}\nAfter: ${change.after}',
                    DietPlanChangeKind.unchanged => change.after ?? 'Unchanged',
                  }),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _ChangeBadge extends StatelessWidget {
  const _ChangeBadge({required this.label, required this.tone});

  final String label;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      FitTone.success => Theme.of(context).colorScheme.primary,
      FitTone.danger => Theme.of(context).colorScheme.error,
      FitTone.warning => const Color(0xFF9A5B00),
      _ => Theme.of(context).colorScheme.secondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}
