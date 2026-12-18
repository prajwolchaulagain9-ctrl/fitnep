import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/weight_progress.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../model/notifications/weight_reminder_schedule.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/meal_adherence_section.dart';

/// BMI and weight history. Read-only: weights come from submitted health
/// intake versions, so there is deliberately no "update weight" action here.
class ClientWellnessPage extends ConsumerWidget {
  const ClientWellnessPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(clientHealthSnapshotProvider(clientId));
    final history = ref.watch(clientWeightHistoryProvider(clientId));
    // Kept loaded while the page is open: scrolling the section away must not
    // send another (audited) request.
    ref.listen(clientMealAdherenceProvider(clientId), (_, _) {});

    Future<void> refresh() async {
      ref.invalidate(clientHealthSnapshotProvider(clientId));
      ref.invalidate(clientWeightHistoryProvider(clientId));
      ref.invalidate(reminderPreferencesProvider(clientId));
      ref.invalidate(clientMealAdherenceProvider(clientId));
      await Future.wait<Object?>([
        ref.read(clientHealthSnapshotProvider(clientId).future),
        ref.read(clientWeightHistoryProvider(clientId).future),
        ref.read(clientMealAdherenceProvider(clientId).future),
      ]).then<void>((_) {}, onError: (Object _) {});
    }

    final entries = history.value ?? const <WeightEntry>[];
    final setup = snapshot.value;
    final latestWeight = entries.isEmpty
        ? setup?.weightKg
        : entries.last.weightKg;
    final bmi = setup?.bmiFor(latestWeight);

    return Scaffold(
      appBar: AppBar(title: const Text('BMI and weight')),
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
                  _WeightUpdateCard(clientId: clientId),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Weight history'),
                  const SizedBox(height: 12),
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
                            'Your weight history could not be loaded.',
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => ref.invalidate(
                              clientWeightHistoryProvider(clientId),
                            ),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                    data: (items) => _WeightHistory(entries: items),
                  ),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Meal plan adherence'),
                  const SizedBox(height: 12),
                  MealAdherenceSection(clientId: clientId),
                  const SizedBox(height: 16),
                  const _HowWeightUpdates(),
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

class _WeightHistory extends StatefulWidget {
  const _WeightHistory({required this.entries});

  final List<WeightEntry> entries;

  @override
  State<_WeightHistory> createState() => _WeightHistoryState();
}

class _WeightHistoryState extends State<_WeightHistory> {
  /// Chosen on the page only: changing it never reloads the history.
  WeightPeriod _period = WeightPeriod.week;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    if (entries.isEmpty) {
      return FitCard(
        child: Text(
          'No weight history yet. Weights from your submitted health intake '
          'will appear here.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final change = entries.length < 2
        ? null
        : entries.last.weightKg - entries.first.weightKg;
    return FitCard(
      key: const Key('client_wellness_weight_history'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Latest recorded weight', style: theme.textTheme.labelLarge),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${_format(entries.last.weightKg)} kg',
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
          const SizedBox(height: 16),
          _WeightTrendSection(
            entries: entries,
            period: _period,
            onPeriod: (period) => setState(() => _period = period),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          for (final entry in entries.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.monitor_weight_outlined),
              title: Text('${_format(entry.weightKg)} kg'),
              subtitle: Text(
                localizations.formatMediumDate(
                  nepalWallClock(entry.recordedAt),
                ),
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

class _HowWeightUpdates extends StatelessWidget {
  const _HowWeightUpdates();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'A new weight is added each time a health intake version is '
            'submitted. To record a new weight, open Health information in '
            'Profile, update your weight and submit the intake.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

String _format(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);
