import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/meal_adherence_summary.dart';
import '../../../model/client/weight_progress.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// A client's shared progress for their assigned dietitian:
/// weight trend and meal adherence, read-only.
///
/// The server decides access on every read (current assignment, privacy
/// acceptance and the relevant sharing preference). This section only
/// shows what the server returns and explains a refusal.
class ClientProgressSection extends StatelessWidget {
  const ClientProgressSection({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('client_progress_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Progress', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Weight and meal adherence use separate sharing preferences.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        _WeightProgressCard(clientId: clientId),
        const SizedBox(height: 12),
        _AdherenceProgressCard(clientId: clientId),
      ],
    );
  }
}

/// A refused read (403) means the client is not sharing, or the viewer is no
/// longer on the care team; anything else is a loading failure.
class _ProgressError extends StatelessWidget {
  const _ProgressError({
    required this.error,
    required this.subject,
    required this.sharingLabel,
    required this.onRetry,
    required this.retryKey,
  });

  final Object error;
  final String subject;
  final String sharingLabel;
  final VoidCallback onRetry;
  final Key retryKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final refused =
        error is AuthorizationRequestFailure &&
        (error as AuthorizationRequestFailure).statusCode == 403;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          refused
              ? '$subject is not available. The client is not sharing '
                    '$sharingLabel, or you are not on their current care '
                    'team.'
              : '$subject could not be loaded.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: retryKey,
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}

class _WeightProgressCard extends ConsumerStatefulWidget {
  const _WeightProgressCard({required this.clientId});

  final String clientId;

  @override
  ConsumerState<_WeightProgressCard> createState() =>
      _WeightProgressCardState();
}

class _WeightProgressCardState extends ConsumerState<_WeightProgressCard> {
  /// Chosen on the page only: changing it never reloads the history.
  WeightPeriod _period = WeightPeriod.week;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(clientWeightHistoryProvider(widget.clientId));
    return FitCard(
      key: const Key('client_progress_weight'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Weight trend', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          history.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => _ProgressError(
              error: error,
              subject: 'Weight history',
              sharingLabel: 'nutrition records',
              retryKey: const Key('client_progress_weight_retry'),
              onRetry: () => ref.invalidate(
                clientMeasurementHistoryProvider(widget.clientId),
              ),
            ),
            data: _trend,
          ),
        ],
      ),
    );
  }

  Widget _trend(List<WeightEntry> entries) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (entries.isEmpty) {
      return Text(
        'No weight history yet. Weights come from the client\'s submitted '
        'health intake.',
        style: muted,
      );
    }
    final trend = weightTrend(entries, _period, now: DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Latest recorded weight: ${_kg(entries.last.weightKg)} kg, '
          '${localizations.formatMediumDate(nepalDate(entries.last.recordedAt))}',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Semantics(
          container: true,
          label: 'Weight chart period',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in WeightPeriod.values)
                ChoiceChip(
                  key: ValueKey('client_progress_period_${option.name}'),
                  label: Text(option.label),
                  selected: option == _period,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _period = option),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (trend.hasEnoughForChart)
          Semantics(
            container: true,
            child: TrendLineChart(
              key: const Key('client_progress_weight_chart'),
              semanticLabel: 'Client weight trend, ${_periodPhrase(_period)}',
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
            key: const Key('client_progress_trend_unavailable'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fewer than two weights on different days in this period.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              if (trend.allTimeHasEnough)
                TextButton(
                  key: const Key('client_progress_show_all_time'),
                  onPressed: () =>
                      setState(() => _period = WeightPeriod.allTime),
                  child: const Text('Show all time'),
                )
              else
                Text(
                  'A trend appears once the client has weights from at least '
                  'two different days.',
                  style: muted,
                ),
            ],
          ),
      ],
    );
  }
}

class _AdherenceProgressCard extends ConsumerWidget {
  const _AdherenceProgressCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final adherence = ref.watch(clientMealAdherenceProvider(clientId));
    return FitCard(
      key: const Key('client_progress_adherence'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Meal plan adherence, last 7 days',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          adherence.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => _ProgressError(
              error: error,
              subject: 'Meal adherence',
              sharingLabel: 'meal adherence',
              retryKey: const Key('client_progress_adherence_retry'),
              onRetry: () =>
                  ref.invalidate(clientMealAdherenceProvider(clientId)),
            ),
            data: (report) => report.hasAnyPlan
                ? _AdherenceDays(report: report)
                : Text(
                    'No meals were planned for this client in the last 7 '
                    'days.',
                    key: const Key('client_progress_adherence_empty'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AdherenceDays extends StatelessWidget {
  const _AdherenceDays({required this.report});

  final MealAdherenceReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = report.todayEntry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (today != null) _AdherenceToday(day: today),
        const SizedBox(height: 8),
        const Divider(height: 1),
        for (final day in report.pastDays) _AdherencePastDay(day: day),
        const SizedBox(height: 4),
        Text(
          'Percentages come from the client\'s meal log: logged meals count '
          'as followed; skipped and not recorded meals as not followed.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _AdherenceToday extends StatelessWidget {
  const _AdherenceToday({required this.day});

  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (!day.hasPlan) {
      return Text(
        'No meals are planned for today.',
        key: const Key('client_progress_adherence_today'),
        style: muted,
      );
    }
    final percent = day.adherencePercent;
    return Semantics(
      key: const Key('client_progress_adherence_today'),
      container: true,
      excludeSemantics: true,
      label:
          'So far today, '
          '${percent == null ? 'nothing due yet' : '$percent percent'}. '
          '${_countsSentence(day)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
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
          const SizedBox(height: 4),
          Text(
            percent == null ? 'Nothing due yet' : '$percent%',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          _AdherenceCounts(day: day),
          if (day.upcoming > 0) ...[
            const SizedBox(height: 8),
            Text(
              day.upcoming == 1
                  ? '1 meal is not due yet and is not counted.'
                  : '${day.upcoming} meals are not due yet and are not '
                        'counted.',
              style: muted,
            ),
          ],
        ],
      ),
    );
  }
}

class _AdherencePastDay extends StatelessWidget {
  const _AdherencePastDay({required this.day});

  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = MaterialLocalizations.of(context).formatMediumDate(day.day);
    final percent = day.adherencePercent;
    final measured = day.hasPlan && percent != null;
    return Semantics(
      key: ValueKey('client_progress_adherence_day_${day.date}'),
      container: true,
      excludeSemantics: true,
      label: !day.hasPlan
          ? '$date, no meals planned.'
          : '$date, ${percent == null ? 'not measured' : '$percent percent'}. '
                '${_countsSentence(day)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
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
            if (measured) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: percent / 100,
                  minHeight: 6,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
              ),
            ],
            if (day.hasPlan) ...[
              const SizedBox(height: 6),
              _AdherenceCounts(day: day),
            ],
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
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text('$label $value', style: theme.textTheme.bodySmall),
        ),
      ],
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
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

String _periodPhrase(WeightPeriod period) => switch (period) {
  WeightPeriod.week => 'last 7 days',
  WeightPeriod.month => 'last 30 days',
  WeightPeriod.allTime => 'all time',
};

String _kg(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);
