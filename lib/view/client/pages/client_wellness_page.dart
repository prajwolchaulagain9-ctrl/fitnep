import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/client/client_health_measurements.dart';
import '../../../model/client/weight_history_entry.dart';
import '../../../model/client/weight_record.dart';
import '../../../viewmodel/client/weight_history.dart';
import '../../../viewmodel/client/weight_queue_controller.dart';
import '../../../model/client/weight_progress.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../model/notifications/weight_reminder_schedule.dart';
import '../../../model/shared/nepal_time.dart';
import '../../shared/formats.dart';
import '../../shared/progress_timestamp.dart';
import '../../shared/progress_views.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_bmi_check_in_card.dart';
import '../widgets/progress_photo_card.dart';
import '../widgets/meal_adherence_section.dart';

/// BMI, plan-based check-ins and measurements from submitted intake versions.
class ClientWellnessPage extends ConsumerWidget {
  const ClientWellnessPage({required this.clientId, super.key});

  final String clientId;

  static const latestWeightKey = Key('client_wellness_latest_weight');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(clientHealthSnapshotProvider(clientId));
    final history = ref.watch(clientMeasurementHistoryProvider(clientId));
    final dailyWeights = ref.watch(weightHistoryProvider(clientId));
    // Kept loaded while the page is open: scrolling the section away must not
    // send another (audited) request.
    ref.listen(clientMealAdherenceProvider(clientId), (_, _) {});

    Future<void> refresh() async {
      ref.invalidate(clientMeasurementHistoryProvider(clientId));
      ref.invalidate(weightHistoryProvider(clientId));
      ref.invalidate(reminderPreferencesProvider(clientId));
      ref.invalidate(clientBmiCheckInProvider(clientId));
      ref.invalidate(clientMealAdherenceProvider(clientId));
      await Future.wait<Object?>([
        ref.read(clientHealthSnapshotProvider(clientId).future),
        ref.read(clientBmiCheckInProvider(clientId).future),
        ref.read(clientMealAdherenceProvider(clientId).future),
      ]).then<void>((_) {}, onError: (Object _) {});
    }

    final bmi = snapshot.value?.bmi;

    return Scaffold(
      appBar: const FitAppBar(title: 'Progress'),
      body: FitPageList(
        onRefresh: refresh,
        children: [
          if (snapshot.isLoading && !snapshot.hasValue)
            const FitLoadingState()
          else if (bmi == null)
            const _NoMeasurements()
          else
            _BmiCard(assessment: bmi),
          const SizedBox(height: AppSpacing.md),
          ClientBmiCheckInCard(clientId: clientId),
          const SizedBox(height: AppSpacing.md),
          _WeightUpdateCard(clientId: clientId),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Measurement history'),
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: () => context.pushNamed(
                AppRoutes.intakeEditorName,
                queryParameters: {AppRoutes.returnToProgressQuery: 'true'},
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Update measurements'),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if ((history.isLoading && !history.hasValue && !history.hasError) ||
              (dailyWeights.isLoading &&
                  !dailyWeights.hasValue &&
                  !dailyWeights.hasError))
            const FitLoadingState()
          else
            _MeasurementHistory(
              entries: history.hasError ? const [] : history.requireValue,
              // Without the recorded weights only the submitted ones are left,
              // as on Home.
              weights: dailyWeights.hasError
                  ? [
                      if (!history.hasError)
                        for (final entry in history.requireValue)
                          if (entry.weightKg case final weight?)
                            WeightEntry(
                              weightKg: weight,
                              recordedAt: entry.recordedAt,
                            ),
                    ]
                  : [
                      for (final entry in dailyWeights.requireValue)
                        WeightEntry(
                          weightKg: entry.weightKg,
                          recordedAt: entry.recordedAt,
                        ),
                    ],
              latestWeightKg: snapshot.value?.weightKg,
              latestPending: snapshot.value?.weightPending ?? false,
              submittedMissing: history.hasError,
              recordedMissing: dailyWeights.hasError,
              onRetry: () {
                ref.invalidate(clientMeasurementHistoryProvider(clientId));
                ref.invalidate(weightHistoryProvider(clientId));
              },
            ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Meal plan adherence'),
          const SizedBox(height: AppSpacing.md),
          MealAdherenceSection(clientId: clientId),
          const SizedBox(height: AppSpacing.section),
          FitActionCard(
            icon: Icons.monitor_weight_outlined,
            title: 'Record weight',
            subtitle: 'Log a new weight measurement for today or a past date.',
            onTap: () => context.pushNamed(AppRoutes.clientRecordWeightName),
          ),
          _DailyWeightLog(history: dailyWeights, clientId: clientId),
          const SizedBox(height: AppSpacing.md),
          ProgressPhotoCard(clientId: clientId),
          const SizedBox(height: AppSpacing.md),
          FitActionCard(
            icon: Icons.water_drop_outlined,
            title: 'Water Tracker',
            subtitle: 'Add water and see your last 7 days.',
            onTap: () => context.push(AppRoutes.clientWaterIntake),
          ),
        ],
      ),
    );
  }
}

class _BmiCard extends StatelessWidget {
  const _BmiCard({required this.assessment});

  final BmiAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = switch (assessment.category) {
      BmiCategory.normalWeight => FitTone.success,
      BmiCategory.underweight || BmiCategory.overweight => FitTone.warning,
      BmiCategory.obesity => FitTone.danger,
      null => FitTone.brand,
    };
    Color band(FitTone tone) => fitToneColors(context, tone).foreground;
    return FitCard(
      key: const Key('client_wellness_bmi_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.speed_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Body mass index',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Flexible(
                child: StatusChip(label: assessment.headline, tone: tone),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            assessment.valueLabel,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (assessment.adultCategories) ...[
            const SizedBox(height: 16),
            RangeScaleBar(
              semanticLabel:
                  'BMI ${assessment.bmi.toStringAsFixed(1)}, '
                  '${assessment.headline}',
              value: assessment.bmi,
              bands: [
                RangeBand(
                  label: 'Under',
                  start: 12,
                  end: 18.5,
                  color: band(FitTone.warning),
                ),
                RangeBand(
                  label: 'Healthy',
                  start: 18.5,
                  end: 25,
                  color: band(FitTone.success),
                ),
                RangeBand(
                  label: 'Over',
                  start: 25,
                  end: 30,
                  color: band(FitTone.warning),
                ),
                RangeBand(
                  label: 'Obese',
                  start: 30,
                  end: 40,
                  color: band(FitTone.danger),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text(
            assessment.explanation,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'BMI is a screening measure, not a diagnosis.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _NoMeasurements extends StatelessWidget {
  const _NoMeasurements();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconBadge(icon: Icons.speed_rounded, tone: FitTone.neutral),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('BMI not available', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Your BMI appears once your height and weight are recorded.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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

/// The weight chart and the submitted measurements below it.
///
/// The chart has every weight Home counts: submitted, recorded and waiting to
/// be sent. When a source could not be read, the card says so and never shows
/// the rest as the whole history.
class _MeasurementHistory extends StatefulWidget {
  const _MeasurementHistory({
    required this.entries,
    required this.weights,
    required this.latestWeightKg,
    required this.latestPending,
    required this.submittedMissing,
    required this.recordedMissing,
    required this.onRetry,
  });

  /// Submitted measurements, oldest first.
  final List<MeasurementEntry> entries;
  final List<WeightEntry> weights;

  /// The current weight, the same one as on Home.
  final double? latestWeightKg;
  final bool latestPending;
  final bool submittedMissing;
  final bool recordedMissing;
  final VoidCallback onRetry;

  @override
  State<_MeasurementHistory> createState() => _WeightHistoryState();
}

class _WeightHistoryState extends State<_MeasurementHistory> {
  /// Chosen on the page only: changing it never reloads the history. Until
  /// then the chart opens with [openingWeightPeriod].
  WeightPeriod? _chosen;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final weights = widget.weights;
    final incomplete = widget.submittedMissing || widget.recordedMissing;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final measurementFormat = NumberFormat(
      '0.##',
      Localizations.localeOf(context).toString(),
    );
    if (entries.isEmpty && weights.isEmpty) {
      return FitCard(
        child: incomplete
            ? FitInlineError(
                message: 'Your measurement history could not be loaded.',
                onRetry: widget.onRetry,
              )
            : Text(
                'No measurements yet. Submit your health information to start your history.',
                style: muted,
              ),
      );
    }
    final now = DateTime.now();
    final period = _chosen ?? openingWeightPeriod(weights, now: now);
    final all = weightTrend(weights, WeightPeriod.allTime, now: now).points;
    // The first record is not known while a source is missing.
    final change = incomplete || all.length < 2
        ? null
        : all.last.weightKg - all.first.weightKg;
    final latest = all.isEmpty ? null : widget.latestWeightKg;
    return FitCard(
      key: const Key('client_wellness_weight_history'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (incomplete) ...[
            FitInlineError(
              title: 'Some weights are missing',
              message: widget.submittedMissing
                  ? 'Weights from your health information could not be loaded.'
                  : 'Your recorded weights could not be loaded, so the latest '
                        'weight may be out of date.',
              onRetry: widget.onRetry,
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
          if (latest != null) ...[
            Text('Latest recorded weight', style: theme.textTheme.labelLarge),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${measurementFormat.format(latest)} kg',
                  key: ClientWellnessPage.latestWeightKey,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (widget.latestPending)
                  const StatusChip(
                    label: 'Pending sync',
                    tone: FitTone.warning,
                  ),
                if (change != null)
                  StatusChip(
                    label: change == 0
                        ? 'No change'
                        : '${change < 0 ? '↓' : '↑'} '
                              '${formatMeasurement(change.abs())} kg since first record',
                    tone: FitTone.info,
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          WeightTrendView(
            reader: ProgressReader.client,
            entries: weights,
            period: period,
            onPeriod: (period) => setState(() => _chosen = period),
          ),
          if (_chosen == null && period == WeightPeriod.month) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Showing 30 days: the last 7 days have fewer than two weights.',
              style: muted,
            ),
          ],
          if (entries.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            const Divider(height: 1),
          ],
          for (final entry in entries.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.straighten_outlined),
              title: Text(formatProgressTimestamp(context, entry.recordedAt)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.heightCm case final height?)
                    Text('Height · ${measurementFormat.format(height)} cm'),
                  if (entry.weightKg case final weight?)
                    Text('Weight · ${measurementFormat.format(weight)} kg'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WeightUpdateCard extends ConsumerWidget {
  const _WeightUpdateCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(reminderPreferencesProvider(clientId));
    final schedule = preferences.value?.weightSchedule;
    final update = schedule?.periodAt(
      DateTime.now(),
      completedPeriod: preferences.value?.weightCompletedPeriod,
    );
    final localizations = MaterialLocalizations.of(context);
    String formatDate(DateTime at) =>
        localizations.formatShortDate(nepalWallClock(at));

    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            'Weight update schedule',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (preferences.hasError)
            FitInlineError(
              message: 'Could not load your weight update schedule.',
              onRetry: () =>
                  ref.invalidate(reminderPreferencesProvider(clientId)),
            )
          else if (preferences.isLoading && !preferences.hasValue)
            const Text('Loading weight update schedule…')
          else if (schedule == null || update == null) ...[
            const Text('No weight update schedule set.'),
            TextButton(
              onPressed: () => context.push(AppRoutes.ownProfile),
              child: const Text('Set a schedule in Notification settings'),
            ),
          ] else ...[
            switch (update.status) {
              WeightUpdateStatus.upcoming => const StatusChip(
                label: 'Upcoming',
                tone: FitTone.info,
              ),
              WeightUpdateStatus.due => const StatusChip(
                label: 'Due today',
                tone: FitTone.warning,
              ),
              WeightUpdateStatus.completed => const StatusChip(
                label: 'Completed',
                tone: FitTone.success,
              ),
              WeightUpdateStatus.overdue => const StatusChip(
                label: 'Overdue',
                tone: FitTone.danger,
              ),
            },
            if (update.status == WeightUpdateStatus.overdue)
              Text('Current update was due ${formatDate(update.dueAt)}.'),
            Text('Next scheduled update: ${formatDate(update.nextDueAt)}'),
            Text(
              schedule.everyDays == 1
                  ? 'Daily'
                  : 'Every ${schedule.everyDays} days',
            ),
          ],
        ],
      ),
    );
  }
}

class _WeightHistoryEntryTile extends StatelessWidget {
  const _WeightHistoryEntryTile({required this.entry});

  final WeightHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final isPending = entry.isPending;
    final hasError = entry.lastError != null;
    final pendingColor = fitToneColors(context, FitTone.warning).foreground;

    return ListTile(
      key: ValueKey('client_wellness_weight_entry_${entry.measurementDate}'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(
        isPending ? Icons.sync_outlined : Icons.monitor_weight_outlined,
        color: isPending ? pendingColor : theme.colorScheme.primary,
      ),
      title: Text(
        '${formatMeasurement(entry.weightKg)} kg',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            localizations.formatMediumDate(nepalWallClock(entry.recordedAt)),
            style: theme.textTheme.bodySmall,
          ),
          if (entry.sourceLabel != null)
            Text(
              entry.sourceLabel!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (hasError)
            Text(
              'Sync failed',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            )
          else if (isPending)
            Text(
              'Pending sync',
              style: theme.textTheme.labelSmall?.copyWith(color: pendingColor),
            ),
        ],
      ),
    );
  }
}

/// The weights recorded on this page, one per day. Weights from the health
/// intake are in the measurement history above.
class _DailyWeightLog extends ConsumerWidget {
  const _DailyWeightLog({required this.history, required this.clientId});

  final AsyncValue<List<WeightHistoryEntry>> history;
  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(weightQueueControllerProvider(clientId));
    return history.when(
      loading: () => const FitLoadingState(label: 'Loading daily weights'),
      error: (_, _) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: FitCard(
          child: FitInlineError(
            message: 'Could not load daily weights.',
            onRetry: () => ref.invalidate(weightHistoryProvider(clientId)),
          ),
        ),
      ),
      data: (all) {
        final entries = [
          for (final entry in all)
            if (entry.source != WeightRecordSource.intake) entry,
        ];
        if (entries.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: FitCard(
            child: Column(
              children: [
                for (final entry in entries)
                  _WeightHistoryEntryTile(entry: entry),
              ],
            ),
          ),
        );
      },
    );
  }
}
