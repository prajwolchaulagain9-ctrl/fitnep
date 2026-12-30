import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/client_health_measurements.dart';
import '../../../model/client/health_data_record.dart';
import '../../../model/client/weight_progress.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/client_health_data.dart';
import '../../../viewmodel/client/water_intake.dart';
import '../../../viewmodel/client/weight_history.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/progress_views.dart';
import 'nepal_day_refresher.dart';

const _failed = 'Could not load. Tap to try again.';

/// The health overview of the client Home, for every registered client
/// whatever their package status: six cards in a [FitSmartStack].
///
/// Each card watches only its own data, so one that fails leaves the others
/// alone. Sleep has no data source yet: it only says "Not connected" and never
/// shows readings.
class ClientHealthOverview extends ConsumerStatefulWidget {
  const ClientHealthOverview({required this.clientId, super.key});

  final String clientId;

  static const title = 'Health overview';
  static const bmiKey = Key('client_home_bmi_tile');
  static const weightKey = Key('client_home_weight_tile');
  static const waterKey = Key('client_home_water_tile');
  static const sleepKey = Key('client_home_sleep_tile');
  static const stepsKey = Key('client_home_steps_tile');
  static const weeklyWeightKey = Key('client_home_weekly_weight_tile');

  @override
  ConsumerState<ClientHealthOverview> createState() =>
      _ClientHealthOverviewState();
}

class _ClientHealthOverviewState extends ConsumerState<ClientHealthOverview>
    with AutomaticKeepAliveClientMixin {
  /// Scrolling down Home and back keeps the page of the stack and does not
  /// read the water again.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final clientId = widget.clientId;
    return Padding(
      key: const Key('client_home_health_overview'),
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: ClientHealthOverview.title),
          const SizedBox(height: AppSpacing.md),
          NepalDayRefresher(
            onRefresh: () {
              unawaited(
                ref.read(waterTrackerProvider(clientId).notifier).refresh(),
              );
              ref.invalidate(healthDataRecordsProvider);
            },
            child: FitSmartStack(
              label: ClientHealthOverview.title,
              equalCardHeights: true,
              cards: [
                FitSmartStackCard(
                  id: 'bmi',
                  label: 'BMI',
                  child: _BmiCard(clientId: clientId),
                ),
                FitSmartStackCard(
                  id: 'weight',
                  label: 'Current Weight',
                  child: _WeightCard(clientId: clientId),
                ),
                FitSmartStackCard(
                  id: 'water',
                  label: 'Water Intake',
                  child: _WaterCard(clientId: clientId),
                ),
                const FitSmartStackCard(
                  id: 'sleep',
                  label: 'Sleep Tracking',
                  child: _NotConnectedCard(
                    key: ClientHealthOverview.sleepKey,
                    icon: Icons.bedtime_outlined,
                    label: 'Sleep Tracking',
                    explanation:
                        'FitNep cannot read your sleep from a phone or watch '
                        'yet, so no sleep times are shown here.',
                  ),
                ),
                const FitSmartStackCard(
                  id: 'steps',
                  label: 'Steps Counter',
                  child: _StepsCard(),
                ),
                FitSmartStackCard(
                  id: 'weekly_weight',
                  label: 'Weekly Weight Progress',
                  child: _WeeklyWeightCard(clientId: clientId),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void _openProgress(BuildContext context) =>
    unawaited(context.pushNamed(AppRoutes.clientWellnessName));

void _reloadMeasurements(WidgetRef ref, String clientId) {
  ref.invalidate(clientMeasurementHistoryProvider(clientId));
  ref.invalidate(weightHistoryProvider(clientId));
  ref.invalidate(clientOnboardingProgressProvider(clientId));
}

/// The client's newest measurements, and what a card says without them.
({
  ClientHealthSnapshot? snapshot,
  bool loading,
  bool incomplete,
  String missingCaption,
})
_measurements(WidgetRef ref, String clientId) {
  final state = ref.watch(clientHealthSnapshotProvider(clientId));
  final snapshot = state.value;
  final loading = state.isLoading && snapshot == null;
  // A source could not be read: values may be old and missing ones unknown.
  final incomplete =
      !loading && (state.hasError || snapshot?.mayBeOutdated == true);
  return (
    snapshot: snapshot,
    loading: loading,
    incomplete: incomplete,
    missingCaption: loading
        ? 'Loading'
        : incomplete
        ? _failed
        : 'Not recorded yet',
  );
}

class _BmiCard extends ConsumerWidget {
  const _BmiCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = _measurements(ref, clientId);
    final bmi = data.snapshot?.bmi;
    return StatTile(
      compact: true,
      key: ClientHealthOverview.bmiKey,
      icon: Icons.speed_rounded,
      label: 'BMI',
      value: bmi == null ? '—' : bmi.bmi.toStringAsFixed(1),
      caption: bmi == null
          ? data.missingCaption
          : data.incomplete
          ? 'May be out of date'
          : bmi.category == null
          ? 'Tap for details'
          : bmi.headline,
      captionMaxLines: 4,
      tone: bmi == null ? FitTone.neutral : _bmiTone(bmi.category),
      onTap: bmi == null && data.incomplete
          ? () => _reloadMeasurements(ref, clientId)
          : () => _openProgress(context),
    );
  }
}

FitTone _bmiTone(BmiCategory? category) => switch (category) {
  BmiCategory.normalWeight => FitTone.success,
  BmiCategory.underweight || BmiCategory.overweight => FitTone.warning,
  BmiCategory.obesity => FitTone.danger,
  null => FitTone.brand,
};

class _WeightCard extends ConsumerWidget {
  const _WeightCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = _measurements(ref, clientId);
    final weight = data.snapshot?.weightKg;
    final height = data.snapshot?.heightCm;
    return StatTile(
      compact: true,
      key: ClientHealthOverview.weightKey,
      icon: Icons.monitor_weight_outlined,
      label: 'Current Weight',
      value: weight == null ? '—' : '${formatMeasurement(weight)} kg',
      caption: weight == null
          ? data.missingCaption
          : data.snapshot!.weightPending
          ? 'Pending sync'
          : data.incomplete
          ? 'May be out of date'
          : height == null
          ? 'Tap for details'
          : 'Height ${formatMeasurement(height)} cm',
      captionMaxLines: 4,
      tone: weight == null ? FitTone.neutral : FitTone.info,
      onTap: weight != null
          ? () => _openProgress(context)
          : data.loading
          ? null
          : data.incomplete
          ? () => _reloadMeasurements(ref, clientId)
          : () =>
                unawaited(context.pushNamed(AppRoutes.clientRecordWeightName)),
    );
  }
}

class _WaterCard extends ConsumerWidget {
  const _WaterCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = waterTrackerProvider(clientId);
    final state = ref.watch(provider);
    // After an error, older amounts are never shown.
    final tracker = state.hasError ? null : state.value;
    final failed = state.hasError && !state.isLoading;
    final total = tracker?.shownTotalMl;
    final percent = tracker?.percentOfTarget;
    final target = tracker == null ? null : formatWater(tracker.today.targetMl);
    return StatTile(
      compact: true,
      key: ClientHealthOverview.waterKey,
      icon: Icons.water_drop_outlined,
      label: 'Water Intake',
      value: total == null ? '—' : formatWater(total),
      caption: tracker == null
          ? (failed ? _failed : 'Loading')
          : [
              total == 0
                  ? 'Nothing logged yet today. Target: $target'
                  : percent == 100
                  ? '100%, $target target reached'
                  : '$percent% of $target',
              if (tracker.unsaved != null) 'One amount is not saved yet',
              if (tracker.outdated) 'May be out of date',
            ].join('. '),
      captionMaxLines: 5,
      tone: tracker == null ? FitTone.neutral : FitTone.info,
      detail: percent == null
          ? null
          : LinearProgressIndicator(
              value: percent / 100,
              minHeight: 6,
              color: fitToneChartColor(context, FitTone.info),
            ),
      onTap: failed
          ? () => unawaited(ref.read(provider.notifier).refresh())
          : () => unawaited(context.push(AppRoutes.clientWaterIntake)),
    );
  }
}

/// Today's steps as Health Data already read them from Health Connect. Missing
/// steps are never shown as 0. Without a connection a tap explains what is
/// needed; otherwise it opens Health Data.
class _StepsCard extends ConsumerWidget {
  const _StepsCard();

  static const _label = 'Steps Counter';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final reading = ref.watch(healthDataRecordsProvider);
    final today = HealthDataToday.fromRecords(
      reading.value?.records ?? const [],
    );
    final failed = reading.hasError || reading.value?.hasError == true;
    final allowed = ref
        .watch(healthPermissionsProvider)
        .contains(HealthPermission.steps);
    // While it reads again, the older reading is still there. It is not shown
    // after an error or once FitNep may no longer read steps.
    final steps = !failed && (allowed || today.isMock)
        ? today.totalSteps
        : null;
    return StatTile(
      compact: true,
      key: ClientHealthOverview.stepsKey,
      icon: Icons.directions_walk_rounded,
      label: _label,
      value: steps == null ? '—' : formatCount(steps),
      caption: steps != null
          ? today.isMock
                ? today.sourceDisplayLabel
                : 'Today, from Health Connect'
          : switch (status) {
              HealthConnectStatus.granted ||
              HealthConnectStatus.partiallyGranted =>
                !allowed
                    ? 'Steps are not allowed in Health Connect'
                    : reading.isLoading
                    ? 'Loading'
                    : failed
                    ? 'Could not read your steps'
                    : 'No steps recorded yet today',
              HealthConnectStatus.unavailable => 'Not available on this phone',
              HealthConnectStatus.needsInstall => 'Health Connect needed',
              HealthConnectStatus.denied => 'Permission not given',
              HealthConnectStatus.error => 'Could not check Health Connect',
              HealthConnectStatus.notRequested => 'Not connected',
            },
      captionMaxLines: 5,
      tone: steps == null ? FitTone.neutral : FitTone.info,
      onTap: steps != null || status.isConnected
          ? () => unawaited(context.push(AppRoutes.clientHealthData))
          : () => unawaited(_explain(context)),
    );
  }

  Future<void> _explain(BuildContext context) async {
    final open = await confirmAction(
      context,
      title: _label,
      message:
          'FitNep can show your daily steps from Health Connect on Android. '
          'You need:\n\n'
          '• a phone with Android 9 or newer\n'
          '• Health Connect on that phone, with an app or the phone itself '
          'recording your steps there\n'
          '• your permission, and Connect pressed on the Health Data page\n\n'
          'Steps are read only while you use FitNep. iPhones are not '
          'supported.',
      confirmLabel: 'Open Health Data',
      cancelLabel: 'Close',
    );
    if (open && context.mounted) {
      unawaited(context.push(AppRoutes.clientHealthData));
    }
  }
}

/// A figure without a data source. A tap explains why it is empty.
class _NotConnectedCard extends StatelessWidget {
  const _NotConnectedCard({
    required this.icon,
    required this.label,
    required this.explanation,
    super.key,
  });

  final IconData icon;
  final String label;
  final String explanation;

  @override
  Widget build(BuildContext context) => StatTile(
    compact: true,
    icon: icon,
    label: label,
    value: '—',
    caption: 'Not connected',
    tone: FitTone.neutral,
    onTap: () =>
        unawaited(explainInDialog(context, title: label, message: explanation)),
  );
}

/// The change in weight over the period Progress opens with, always named:
/// 7 days, or 30 days when the last 7 have too few weights.
class _WeeklyWeightCard extends ConsumerWidget {
  const _WeeklyWeightCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final submitted = ref.watch(clientMeasurementHistoryProvider(clientId));
    final merged = ref.watch(weightHistoryProvider(clientId));
    final loading =
        (submitted.isLoading && !submitted.hasValue && !submitted.hasError) ||
        (merged.isLoading && !merged.hasValue && !merged.hasError);
    final incomplete = !loading && (submitted.hasError || merged.hasError);
    final weights = loading
        ? const <WeightEntry>[]
        : chartWeights(merged: merged, submitted: submitted);
    final now = DateTime.now();
    final period = openingWeightPeriod(weights, now: now);
    final points = weightTrend(weights, period, now: now).points;
    final hasTrend = points.length >= 2;
    final change = hasTrend ? points.last.weightKg - points.first.weightKg : 0;
    final amount = formatMeasurement(change.abs().toDouble());
    final days = {for (final point in points) nepalDate(point.recordedAt)};
    final pending =
        !merged.hasError &&
        (merged.value ?? const []).any(
          (entry) =>
              entry.isPending && days.contains(nepalDate(entry.recordedAt)),
        );
    return StatTile(
      compact: true,
      key: ClientHealthOverview.weeklyWeightKey,
      icon: Icons.show_chart_rounded,
      label: 'Weekly Weight Progress',
      value: !hasTrend
          ? '—'
          : amount == '0'
          ? '0 kg'
          : '${change < 0 ? '↓' : '↑'} $amount kg',
      caption: loading
          ? 'Loading'
          : hasTrend
          ? [
              'Last ${period.label}',
              if (pending) 'Pending sync',
              if (incomplete) 'Some weights are missing',
            ].join('. ')
          : incomplete
          ? _failed
          : 'Record weight on two different days to see a trend',
      captionMaxLines: 5,
      tone: hasTrend ? FitTone.info : FitTone.neutral,
      detail: hasTrend
          ? TrendLineChart(
              semanticLabel: 'Weight trend, last ${period.label}',
              unit: ' kg',
              height: MediaQuery.textScalerOf(context).scale(60),
              points: weightTrendPoints(context, points),
            )
          : null,
      onTap: !hasTrend && incomplete
          ? () => _reloadMeasurements(ref, clientId)
          : () => _openProgress(context),
    );
  }
}
