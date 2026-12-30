import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/client/step_history.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authentication/privacy_preferences_controller.dart';
import '../../../viewmodel/client/step_history.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authentication/pages/privacy_preferences_page.dart'
    show activityPrivateDescription, activitySharedDescription;
import '../../routes/app_routes.dart';
import '../../shared/day_stepper.dart';
import '../../shared/formats.dart';
import '../widgets/nepal_day_refresher.dart';
import 'step_history_deletion_page.dart';

/// The daily step totals FitNep has saved for the signed-in client, one Nepal
/// week at a time. A day without a saved total is never shown as 0 steps.
class ClientStepHistoryPage extends ConsumerStatefulWidget {
  const ClientStepHistoryPage({required this.clientId, super.key});

  final String clientId;

  static const previousKey = Key('step_history_previous_week');
  static const nextKey = Key('step_history_next_week');
  static const deleteKey = Key('step_history_delete');
  static const sharingKey = Key('step_history_sharing');
  static const thisWeekKey = Key('step_history_this_week');

  @override
  ConsumerState<ClientStepHistoryPage> createState() =>
      _ClientStepHistoryPageState();
}

class _ClientStepHistoryPageState extends ConsumerState<ClientStepHistoryPage> {
  int _weeksBack = 0;

  @override
  Widget build(BuildContext context) {
    final week = StepHistoryWeek.of(
      ref.watch(stepHistoryClockProvider)(),
      weeksBack: _weeksBack,
    );
    final provider = stepHistoryProvider((
      clientId: widget.clientId,
      from: week.start,
      to: week.lastDay,
    ));
    void move(int weeksBack) => setState(() => _weeksBack = weeksBack);
    return NepalDayRefresher(
      // Also rebuilds, because a new day can start a new week.
      onRefresh: () => setState(() => ref.invalidate(stepHistoryProvider)),
      child: Scaffold(
        appBar: const FitAppBar(title: 'Step history'),
        body: FitPageList(
          onRefresh: () async {
            ref.invalidate(provider);
            // The section shows its own failure.
            await ref
                .read(provider.future)
                .then<void>((_) {}, onError: (Object _) {});
          },
          children: [
            Text(
              'The daily step totals FitNep has saved for you. Each day is a '
              'day in Nepal time.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.lg),
            DayStepper(
              label: formatDateRange(week.start, week.end),
              caption: _weeksBack == 0 ? 'This week' : null,
              previousKey: ClientStepHistoryPage.previousKey,
              nextKey: ClientStepHistoryPage.nextKey,
              previousTooltip: 'Previous week',
              nextTooltip: 'Next week',
              onPrevious: () => move(_weeksBack + 1),
              onNext: _weeksBack == 0 ? null : () => move(_weeksBack - 1),
            ),
            if (_weeksBack > 0)
              Center(
                child: TextButton(
                  key: ClientStepHistoryPage.thisWeekKey,
                  onPressed: () => move(0),
                  child: const Text('This week'),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            FitCard(
              child: ref
                  .watch(provider)
                  .when(
                    skipLoadingOnRefresh: false,
                    loading: () =>
                        const FitLoadingState(label: 'Loading your steps…'),
                    error: (error, _) => FitInlineError(
                      title: 'Could not load your steps',
                      message: friendlyErrorMessage(
                        error,
                        action: 'load your step history',
                      ),
                      onRetry:
                          error is AuthorizationRequestFailure &&
                              error.isAccessDenied
                          ? null
                          : () => ref.invalidate(provider),
                    ),
                    data: (history) => history.isEmpty
                        ? const FitEmptyState(
                            icon: Icons.directions_walk_rounded,
                            title: 'No steps saved for this week',
                            message:
                                'Days appear here once Health Connect is '
                                'connected on the Health Data page and has '
                                'steps for them.',
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: AppSpacing.sm,
                            children: [
                              for (final day in history.days.reversed)
                                _DayTile(day),
                            ],
                          ),
                  ),
            ),
            const SizedBox(height: AppSpacing.section),
            const _SharingSection(),
            const SizedBox(height: AppSpacing.section),
            FitSection(
              title: 'Delete your step history',
              children: [
                const Text(
                  'FitNep keeps your saved days until you delete them. You can '
                  'delete all of them for good.',
                ),
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  key: ClientStepHistoryPage.deleteKey,
                  onPressed: () => unawaited(
                    StepHistoryDeletionPage.open(
                      context,
                      clientId: widget.clientId,
                    ),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Delete step history'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether the care team can see the history, and what the choice does. It is
/// changed on the Privacy preferences page only.
class _SharingSection extends ConsumerWidget {
  const _SharingSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return FitSection(
      title: 'Who can see your step history',
      children: [
        ...ref
            .watch(privacyPreferencesControllerProvider)
            .when(
              skipLoadingOnRefresh: false,
              loading: () => const [FitLoadingState()],
              error: (_, _) => [
                FitInlineError(
                  message: 'Could not load your sharing choice.',
                  onRetry: () =>
                      ref.invalidate(privacyPreferencesControllerProvider),
                ),
              ],
              data: (choices) => [
                Text(
                  choices.shareActivityData
                      ? 'Sharing is on'
                      : 'Sharing is off',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  choices.shareActivityData
                      ? activitySharedDescription
                      : activityPrivateDescription,
                ),
              ],
            ),
        const SizedBox(height: AppSpacing.md),
        for (final fact in const [
          'Turning sharing on lets your assigned dietitian and support staff '
              'see all saved days, including earlier ones.',
          'Turning sharing off ends their access. It deletes nothing.',
          'Admins can never see your step history.',
          'Your daily step goal is separate. Only you can see it.',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              '• $fact',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton(
          key: ClientStepHistoryPage.sharingKey,
          onPressed: () => context.push(AppRoutes.clientPrivacyPreferences),
          child: const Text('Privacy preferences'),
        ),
      ],
    );
  }
}

class _DayTile extends StatelessWidget {
  const _DayTile(this.day);

  final StepHistoryDay day;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat.MMMEd().format(day.date);
    final total = switch (day.steps) {
      null => null,
      1 => '1 step',
      final steps => '${formatCount(steps)} steps',
    };
    return FitPanelTile(
      title: day.inProgress ? '$date (today)' : date,
      details: [
        if (total == null)
          Text(day.inProgress ? 'Nothing recorded yet' : 'Not recorded')
        else ...[
          Text(
            day.inProgress ? '$total so far' : total,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!day.inProgress && !day.complete)
            const Text('May be incomplete: last updated before the day ended'),
        ],
      ],
    );
  }
}
