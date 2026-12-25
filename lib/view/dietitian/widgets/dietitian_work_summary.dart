import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/dietitians/dietitian_task_summary.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_task_summary_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import 'activity_ring.dart';

/// The dietitian's finished work, for today or this month, and what is still
/// open now. The ring divides the finished work between its four kinds. Open
/// work stays apart from it and there is no percentage: open work is not a share
/// of the finished work.
class DietitianWorkSummary extends ConsumerStatefulWidget {
  const DietitianWorkSummary({
    required this.openTasks,
    required this.openLoading,
    super.key,
  });

  /// Everything still waiting for the dietitian, or null when a part of it
  /// could not be loaded.
  final int? openTasks;
  final bool openLoading;

  @override
  ConsumerState<DietitianWorkSummary> createState() =>
      _DietitianWorkSummaryState();
}

class _DietitianWorkSummaryState extends ConsumerState<DietitianWorkSummary> {
  bool _month = false;

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(dietitianTaskSummaryProvider);
    return Column(
      key: const Key('dietitian_home_work_summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(
          title: 'Your work',
          subtitle: 'Days and months follow Nepal time',
        ),
        const SizedBox(height: AppSpacing.md),
        FitCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Today')),
                  ButtonSegment(value: true, label: Text('This month')),
                ],
                selected: {_month},
                onSelectionChanged: (choice) =>
                    setState(() => _month = choice.single),
              ),
              const SizedBox(height: AppSpacing.md),
              ...summary.when(
                skipError: false,
                loading: () => const [
                  Center(
                    child: FitSpinner(
                      size: AppSpacing.xl,
                      semanticsLabel: 'Loading your finished work',
                    ),
                  ),
                ],
                error: (error, _) => [
                  FitInlineError(
                    message: friendlyErrorMessage(
                      error,
                      action: 'load your finished work',
                    ),
                    retryKey: const Key('dietitian_home_work_retry'),
                    onRetry: () => ref.invalidate(dietitianTaskSummaryProvider),
                  ),
                ],
                data: (value) => [
                  _FinishedWork(
                    done: _month ? value?.thisMonth : value?.today,
                    period: _month ? 'this month' : 'today',
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              _StillOpen(count: widget.openTasks, loading: widget.openLoading),
            ],
          ),
        ),
      ],
    );
  }
}

/// The ring with the four counts beside it, or below it on a phone.
class _FinishedWork extends StatelessWidget {
  const _FinishedWork({required this.done, required this.period});

  /// The width the ring and two columns of counts need at normal text size.
  static const double _sideBySideWidth = 440;

  final CompletedTasks? done;
  final String period;

  @override
  Widget build(BuildContext context) {
    final done = this.done;
    final kinds = [
      (
        key: 'intakes',
        icon: Icons.assignment_turned_in_outlined,
        tone: FitTone.success,
        label: 'Intake reviews',
        spoken: 'Intake reviews',
        count: done?.intakeReviews,
      ),
      (
        key: 'consultations',
        icon: Icons.event_available_outlined,
        tone: FitTone.info,
        label: 'Consultations',
        spoken: 'Consultations',
        count: done?.consultations,
      ),
      (
        key: 'follow_ups',
        icon: Icons.task_alt_rounded,
        tone: FitTone.warning,
        label: 'Follow-ups',
        spoken: 'Follow-ups',
        count: done?.followUps,
      ),
      (
        key: 'plans',
        icon: Icons.outbox_outlined,
        tone: FitTone.review,
        label: 'Diet plans sent',
        spoken: 'Diet plans sent for review',
        count: done?.plansSubmitted,
      ),
    ];
    final caption = done?.total == 1 ? 'Activity' : 'Activities';
    final ring = ActivityRing(
      key: const Key('dietitian_home_activity_ring'),
      shares: done == null
          ? activityShares(0, 0, 0, 0)
          : activityShares(
              done.intakeReviews,
              done.consultations,
              done.followUps,
              done.plansSubmitted,
            ),
      tones: [for (final kind in kinds) kind.tone],
      value: done == null ? '—' : '${done.total}',
      caption: caption,
      semanticLabel: done == null
          ? 'Finished $period: not available'
          : 'Finished $period: ${done.total} ${caption.toLowerCase()}',
    );
    final counts = FitTileGrid(
      twoColumnWidth: 240,
      children: [
        for (final kind in kinds)
          _ActivityCount(
            key: Key('dietitian_home_done_${kind.key}'),
            icon: kind.icon,
            tone: kind.tone,
            label: kind.label,
            spoken: kind.spoken,
            count: kind.count,
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final growth = MediaQuery.textScalerOf(context).scale(1);
        if (constraints.maxWidth < _sideBySideWidth * growth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.lg,
            children: [
              Center(child: ring),
              counts,
            ],
          );
        }
        return Row(
          spacing: AppSpacing.xxl,
          children: [
            ring,
            Expanded(child: counts),
          ],
        );
      },
    );
  }
}

/// One kind of finished work: its icon in the colour of its ring segment, the
/// count and the name.
class _ActivityCount extends StatelessWidget {
  const _ActivityCount({
    required this.icon,
    required this.tone,
    required this.label,
    required this.spoken,
    required this.count,
    super.key,
  });

  final IconData icon;
  final FitTone tone;
  final String label;

  /// The full name, for screen readers.
  final String spoken;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: '$spoken: ${count ?? 'not available'}',
      excludeSemantics: true,
      child: Row(
        spacing: AppSpacing.sm,
        children: [
          IconBadge(icon: icon, tone: tone, size: AppSizes.badgeSmall),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // On the narrowest phones a little smaller, never broken up.
                for (final (text, style) in [
                  (count == null ? '—' : '$count', theme.textTheme.titleMedium),
                  (label, theme.textTheme.bodySmall),
                ])
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(text, softWrap: false, style: style),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What still waits for the dietitian. It is always the current figure, for
/// either period, and is marked only while something is open.
class _StillOpen extends StatelessWidget {
  const _StillOpen({required this.count, required this.loading});

  final int? count;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waiting = !loading && (count ?? 0) > 0;
    final colors = fitToneColors(
      context,
      waiting ? FitTone.warning : FitTone.neutral,
    );
    return MergeSemantics(
      child: Container(
        key: const Key('dietitian_home_open_tasks'),
        padding: AppLayout.panelPadding,
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: AppRadius.medium,
        ),
        child: Row(
          spacing: AppSpacing.md,
          children: [
            Icon(
              Icons.pending_actions_outlined,
              size: AppSizes.icon,
              color: colors.foreground,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Still open',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    loading
                        ? 'Loading…'
                        : switch (count) {
                            null => 'Some tasks could not be loaded',
                            0 => 'Nothing is waiting for you now',
                            _ => 'Waiting for you now',
                          },
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (!loading)
              Text(
                count == null ? '—' : '$count',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.foreground,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
