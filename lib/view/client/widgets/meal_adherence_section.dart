import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/meal_adherence_summary.dart';
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The client's meal adherence for the last seven days, from the server's
/// counts. Read-only, and never shows meal names or plan content.
class MealAdherenceSection extends ConsumerWidget {
  const MealAdherenceSection({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adherence = ref.watch(clientMealAdherenceProvider(clientId));
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return adherence.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => FitCard(
        key: const Key('client_wellness_adherence_error'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your meal adherence could not be loaded.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('client_wellness_adherence_retry'),
              onPressed: () =>
                  ref.invalidate(clientMealAdherenceProvider(clientId)),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
      data: (report) => report.hasAnyPlan
          ? _AdherenceCard(report: report)
          : FitCard(
              key: const Key('client_wellness_adherence_empty'),
              child: Text(
                'No meals were planned for you in the last 7 days. Your '
                'adherence will appear here once your published meal plan '
                'has meals.',
                style: muted,
              ),
            ),
    );
  }
}

class _AdherenceCard extends StatelessWidget {
  const _AdherenceCard({required this.report});

  final MealAdherenceReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = report.todayEntry;
    return FitCard(
      key: const Key('client_wellness_adherence'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Last 7 days', style: theme.textTheme.labelLarge),
          const SizedBox(height: 12),
          if (today != null) _TodaySummary(day: today),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 4),
          for (final day in report.pastDays) _PastDayRow(day: day),
          const SizedBox(height: 8),
          Text(
            'Logged meals count as followed. Skipped and not recorded meals '
            'count as not followed.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Today's provisional figure, kept apart from finished days.
class _TodaySummary extends StatelessWidget {
  const _TodaySummary({required this.day});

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
        key: const Key('client_wellness_adherence_today'),
        style: muted,
      );
    }
    final percent = day.adherencePercent;
    final headline = percent == null ? 'Nothing due yet' : '$percent%';
    return Semantics(
      key: const Key('client_wellness_adherence_today'),
      container: true,
      label:
          'So far today, ${percent == null ? 'nothing due yet' : '$percent percent'}. '
          '${_countsSentence(day)}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Wraps at narrow widths and large text instead of overflowing.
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
            headline,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          _Counts(day: day),
          if (day.upcoming > 0) ...[
            const SizedBox(height: 8),
            Text(
              day.upcoming == 1
                  ? '1 meal is not due yet. It is not counted until its time '
                        'has passed or you record it.'
                  : '${day.upcoming} meals are not due yet. They are not '
                        'counted until their time has passed or you record '
                        'them.',
              style: muted,
            ),
          ],
        ],
      ),
    );
  }
}

class _PastDayRow extends StatelessWidget {
  const _PastDayRow({required this.day});

  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(day.day);
    final percent = day.adherencePercent;
    final value = !day.hasPlan
        ? 'No plan'
        : percent == null
        ? 'Not measured'
        : '$percent%';
    return Semantics(
      key: ValueKey('client_wellness_adherence_day_${day.date}'),
      container: true,
      label: day.hasPlan
          ? '$date, ${percent == null ? 'not measured' : '$percent percent'}. '
                '${_countsSentence(day)}'
          : '$date, no meals planned.',
      excludeSemantics: true,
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
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: day.hasPlan && percent != null
                        ? FontWeight.w700
                        : null,
                    color: day.hasPlan && percent != null
                        ? null
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (day.hasPlan) ...[
              if (percent != null) ...[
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
              const SizedBox(height: 6),
              _Counts(day: day),
            ],
          ],
        ),
      ),
    );
  }
}

/// Each count with its own icon and word, so none relies on colour.
class _Counts extends StatelessWidget {
  const _Counts({required this.day});

  final MealAdherenceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    Widget count(IconData icon, String label, int value) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(child: Text('$label $value', style: style)),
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
