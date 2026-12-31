import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/client/health_data_record.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// A dedicated screen that shows the client's daily activity: steps, distance,
/// active minutes and estimated calories read from the device.
///
/// Values are read-only and labelled with their source ("HEALTH CONNECT" or
/// "MOCK DATA") so demo data is never presented as real device readings.
class ClientActivityPage extends ConsumerWidget {
  const ClientActivityPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(healthDataTodayProvider);

    return Scaffold(
      appBar: FitAppBar(
        title: 'Daily Activity',
        subtitle: DateFormat.yMMMd().format(DateTime.now()),
      ),
      body: FitPageList(
        onRefresh: () async {
          ref.invalidate(healthDataRecordsProvider);
          await ref.read(healthDataRecordsProvider.future);
        },
        children: [
          const SizedBox(height: AppSpacing.lg),
          _DataSourceBanner(today: today),
          const SizedBox(height: AppSpacing.section),
          _MetricGrid(today: today),
          const SizedBox(height: AppSpacing.section),
          _RecordsSection(),
        ],
      ),
    );
  }
}

/// A banner that identifies whether the displayed data comes from Health
/// Connect or from demo fixtures.
class _DataSourceBanner extends ConsumerWidget {
  const _DataSourceBanner({required this.today});

  final AsyncValue<HealthDataToday> today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return today.when(
      data: (todayData) => FitNotice(
        title: todayData.isMock
            ? 'DEMO DATA — NOT FROM YOUR DEVICE'
            : 'Synced from Health Connect',
        message: todayData.isMock
            ? 'These figures are demo/sample data used for testing and '
                  'development. They are not synchronised from your device.'
            : 'Steps, distance, active minutes and estimated calories are '
                  'read from your phone through Health Connect.',
        tone: todayData.isMock ? FitTone.warning : FitTone.info,
        icon: todayData.isMock
            ? Icons.flash_on_rounded
            : Icons.phone_android_rounded,
      ),
      loading: () => const FitLoadingState(label: 'Loading…'),
      // The metric grid owns the shared load error and retry action.
      error: (_, _) => const SizedBox.shrink(),
    );
  }
}

/// A 2x2 grid of the four daily activity measurements.
class _MetricGrid extends ConsumerWidget {
  const _MetricGrid({required this.today});

  final AsyncValue<HealthDataToday> today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return today.when(
      data: (todayData) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (todayData.hasData) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: todayData.isMock
                      ? Theme.of(context).colorScheme.primaryContainer
                      : Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: AppRadius.medium,
                ),
                child: Text(
                  todayData.sourceDisplayLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: todayData.isMock
                        ? Theme.of(context).colorScheme.onPrimaryContainer
                        : Theme.of(context).colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ActivityCard(
                  icon: Icons.directions_walk_rounded,
                  label: 'Steps',
                  value: todayData.hasData
                      ? todayData.totalSteps.toString()
                      : '—',
                  unit: 'steps',
                  hasData: todayData.hasData,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _ActivityCard(
                  icon: Icons.route_rounded,
                  label: 'Distance',
                  value:
                      todayData.hasData && todayData.totalDistanceMeters != null
                      ? '${_formatDistanceKm(todayData.totalDistanceMeters!)} km'
                      : '—',
                  unit: 'distance',
                  hasData:
                      todayData.hasData &&
                      todayData.totalDistanceMeters != null,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ActivityCard(
                  icon: Icons.fitness_center_rounded,
                  label: 'Active Minutes',
                  value: todayData.hasData
                      ? todayData.totalActiveMinutes.toString()
                      : '—',
                  unit: 'minutes',
                  hasData: todayData.hasData,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _ActivityCard(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Estimated Calories',
                  value:
                      todayData.hasData &&
                          todayData.totalActiveCaloriesKcal != null
                      ? '${_formatCalories(todayData.totalActiveCaloriesKcal!)} kcal'
                      : '—',
                  unit: 'calories',
                  hasData:
                      todayData.hasData &&
                      todayData.totalActiveCaloriesKcal != null,
                ),
              ),
            ],
          ),
        ],
      ),
      loading: () => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ActivityCard.skeleton(label: 'Steps'),
          const SizedBox(height: AppSpacing.md),
          _ActivityCard.skeleton(label: 'Distance'),
          const SizedBox(height: AppSpacing.md),
          _ActivityCard.skeleton(label: 'Active Minutes'),
          const SizedBox(height: AppSpacing.md),
          _ActivityCard.skeleton(label: 'Estimated Calories'),
        ],
      ),
      error: (error, _) => FitInlineError(
        title: 'Could not load activity data',
        message: friendlyErrorMessage(error, action: 'load your activity'),
        onRetry: () => ref.invalidate(healthDataRecordsProvider),
      ),
    );
  }

  static String _formatDistanceKm(double meters) {
    final km = meters / 1000.0;
    return km == km.roundToDouble()
        ? km.toStringAsFixed(0)
        : km.toStringAsFixed(1);
  }

  static String _formatCalories(double kcal) {
    return kcal == kcal.roundToDouble()
        ? kcal.toStringAsFixed(0)
        : kcal.toStringAsFixed(1);
  }
}

/// A single activity metric card.
class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.hasData,
  });

  /// A shimmering placeholder shown while data loads.
  const _ActivityCard.skeleton({required this.label})
    : icon = Icons.directions_walk_rounded,
      value = '—',
      unit = '',
      hasData = false;

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final bool hasData;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSkeleton = unit.isEmpty;

    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(
                icon: icon,
                tone: isSkeleton ? FitTone.neutral : FitTone.brand,
                size: AppSizes.badgeSmall,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!isSkeleton && unit.isNotEmpty)
                      Text(
                        unit,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (isSkeleton)
            Container(
              height: 40,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: AppRadius.small,
              ),
            )
          else
            Text(
              value,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          if (!hasData)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                'Not connected',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows the list of recent activity records with source labels.
class _RecordsSection extends ConsumerWidget {
  const _RecordsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(healthDataRecordsProvider);
    return records.when(
      data: (result) {
        if (result.isLoading || result.hasError || !result.hasData) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: 'Recent activity',
              subtitle: 'Each record is labelled with its source.',
            ),
            const SizedBox(height: AppSpacing.md),
            FitCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: AppLayout.cardPadding,
                    child: Text(
                      'Recent activity',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const Divider(height: 1),
                  for (final record in result.records)
                    _RecordTile(record: record),
                ],
              ),
            ),
          ],
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (error, _) => const SizedBox.shrink(),
    );
  }
}

/// One row in the recent activity list, with an explicit source label.
class _RecordTile extends StatelessWidget {
  const _RecordTile({required this.record});

  final HealthDataRecord record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: IconBadge(
        icon: record.isMock
            ? Icons.flash_on_rounded
            : Icons.phone_android_rounded,
        tone: record.isMock ? FitTone.info : FitTone.brand,
        size: AppSizes.badgeSmall,
      ),
      title: Text(
        '${record.steps} steps · ${record.activeMinutes} min',
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            record.recordedAtDisplay,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: record.isMock
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.secondaryContainer,
                  borderRadius: AppRadius.medium,
                ),
                child: Text(
                  record.sourceDisplayLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: record.isMock
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'isMock: ${record.isMock}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
