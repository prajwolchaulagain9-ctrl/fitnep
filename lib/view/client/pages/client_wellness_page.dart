import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/client_health_measurements.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../model/notifications/weight_reminder_schedule.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_bmi_check_in_card.dart';
import '../widgets/client_dashboard_cards.dart';

/// BMI, plan-based check-ins and weight history from submitted intake versions.
class ClientWellnessPage extends ConsumerWidget {
  const ClientWellnessPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(clientHealthSnapshotProvider(clientId));
    final history = ref.watch(clientWeightHistoryProvider(clientId));

    Future<void> refresh() async {
      ref.invalidate(clientWeightHistoryProvider(clientId));
      ref.invalidate(reminderPreferencesProvider(clientId));
      await Future.wait<Object?>([
        ref.read(clientHealthSnapshotProvider(clientId).future),
        ref.read(clientBmiCheckInProvider(clientId).future),
      ]).then<void>((_) {}, onError: (Object _) {});
    }

    final bmi = snapshot.value?.bmi;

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
                  ClientBmiCheckInCard(clientId: clientId),
                  const SizedBox(height: 16),
                  _WeightUpdateCard(clientId: clientId),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Record weight'),
                  const SizedBox(height: 12),
                  _RecordWeightCard(clientId: clientId),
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
                  const SizedBox(height: 16),
                  const _HowWeightUpdates(),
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

class _WeightHistory extends StatelessWidget {
  const _WeightHistory({required this.entries});

  final List<WeightEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    String shortDate(DateTime at) =>
        localizations.formatShortMonthDay(nepalWallClock(at));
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
          TrendLineChart(
            semanticLabel: 'Weight history',
            unit: ' kg',
            points: [
              for (final entry in entries)
                TrendPoint(shortDate(entry.recordedAt), entry.weightKg),
            ],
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
