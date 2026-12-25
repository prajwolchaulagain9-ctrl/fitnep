import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/dietitians/dietitian_task_summary.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/dietitian/dietitian_task_summary_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The dietitian's finished work, for today or this month, and what is still
/// open now. The two are shown apart and never as a percentage: open work is
/// not a share of the finished work.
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
                data: (value) =>
                    _finished(_month ? value?.thisMonth : value?.today),
              ),
              const Divider(height: AppSpacing.xl),
              FitDetailRow(
                key: const Key('dietitian_home_open_tasks'),
                icon: Icons.pending_actions_outlined,
                label: 'Still open now',
                value: widget.openLoading
                    ? 'Loading…'
                    : widget.openTasks == null
                    ? '—'
                    : '${widget.openTasks}',
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _finished(CompletedTasks? done) => [
    for (final (key, icon, label, count) in [
      (
        'intakes',
        Icons.assignment_turned_in_outlined,
        'Intake forms reviewed',
        done?.intakeReviews,
      ),
      (
        'consultations',
        Icons.event_available_outlined,
        'Consultations completed',
        done?.consultations,
      ),
      (
        'follow_ups',
        Icons.task_alt_rounded,
        'Follow-ups completed',
        done?.followUps,
      ),
      (
        'plans',
        Icons.outbox_outlined,
        'Diet plans sent for review',
        done?.plansSubmitted,
      ),
    ])
      FitDetailRow(
        key: Key('dietitian_home_done_$key'),
        icon: icon,
        label: label,
        value: count == null ? '—' : '$count',
      ),
  ];
}
