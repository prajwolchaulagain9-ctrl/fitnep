import 'package:flutter/material.dart';

import '../../model/client/meal_adherence_summary.dart';
import '../../model/client/weight_progress.dart';
import '../../widgets/ui/fitnep_ui.dart';

/// Who reads a client's progress. The client and their care team see the
/// same chart and the same counts, worded for the reader.
enum ProgressReader {
  client('client_wellness'),
  careTeam('client_progress');

  const ProgressReader(this.keyPrefix);

  /// Start of the widget keys on the reader's page.
  final String keyPrefix;
}

/// Weights as chart points, placed and named by their Nepal date.
List<TrendPoint> weightTrendPoints(
  BuildContext context,
  Iterable<WeightEntry> entries,
) {
  final localizations = MaterialLocalizations.of(context);
  return [
    for (final entry in entries)
      TrendPoint(
        localizations.formatShortMonthDay(nepalDate(entry.recordedAt)),
        entry.weightKg,
        date: nepalDate(entry.recordedAt),
      ),
  ];
}

/// The weight chart for the chosen [period], or why there is no trend yet.
/// The page keeps the period: changing it never reloads the history.
class WeightTrendView extends StatelessWidget {
  const WeightTrendView({
    required this.reader,
    required this.entries,
    required this.period,
    required this.onPeriod,
    super.key,
  });

  final ProgressReader reader;
  final List<WeightEntry> entries;
  final WeightPeriod period;
  final ValueChanged<WeightPeriod> onPeriod;

  @override
  Widget build(BuildContext context) {
    final trend = weightTrend(entries, period, now: DateTime.now());
    final prefix = reader.keyPrefix;
    final subject = reader == ProgressReader.client
        ? 'Weight'
        : 'Client weight';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        FitChoiceChips(
          label: 'Weight chart period',
          options: WeightPeriod.values,
          selected: period,
          labelOf: (option) => option.label,
          keyOf: (option) => ValueKey('${prefix}_period_${option.name}'),
          onSelected: onPeriod,
        ),
        if (trend.hasEnoughForChart)
          // Its own screen-reader node, not merged into the card's text.
          Semantics(
            container: true,
            child: TrendLineChart(
              key: Key('${prefix}_weight_chart'),
              semanticLabel: '$subject trend, ${_periodPhrase(period)}',
              unit: ' kg',
              showValueAxis: true,
              interactive: true,
              points: weightTrendPoints(context, trend.points),
            ),
          )
        else
          _NoWeightTrend(
            reader: reader,
            period: period,
            allTimeHasEnough: trend.allTimeHasEnough,
            onShowAllTime: () => onPeriod(WeightPeriod.allTime),
          ),
      ],
    );
  }
}

class _NoWeightTrend extends StatelessWidget {
  const _NoWeightTrend({
    required this.reader,
    required this.period,
    required this.allTimeHasEnough,
    required this.onShowAllTime,
  });

  final ProgressReader reader;
  final WeightPeriod period;
  final bool allTimeHasEnough;
  final VoidCallback onShowAllTime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (title, message) = switch ((reader, allTimeHasEnough)) {
      (ProgressReader.client, true) => (
        'Add at least two weights to see a trend.',
        'There are not enough weights in the ${_periodPhrase(period)}, but '
            'your full history has enough for a trend.',
      ),
      (ProgressReader.client, false) => (
        'Add at least two weights to see a trend.',
        'More weight updates are needed. Each weight you record on a different '
            'day adds a point.',
      ),
      (ProgressReader.careTeam, true) => (
        'Fewer than two weights on different days in this period.',
        null,
      ),
      (ProgressReader.careTeam, false) => (
        'Fewer than two weights on different days in this period.',
        'A trend appears once the client has weights from at least two '
            'different days.',
      ),
    };
    return Column(
      key: Key('${reader.keyPrefix}_trend_unavailable'),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xxs,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            Icon(
              Icons.show_chart_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (message != null)
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (allTimeHasEnough)
          TextButton(
            key: Key('${reader.keyPrefix}_show_all_time'),
            onPressed: onShowAllTime,
            child: const Text('Show all time'),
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

/// Meal adherence for the last seven days: today so far, then each finished
/// day. Every count and percentage comes from the server; none is computed
/// here. Read-only, and never shows meal names or plan content.
class MealAdherenceView extends StatelessWidget {
  const MealAdherenceView({
    required this.reader,
    required this.report,
    super.key,
  });

  final ProgressReader reader;
  final MealAdherenceReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = report.todayEntry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (today != null) _AdherenceToday(reader: reader, day: today),
        const SizedBox(height: AppSpacing.md),
        const Divider(height: 1),
        const SizedBox(height: AppSpacing.xxs),
        for (final day in report.pastDays)
          _AdherencePastDay(reader: reader, day: day),
        const SizedBox(height: AppSpacing.sm),
        Text(
          reader == ProgressReader.client
              ? 'Logged meals count as followed. Skipped and not recorded '
                    'meals count as not followed.'
              : 'Percentages come from the client\'s meal log: logged meals '
                    'count as followed; skipped and not recorded meals as '
                    'not followed.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Today's provisional figure, kept apart from finished days.
class _AdherenceToday extends StatelessWidget {
  const _AdherenceToday({required this.reader, required this.day});

  final ProgressReader reader;
  final MealAdherenceDay day;

  /// Says that upcoming meals are not counted yet.
  String get _upcoming {
    final client = reader == ProgressReader.client;
    if (day.upcoming == 1) {
      return client
          ? '1 meal is not due yet. It is not counted until its time has '
                'passed or you record it.'
          : '1 meal is not due yet and is not counted.';
    }
    return client
        ? '${day.upcoming} meals are not due yet. They are not counted until '
              'their time has passed or you record them.'
        : '${day.upcoming} meals are not due yet and are not counted.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final key = Key('${reader.keyPrefix}_adherence_today');
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (!day.hasPlan) {
      return Text('No meals are planned for today.', key: key, style: muted);
    }
    final percent = day.adherencePercent;
    return Semantics(
      key: key,
      container: true,
      excludeSemantics: true,
      label:
          'So far today, '
          '${percent == null ? 'nothing due yet' : '$percent percent'}. '
          '${_countsSentence(day)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Wraps at narrow widths and large text instead of overflowing.
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('So far today', style: theme.textTheme.titleSmall),
              const StatusChip(
                label: 'In progress',
                tone: FitTone.info,
                icon: Icons.timelapse_rounded,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            percent == null ? 'Nothing due yet' : '$percent%',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          _AdherenceCounts(day: day),
          if (day.upcoming > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(_upcoming, style: muted),
          ],
        ],
      ),
    );
  }
}

class _AdherencePastDay extends StatelessWidget {
  const _AdherencePastDay({required this.reader, required this.day});

  final ProgressReader reader;
  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = MaterialLocalizations.of(context).formatMediumDate(day.day);
    final percent = day.adherencePercent;
    final measured = day.hasPlan && percent != null;
    return Semantics(
      key: ValueKey('${reader.keyPrefix}_adherence_day_${day.date}'),
      container: true,
      excludeSemantics: true,
      label: !day.hasPlan
          ? '$date, no meals planned.'
          : '$date, ${percent == null ? 'not measured' : '$percent percent'}. '
                '${_countsSentence(day)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.xs,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpacing.sm,
              children: [
                Text(date, style: theme.textTheme.bodyMedium),
                Text(
                  !day.hasPlan
                      ? 'No plan'
                      : percent == null
                      ? 'Not measured'
                      : '$percent%',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: measured ? FontWeight.w700 : null,
                    color: measured ? null : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (measured)
              LinearProgressIndicator(value: percent / 100, minHeight: 6),
            if (day.hasPlan) _AdherenceCounts(day: day),
          ],
        ),
      ),
    );
  }
}

/// Each count with its own icon and word, so none relies on colour.
class _AdherenceCounts extends StatelessWidget {
  const _AdherenceCounts({required this.day});

  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget count(IconData icon, String label, int value) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xxs,
      children: [
        Icon(
          icon,
          size: AppSizes.iconSmall,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        Flexible(
          child: Text('$label $value', style: theme.textTheme.bodySmall),
        ),
      ],
    );
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.xxs,
      children: [
        count(Icons.check_circle_outline_rounded, 'Logged', day.logged),
        count(Icons.remove_circle_outline_rounded, 'Skipped', day.skipped),
        count(Icons.help_outline_rounded, 'Not recorded', day.notRecorded),
        if (day.inProgress)
          count(Icons.schedule_rounded, 'Upcoming', day.upcoming),
      ],
    );
  }
}

String _countsSentence(MealAdherenceDay day) =>
    '${day.logged} logged, ${day.skipped} skipped, '
    '${day.notRecorded} not recorded'
    '${day.inProgress ? ', ${day.upcoming} upcoming' : ''}.';
