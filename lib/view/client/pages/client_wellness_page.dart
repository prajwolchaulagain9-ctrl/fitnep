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
import '../../shared/progress_timestamp.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_bmi_check_in_card.dart';
import '../widgets/client_dashboard_cards.dart';
import '../widgets/progress_photo_card.dart';
import '../widgets/meal_adherence_section.dart';
import '../../shared/top_back_button.dart';

/// BMI, plan-based check-ins and measurements from submitted intake versions.
class ClientWellnessPage extends ConsumerWidget {
  const ClientWellnessPage({required this.clientId, super.key});

  final String clientId;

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
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Progress'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (snapshot.isLoading && !snapshot.hasValue)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (bmi == null)
                    const _NoMeasurements()
                  else
                    _BmiCard(assessment: bmi),
                  const SizedBox(height: 16),
                  ClientBmiCheckInCard(clientId: clientId),
                  const SizedBox(height: 16),
                  _WeightUpdateCard(clientId: clientId),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Measurement history'),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      onPressed: () => context.pushNamed(
                        AppRoutes.intakeEditorName,
                        queryParameters: {
                          AppRoutes.returnToProgressQuery: 'true',
                        },
                      ),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Update measurements'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  history.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (_, _) => FitCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Your measurement history could not be loaded.',
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => ref.invalidate(
                              clientMeasurementHistoryProvider(clientId),
                            ),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                    data: (items) => _MeasurementHistory(entries: items),
                  ),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Meal plan adherence'),
                  const SizedBox(height: 12),
                  MealAdherenceSection(clientId: clientId),
                  const SizedBox(height: 16),
                  _RecordWeightCard(clientId: clientId),
                  const SizedBox(height: 8),
                  _DailyWeightLog(history: dailyWeights, clientId: clientId),
                  const SizedBox(height: 16),
                  ProgressPhotoCard(clientId: clientId),
                  const SizedBox(height: 16),
                  ClientHydrationPreview(clientId: clientId),
                ],
              ),
            ),
          ),
        ),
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

class _MeasurementHistory extends StatefulWidget {
  const _MeasurementHistory({required this.entries});

  final List<MeasurementEntry> entries;

  @override
  State<_MeasurementHistory> createState() => _WeightHistoryState();
}

class _WeightHistoryState extends State<_MeasurementHistory> {
  /// Chosen on the page only: changing it never reloads the history.
  WeightPeriod _period = WeightPeriod.week;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final weightEntries = [
      for (final entry in entries)
        if (entry.weightKg case final weight?)
          WeightEntry(
            weightKg: weight,
            heightCm: entry.heightCm,
            recordedAt: entry.recordedAt,
          ),
    ];
    final theme = Theme.of(context);
    final measurementFormat = NumberFormat(
      '0.##',
      Localizations.localeOf(context).toString(),
    );
    if (entries.isEmpty) {
      return FitCard(
        child: Text(
          'No measurements yet. Submit your health information to start your history.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final change = weightEntries.length < 2
        ? null
        : weightEntries.last.weightKg - weightEntries.first.weightKg;
    return FitCard(
      key: const Key('client_wellness_weight_history'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (weightEntries.isNotEmpty) ...[
            Text('Latest recorded weight', style: theme.textTheme.labelLarge),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${measurementFormat.format(weightEntries.last.weightKg)} kg',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (change != null)
                  StatusChip(
                    label: change == 0
                        ? 'No change'
                        : '${change < 0 ? '↓' : '↑'} '
                              '${_format(change.abs())} kg since first record',
                    tone: FitTone.info,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          _WeightTrendSection(
            entries: weightEntries,
            period: _period,
            onPeriod: (period) => setState(() => _period = period),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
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

/// Period chips, then the weight chart or why there is none yet.
class _WeightTrendSection extends StatelessWidget {
  const _WeightTrendSection({
    required this.entries,
    required this.period,
    required this.onPeriod,
  });

  final List<WeightEntry> entries;
  final WeightPeriod period;
  final ValueChanged<WeightPeriod> onPeriod;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final trend = weightTrend(entries, period, now: DateTime.now());
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          label: 'Weight chart period',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in WeightPeriod.values)
                ChoiceChip(
                  key: ValueKey('client_wellness_period_${option.name}'),
                  label: Text(option.label),
                  selected: option == period,
                  showCheckmark: false,
                  onSelected: (_) => onPeriod(option),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (trend.hasEnoughForChart)
          // Its own screen-reader node, not merged into the card's text.
          Semantics(
            container: true,
            child: TrendLineChart(
              key: const Key('client_wellness_weight_chart'),
              semanticLabel: 'Weight trend, ${_periodPhrase(period)}',
              unit: ' kg',
              showValueAxis: true,
              interactive: true,
              points: [
                for (final entry in trend.points)
                  TrendPoint(
                    localizations.formatShortMonthDay(
                      nepalDate(entry.recordedAt),
                    ),
                    entry.weightKg,
                    date: nepalDate(entry.recordedAt),
                  ),
              ],
            ),
          )
        else
          Column(
            key: const Key('client_wellness_trend_unavailable'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.show_chart_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Add at least two weights to see a trend.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (trend.allTimeHasEnough) ...[
                Text(
                  'There are not enough weights in the '
                  '${_periodPhrase(period)}, but your full history has '
                  'enough for a trend.',
                  style: muted,
                ),
                const SizedBox(height: 4),
                TextButton(
                  key: const Key('client_wellness_show_all_time'),
                  onPressed: () => onPeriod(WeightPeriod.allTime),
                  child: const Text('Show all time'),
                ),
              ] else
                Text(
                  'More weight updates are needed. Each health intake you '
                  'submit on a different day adds a point.',
                  style: muted,
                ),
            ],
          ),
      ],
    );
  }
}

String _periodPhrase(WeightPeriod period) => switch (period) {
  WeightPeriod.week => 'last 7 days',
  WeightPeriod.month => 'last 30 days',
  WeightPeriod.allTime => 'all time',
};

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
          if (preferences.hasError) ...[
            const Text('Could not load your weight update schedule.'),
            TextButton(
              onPressed: () =>
                  ref.invalidate(reminderPreferencesProvider(clientId)),
              child: const Text('Try again'),
            ),
          ] else if (preferences.isLoading && !preferences.hasValue)
            const Text('Loading weight update schedule…')
          else if (schedule == null || update == null) ...[
            const Text('No weight update schedule set.'),
            TextButton(
              onPressed: () => context.push(AppRoutes.ownProfile),
              child: const Text('Set a schedule in Notification Settings'),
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

    return ListTile(
      key: ValueKey('client_wellness_weight_entry_${entry.measurementDate}'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(
        isPending ? Icons.sync_outlined : Icons.monitor_weight_outlined,
        color: isPending ? const Color(0xFFD48700) : theme.colorScheme.primary,
      ),
      title: Text(
        '${_format(entry.weightKg)} kg',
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
          const SizedBox(height: 2),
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
                color: const Color(0xFFD94B4B),
              ),
            )
          else if (isPending)
            Text(
              'Pending sync',
              style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xFFD48700),
              ),
            ),
        ],
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
    );
  }
}

String _format(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

/// A card that opens the Record Weight screen so clients can log a new
/// weight measurement.
class _RecordWeightCard extends StatelessWidget {
  const _RecordWeightCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context) {
    return FitCard(
      child: ListTile(
        leading: IconBadge(icon: Icons.monitor_weight_outlined),
        title: const Text('Record weight'),
        subtitle: const Text(
          'Log a new weight measurement for today or a past date.',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.pushNamed(AppRoutes.clientRecordWeightName),
      ),
    );
  }
}

class _DailyWeightLog extends ConsumerWidget {
  const _DailyWeightLog({required this.history, required this.clientId});

  final AsyncValue<List<WeightHistoryEntry>> history;
  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(weightQueueControllerProvider(clientId));
    return history.when(
      loading: () => const FitLoadingState(label: 'Loading daily weights'),
      error: (_, _) => FitCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Could not load daily weights.'),
            TextButton(
              onPressed: () => ref.invalidate(weightHistoryProvider(clientId)),
              child: const Text('Reload daily weights'),
            ),
          ],
        ),
      ),
      data: (entries) => Column(
        children: [
          for (final entry in entries)
            if (entry.source != WeightRecordSource.intake)
              _WeightHistoryEntryTile(entry: entry),
        ],
      ),
    );
  }
}
