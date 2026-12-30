import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/health_data_record.dart';
import '../../../model/client/step_goal.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/client/step_goal_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/client_health_data.dart';
import '../../../viewmodel/client/step_goal.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import 'nepal_day_refresher.dart';

/// The client's daily step goal and today's steps against it. Without step
/// data it shows the goal alone, never 0%. Steps are never typed in.
class StepGoalCard extends ConsumerWidget {
  const StepGoalCard({required this.clientId, required this.today, super.key});

  final String clientId;
  final AsyncValue<HealthDataToday> today;

  static const cardKey = Key('client_step_goal');
  static const progressKey = Key('client_step_goal_progress');
  static const editKey = Key('client_step_goal_edit');
  static const fieldKey = Key('client_step_goal_field');
  static const saveKey = Key('client_step_goal_save');

  Future<void> _edit(BuildContext context, WidgetRef ref, StepGoal goal) async {
    final saved = await showFitSheet<StepGoal>(
      context,
      builder: (_) => _StepGoalSheet(clientId: clientId, goal: goal),
    );
    if (!context.mounted) return;
    // Also after a cancelled or refused change, which may be out of date.
    ref.invalidate(stepGoalProvider(clientId));
    if (saved == null) return;
    ScaffoldMessenger.of(context)
        .showMessage('Step goal saved.', tone: FitTone.success);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = stepGoalProvider(clientId);
    return NepalDayRefresher(
      onRefresh: () {
        ref.invalidate(provider);
        ref.invalidate(healthDataRecordsProvider);
      },
      child: FitCard(
        key: cardKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            Text(
              'Daily step goal',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...ref
                .watch(provider)
                .when(
                  loading: () => const [FitLoadingState()],
                  error: (error, _) => [
                    FitInlineError(
                      message: friendlyErrorMessage(
                        error,
                        action: 'load your step goal',
                      ),
                      onRetry:
                          error is AuthorizationRequestFailure &&
                              error.isAccessDenied
                          ? null
                          : () => ref.invalidate(provider),
                    ),
                  ],
                  data: (goal) => [
                    if (goal.goalSteps case final steps?)
                      _GoalProgress(goalSteps: steps, today: today)
                    else
                      const _Muted(
                        'You have not set a goal yet. Choose how many steps '
                        'you want to walk each day.',
                      ),
                    OutlinedButton.icon(
                      key: editKey,
                      onPressed: () => unawaited(_edit(context, ref, goal)),
                      icon: const Icon(Icons.flag_outlined),
                      label: Text(
                        goal.goalSteps == null ? 'Set goal' : 'Change goal',
                      ),
                    ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _GoalProgress extends StatelessWidget {
  const _GoalProgress({required this.goalSteps, required this.today});

  final int goalSteps;
  final AsyncValue<HealthDataToday> today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = today.hasError ? null : today.value;
    final steps = data?.totalSteps;
    if (data == null || steps == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.xxs,
        children: [
          Text(
            '${formatCount(goalSteps)} steps a day',
            style: theme.textTheme.titleLarge,
          ),
          _Muted(
            today.hasError
                ? 'Your steps could not be loaded, so there is no progress '
                      'to show.'
                : data == null
                ? 'Loading your steps…'
                : 'No step data yet. Your progress appears here when FitNep '
                      'has steps for today.',
          ),
        ],
      );
    }
    final progress = StepGoalProgress(steps: steps, goalSteps: goalSteps);
    final status = !progress.reached
        ? '${formatCount(progress.remaining)} '
              '${progress.remaining == 1 ? 'step' : 'steps'} to go'
        : progress.extra == 0
        ? 'Goal reached'
        : 'Goal reached, ${formatCount(progress.extra)} extra';
    // Wraps at narrow widths and large text instead of overflowing.
    return Wrap(
      key: StepGoalCard.progressKey,
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.md,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        RingMetric(
          progress: progress.percent / 100,
          semanticLabel: '${progress.percent} percent of your daily step goal',
          center: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${progress.percent}%',
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.xxs,
          children: [
            Text(
              '${formatCount(progress.steps)} of ${formatCount(goalSteps)} '
              'steps',
              style: theme.textTheme.titleMedium,
            ),
            _Muted(status),
            if (data.isMock)
              const StatusChip(label: 'Mock data', tone: FitTone.info),
          ],
        ),
      ],
    );
  }
}

class _StepGoalSheet extends ConsumerStatefulWidget {
  const _StepGoalSheet({required this.clientId, required this.goal});

  final String clientId;
  final StepGoal goal;

  @override
  ConsumerState<_StepGoalSheet> createState() => _StepGoalSheetState();
}

class _StepGoalSheetState extends ConsumerState<_StepGoalSheet> {
  final _form = GlobalKey<FormState>();
  late final _goal = TextEditingController(
    text: widget.goal.goalSteps?.toString(),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(stepGoalRepositoryProvider)
          .save(
            widget.clientId,
            goalSteps: int.parse(_goal.text),
            revision: widget.goal.revision,
          );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            error is AuthorizationRequestFailure &&
                error.apiCode == 'goal-changed'
            ? 'Your goal was changed on another device. Close this and open '
                  'it again to see the new one.'
            : friendlyErrorMessage(error, action: 'save your step goal');
      });
    }
  }

  @override
  Widget build(BuildContext context) => FitSheetBody(
    title: 'Daily step goal',
    children: [
      const Text(
        'It applies from today (Nepal time). Earlier days keep the goal they '
        'had. Only you can see and change it.',
      ),
      const SizedBox(height: AppSpacing.lg),
      Form(
        key: _form,
        child: TextFormField(
          key: StepGoalCard.fieldKey,
          controller: _goal,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(5),
          ],
          decoration: const InputDecoration(
            labelText: 'Goal',
            suffixText: 'steps',
          ),
          validator: (value) {
            final goal = int.tryParse(value ?? '');
            return goal == null || goal < minStepGoal || goal > maxStepGoal
                ? 'Enter a goal between 500 and 50,000 steps.'
                : null;
          },
        ),
      ),
      if (_error case final error?) ...[
        const SizedBox(height: AppSpacing.md),
        FitErrorText(error),
      ],
      const SizedBox(height: AppSpacing.lg),
      FilledButton(
        key: StepGoalCard.saveKey,
        onPressed: _saving ? null : () => unawaited(_save()),
        child: _saving ? const FitSpinner() : const Text('Save goal'),
      ),
    ],
  );
}
