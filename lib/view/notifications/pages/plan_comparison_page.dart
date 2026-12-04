import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/diet_plan_comparison.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/authorization/diet_plan_versions.dart';
import '../../../widgets/loading_message.dart';
import '../../routes/route_access_gate.dart';
import '../../theme/app_theme.dart';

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
  return (
    versions: versions,
    changes: compareDietPlanVersions(versions.first, versions.last),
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
      appBar: AppBar(title: const Text('Plan Comparison')),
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
                    error: (_, _) => Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            const Text(
                              'One or both saved versions are unavailable.',
                              textAlign: TextAlign.center,
                            ),
                            TextButton(
                              onPressed: () => ref.invalidate(request),
                              child: const Text('Try Again'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    data: (comparison) => ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final (index, version)
                            in comparison.versions.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Card(
                              child: ListTile(
                                title: Text(
                                  '${index == 0 ? 'Older' : 'Newer'} · Version ${version['version']}',
                                ),
                                subtitle: Text(
                                  dietPlanVersionDateLabel(version),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        if (comparison.changes.isEmpty)
                          const ListTile(
                            title: Text(
                              'No differences between these versions.',
                            ),
                          )
                        else
                          for (final kind in DietPlanChangeKind.values)
                            _ChangeSection(
                              kind: kind,
                              changes: comparison.changes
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

class _ChangeSection extends StatelessWidget {
  const _ChangeSection({required this.kind, required this.changes});

  final DietPlanChangeKind kind;
  final List<DietPlanChange> changes;

  @override
  Widget build(BuildContext context) {
    final (title, icon, color) = switch (kind) {
      DietPlanChangeKind.added => (
        'Added items',
        Icons.add_circle_outline,
        AppColors.success,
      ),
      DietPlanChangeKind.removed => (
        'Removed items',
        Icons.remove_circle_outline,
        AppColors.error,
      ),
      DietPlanChangeKind.changed => (
        'Changed items',
        Icons.edit_outlined,
        AppColors.warning,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Column(
          children: [
            ListTile(
              leading: Icon(icon, color: color),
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
                  title: Text(change.label),
                  subtitle: Text(switch (kind) {
                    DietPlanChangeKind.added => change.after!,
                    DietPlanChangeKind.removed => change.before!,
                    DietPlanChangeKind.changed =>
                      'Before: ${change.before}\nAfter: ${change.after}',
                  }),
                ),
              ],
          ],
        ),
      ),
    );
  }
}
