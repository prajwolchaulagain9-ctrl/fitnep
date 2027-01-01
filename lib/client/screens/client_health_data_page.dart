import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/health_data_record.dart';
import '../../shared/data/friendly_error.dart';
import '../providers/background_step_sync.dart';
import '../providers/client_health_data.dart';
import '../data/health_connect_service.dart';
import '../providers/step_goal.dart';
import '../providers/step_upload.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../widgets/health_permissions.dart';
import '../widgets/step_goal_card.dart';

/// Connects the client's phone to FitNep through Health Connect and shows
/// today's steps and activity minutes with their source. Daily steps are saved
/// to the client's step history; everything else stays on the phone. No
/// fabricated readings are ever shown.
class ClientHealthDataPage extends ConsumerWidget {
  const ClientHealthDataPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final connected = status.isConnected;
    final allowed = ref.watch(healthPermissionsProvider);
    final upload = ref.watch(stepUploadProvider);
    final today = ref.watch(healthDataTodayProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: FitAppBar(title: 'Health Data'),
      body: FitPageList(
        onRefresh: () async {
          await ref
              .read(clientHealthDataConnectedProvider.notifier)
              .refreshStatus();
          ref.invalidate(healthDataRecordsProvider);
          ref.invalidate(stepGoalProvider(clientId));
          // Each section shows its own failure.
          await Future.wait<Object?>([
            ref.read(healthDataRecordsProvider.future),
            ref.read(stepGoalProvider(clientId).future),
          ]).then<void>((_) {}, onError: (Object _) {});
        },
        children: [
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Connect Your Health Data',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'FitNep can read your steps and activity minutes from your phone '
            'and show them alongside your meals, water and weight. Your daily '
            'steps are saved to your step history. Nothing is shared with your '
            'care team unless you choose to.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Steps today'),
          const SizedBox(height: AppSpacing.md),
          _StepsTodayCard(today: today, status: status, allowed: allowed),
          const SizedBox(height: AppSpacing.md),
          StepGoalCard(clientId: clientId, today: today),
          const SizedBox(height: AppSpacing.md),
          FitActionCard(
            key: const Key('client_health_data_step_history'),
            icon: Icons.calendar_month_outlined,
            title: 'Step history',
            subtitle:
                'Your saved daily steps, who can see them and how to '
                'delete them',
            onTap: () => context.push(AppRoutes.clientStepHistory),
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Activity minutes'),
          const SizedBox(height: AppSpacing.md),
          _ActivityMinutesTodayCard(
            today: today,
            status: status,
            allowed: allowed,
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Connection status'),
          const SizedBox(height: AppSpacing.md),
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconBadge(
                      icon: _statusIcon(status),
                      tone: _statusTone(status),
                      size: AppSizes.badgeSmall,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _statusTitle(status),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            _statusMessage(status, allowed),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                if (connected &&
                    allowed.length < HealthPermission.values.length) ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const Key('client_health_data_review_permissions'),
                      onPressed: () => reviewHealthPermissions(context),
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('Review permissions'),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: status == HealthConnectStatus.unavailable
                      ? _unavailableButton()
                      : connected
                      ? _disconnectButton(ref, context)
                      : status == HealthConnectStatus.needsInstall
                      ? _installButton(ref, context)
                      : status == HealthConnectStatus.error
                      ? _retryButton(ref)
                      : _connectButton(ref, context),
                ),
                if (connected || status == HealthConnectStatus.denied) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const Key('client_health_data_settings'),
                      onPressed: () => openHealthConnect(
                        context,
                        ref.read(healthConnectServiceProvider).openSettings,
                      ),
                      child: const Text('Health Connect settings'),
                    ),
                  ),
                ],
                if (connected && upload is StepUploadFailed) ...[
                  const SizedBox(height: AppSpacing.md),
                  FitInlineError(
                    title: 'Steps not saved yet',
                    message: friendlyErrorMessage(
                      upload.error,
                      action: 'save your steps',
                    ),
                    onRetry: () => ref.invalidate(healthDataRecordsProvider),
                  ),
                ],
              ],
            ),
          ),
          if (connected && allowed.contains(HealthPermission.steps)) ...[
            const SizedBox(height: AppSpacing.md),
            const _BackgroundSavingNotice(),
          ],
          const SizedBox(height: AppSpacing.section),
          _RecordsSection(status: status, allowed: allowed),
          const SizedBox(height: AppSpacing.section),
          if (!connected)
            FitNotice(
              tone: FitTone.info,
              icon: Icons.info_outline_rounded,
              message:
                  'FitNep reads steps and activity through Health Connect on '
                  'Android 9 and newer. Another app or your phone must record '
                  'them there. No readings are shown until your phone shares '
                  'them.',
              action:
                  status == HealthConnectStatus.unavailable ||
                      status == HealthConnectStatus.needsInstall ||
                      status == HealthConnectStatus.error
                  ? null
                  : TextButton(
                      onPressed: () => _connect(ref, context),
                      child: const Text('Try connecting'),
                    ),
            ),
        ],
      ),
    );
  }

  IconData _statusIcon(HealthConnectStatus status) => switch (status) {
    HealthConnectStatus.granted => Icons.check_circle_rounded,
    HealthConnectStatus.unavailable => Icons.cloud_off_outlined,
    HealthConnectStatus.partiallyGranted => Icons.remove_circle_outlined,
    HealthConnectStatus.denied => Icons.block_rounded,
    HealthConnectStatus.error => Icons.error_outline_rounded,
    _ => Icons.cloud_off_outlined,
  };

  FitTone _statusTone(HealthConnectStatus status) => switch (status) {
    HealthConnectStatus.granted => FitTone.success,
    HealthConnectStatus.unavailable => FitTone.danger,
    HealthConnectStatus.partiallyGranted => FitTone.warning,
    HealthConnectStatus.denied => FitTone.warning,
    HealthConnectStatus.error => FitTone.danger,
    _ => FitTone.danger,
  };

  String _statusTitle(HealthConnectStatus status) => switch (status) {
    HealthConnectStatus.granted => 'Connected',
    HealthConnectStatus.unavailable => 'Health Connect Unavailable',
    HealthConnectStatus.needsInstall => 'Health Connect Needed',
    HealthConnectStatus.partiallyGranted => 'Partially Connected',
    HealthConnectStatus.denied => 'Permission Denied',
    HealthConnectStatus.error => 'Connection Error',
    _ => 'Not Connected',
  };

  String _statusMessage(
    HealthConnectStatus status,
    Set<HealthPermission> allowed,
  ) => switch (status) {
    HealthConnectStatus.granted =>
      'Your phone is sharing activity data with FitNep.'
          '${switch ((allowed.contains(HealthPermission.distance), allowed.contains(HealthPermission.calories))) {
            (true, true) => '',
            (false, true) => ' Distance is optional and not allowed.',
            (true, false) => ' Active calories are optional and not allowed.',
            (false, false) => ' Distance and active calories are optional and not allowed.',
          }}',
    HealthConnectStatus.unavailable =>
      'Health Connect is not available on this device.',
    HealthConnectStatus.needsInstall =>
      'Install or update the Health Connect app, then connect.',
    HealthConnectStatus.partiallyGranted =>
      '${missingHealthDataText(allowed) ?? 'Some permissions are missing.'} '
          'FitNep still shows what you allowed.',
    HealthConnectStatus.denied =>
      'Permission was denied. FitNep will not read your activity data. '
          'You can allow it in Health Connect settings, then connect again.',
    HealthConnectStatus.error =>
      'Could not check Health Connect status. Try again.',
    _ => 'Connect your phone to track steps and activity.',
  };

  Widget _retryButton(WidgetRef ref) {
    return FilledButton.icon(
      key: const Key('client_health_data_retry'),
      onPressed: () =>
          ref.read(clientHealthDataConnectedProvider.notifier).refreshStatus(),
      icon: const Icon(Icons.refresh_rounded),
      label: const Text('Try again'),
    );
  }

  Widget _connectButton(WidgetRef ref, BuildContext context) {
    return FilledButton.icon(
      key: const Key('client_health_data_connect'),
      onPressed: () => _connect(ref, context),
      icon: const Icon(Icons.phone_android_rounded),
      label: const Text('Connect Health Data'),
    );
  }

  Widget _disconnectButton(WidgetRef ref, BuildContext context) {
    return FilledButton.icon(
      key: const Key('client_health_data_disconnect'),
      style: destructiveButtonStyle(context),
      onPressed: () => _confirmDisconnect(ref, context),
      icon: const Icon(Icons.block_rounded),
      label: const Text('Disconnect Health Data'),
    );
  }

  Widget _installButton(WidgetRef ref, BuildContext context) {
    return FilledButton.icon(
      key: const Key('client_health_data_install'),
      onPressed: () => openHealthConnect(
        context,
        ref.read(healthConnectServiceProvider).install,
      ),
      icon: const Icon(Icons.download_rounded),
      label: const Text('Get Health Connect'),
    );
  }

  Widget _unavailableButton() {
    return OutlinedButton.icon(
      key: const Key('client_health_data_unavailable'),
      onPressed: null,
      icon: const Icon(Icons.block_rounded),
      label: const Text('Not available'),
    );
  }

  Future<void> _confirmDisconnect(WidgetRef ref, BuildContext context) async {
    final confirmed = await confirmAction(
      context,
      title: 'Disconnect Health Data?',
      confirmLabel: 'Disconnect',
      cancelLabel: 'Cancel',
      destructive: true,
      message:
          'FitNep will stop accessing your step count and activity data. '
          'Your previously recorded health data will not be deleted, but '
          'FitNep will not read or save any new data until you reconnect. You '
          'can reconnect at any time from this screen. Android keeps the '
          'permission until you remove it in Health Connect settings.',
    );
    if (!context.mounted || confirmed != true) return;
    await _disconnect(ref, context);
  }

  Future<void> _disconnect(WidgetRef ref, BuildContext context) async {
    final notifier = ref.read(clientHealthDataConnectedProvider.notifier);
    try {
      await notifier.disconnect();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        'FitNep stopped reading, but could not save your choice on this '
        'phone. Remove the permission in Health Connect settings to be sure.',
        tone: FitTone.warning,
      );
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showMessage(
      'Health data disconnected. FitNep will stop reading your activity data.',
      tone: FitTone.info,
    );
  }

  Future<void> _connect(WidgetRef ref, BuildContext context) async {
    // Navigate to the permission explanation screen first. The Continue
    // button there opens the permission request screen, which calls
    // notifier.connect() to trigger the actual system permission request.
    context.push(AppRoutes.clientHealthPermissionExplanation);
  }
}

/// Shows today's total steps from the health-data repository, with source
/// indicator and recording date.
class _StepsTodayCard extends ConsumerWidget {
  const _StepsTodayCard({
    required this.today,
    required this.status,
    required this.allowed,
  });

  final AsyncValue<HealthDataToday> today;
  final HealthConnectStatus status;
  final Set<HealthPermission> allowed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return today.when(
      data: (todayData) => _MetricCard(
        icon: Icons.directions_walk_rounded,
        label: 'Steps today',
        value: todayData.totalSteps?.toString() ?? '—',
        caption: _caption(
          todayData,
          todayData.totalSteps,
          status,
          allowed.contains(HealthPermission.steps)
              ? null
              : 'Steps are not allowed in Health Connect.',
        ),
        tone: todayData.totalSteps != null ? FitTone.info : FitTone.neutral,
        isMock: todayData.isMock,
      ),
      loading: () => _MetricCard(
        icon: Icons.directions_walk_rounded,
        label: 'Steps today',
        value: '—',
        caption: 'Loading',
        tone: FitTone.neutral,
        isMock: false,
      ),
      error: (error, _) => _MetricCard(
        icon: Icons.directions_walk_rounded,
        label: 'Steps today',
        value: '—',
        caption: 'Could not load',
        tone: FitTone.danger,
        isMock: false,
        error: _loadFailure(error),
      ),
    );
  }
}

/// Shows today's total active minutes from the health-data repository, with
/// source indicator and recording date.
class _ActivityMinutesTodayCard extends ConsumerWidget {
  const _ActivityMinutesTodayCard({
    required this.today,
    required this.status,
    required this.allowed,
  });

  final AsyncValue<HealthDataToday> today;
  final HealthConnectStatus status;
  final Set<HealthPermission> allowed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return today.when(
      data: (todayData) => _MetricCard(
        icon: Icons.fitness_center_rounded,
        label: 'Activity minutes',
        value: todayData.totalActiveMinutes?.toString() ?? '—',
        caption: _caption(
          todayData,
          todayData.totalActiveMinutes,
          status,
          allowed.contains(HealthPermission.activity)
              ? null
              : 'Activity is not allowed in Health Connect.',
        ),
        tone: todayData.totalActiveMinutes != null
            ? FitTone.info
            : FitTone.neutral,
        isMock: todayData.isMock,
      ),
      loading: () => _MetricCard(
        icon: Icons.fitness_center_rounded,
        label: 'Activity minutes',
        value: '—',
        caption: 'Loading',
        tone: FitTone.neutral,
        isMock: false,
      ),
      error: (error, _) => _MetricCard(
        icon: Icons.fitness_center_rounded,
        label: 'Activity minutes',
        value: '—',
        caption: 'Could not load',
        tone: FitTone.danger,
        isMock: false,
        error: _loadFailure(error),
      ),
    );
  }
}

/// [notAllowed] says that this figure lacks its permission. Null when it does
/// not.
String _caption(
  HealthDataToday today,
  int? value,
  HealthConnectStatus status,
  String? notAllowed,
) => value != null
    ? '${today.latestRecordedAtDisplay ?? ''} · ${today.sourceDisplayLabel}'
    : switch (status) {
        HealthConnectStatus.granted || HealthConnectStatus.partiallyGranted =>
          notAllowed ?? 'Nothing recorded yet today',
        HealthConnectStatus.error => 'Could not check Health Connect',
        _ => 'Not connected',
      };

String _loadFailure(Object error) =>
    friendlyErrorMessage(error, action: 'load your health data');

/// A metric card that shows today's value, source indicator, and recording date.
class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
    required this.tone,
    this.isMock = false,
    this.error,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;
  final FitTone tone;
  final bool isMock;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(icon: icon, tone: tone, size: AppSizes.badgeSmall),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    if (error != null)
                      Text(
                        error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      )
                    else
                      // Wraps on narrow phones and with large text.
                      Wrap(
                        spacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            value,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (isMock) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                                vertical: AppSpacing.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: AppRadius.medium,
                              ),
                              child: Text(
                                'MOCK DATA',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ] else ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                                vertical: AppSpacing.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.secondaryContainer,
                                borderRadius: AppRadius.medium,
                              ),
                              child: Text(
                                'HEALTH CONNECT',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSecondaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      caption,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shows the list of health data records with source labels.
class _RecordsSection extends ConsumerWidget {
  const _RecordsSection({required this.status, required this.allowed});

  final HealthConnectStatus status;
  final Set<HealthPermission> allowed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(healthDataRecordsProvider);
    final earlier = ref.watch(lastHealthRecordsProvider);
    return records.when(
      data: (result) {
        if (result.isLoading) {
          return const FitLoadingState(label: 'Loading health data…');
        }
        // Without a connection there is nothing to load, so nothing failed.
        final notConnected = switch (status) {
          HealthConnectStatus.notRequested ||
          HealthConnectStatus.denied ||
          HealthConnectStatus.unavailable ||
          HealthConnectStatus.needsInstall => true,
          _ => false,
        };
        if (result.hasError && !notConnected) {
          final error = FitInlineError(
            title: earlier.isEmpty
                ? 'Could not load health data'
                : 'Could not refresh health data',
            message: [
              result.error ?? 'An unexpected error occurred.',
              if (earlier.isNotEmpty) 'Showing the last reading.',
            ].join(' '),
            onRetry: () async {
              // The connection itself may be what failed.
              await ref
                  .read(clientHealthDataConnectedProvider.notifier)
                  .refreshStatus();
              if (context.mounted) ref.invalidate(healthDataRecordsProvider);
            },
          );
          if (earlier.isEmpty) return error;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              error,
              _RecordsCard(records: earlier),
            ],
          );
        }
        if (!result.hasData) {
          return FitEmptyState(
            icon: Icons.info_outline_rounded,
            title: 'No health data yet',
            message: status == HealthConnectStatus.partiallyGranted
                ? 'Health Connect has nothing for the last 30 days in the data '
                      'you allowed.'
                : status.isConnected
                ? 'Health Connect has no steps or activity for the last 30 '
                      'days. An app or your phone must record them there.'
                : 'Connect your phone to see steps and activity minutes.',
          );
        }
        return _RecordsCard(records: result.records);
      },
      loading: () => const FitLoadingState(label: 'Loading health data…'),
      error: (error, _) => FitInlineError(
        title: 'Could not load health data',
        message: _loadFailure(error),
        onRetry: () => ref.invalidate(healthDataRecordsProvider),
      ),
    );
  }
}

class _RecordsCard extends StatelessWidget {
  const _RecordsCard({required this.records});

  final List<HealthDataRecord> records;

  @override
  Widget build(BuildContext context) => FitCard(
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
        for (final record in records) _RecordTile(record: record),
      ],
    ),
  );
}

/// Whether FitNep may save steps while it is closed, and how to allow it.
class _BackgroundSavingNotice extends ConsumerStatefulWidget {
  const _BackgroundSavingNotice();

  @override
  ConsumerState<_BackgroundSavingNotice> createState() =>
      _BackgroundSavingNoticeState();
}

class _BackgroundSavingNoticeState
    extends ConsumerState<_BackgroundSavingNotice> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) {
    final saving = ref.watch(backgroundStepSyncProvider);
    // A failed check keeps its older value, which may no longer be true.
    if (saving.hasError) {
      return FitNotice(
        key: const Key('client_health_data_background_stopped'),
        tone: FitTone.warning,
        title: 'Background saving is not running',
        message:
            'FitNep could not start it. Your steps are saved when you open '
            'FitNep.',
        action: TextButton(
          onPressed: () => ref.invalidate(backgroundStepSyncProvider),
          child: const Text('Try again'),
        ),
      );
    }
    return switch (saving.value) {
      BackgroundSaving.on => const FitNotice(
        key: Key('client_health_data_background_on'),
        tone: FitTone.success,
        icon: Icons.cloud_sync_rounded,
        title: 'Background saving is on',
        message:
            'FitNep can also save your daily steps for a while after you leave '
            'the app. The rest is saved when you open FitNep. You can turn '
            'this off in Health Connect settings.',
      ),
      BackgroundSaving.notRemembered => const FitNotice(
        key: Key('client_health_data_background_not_remembered'),
        tone: FitTone.info,
        icon: Icons.schedule_rounded,
        title: 'Background saving is off',
        message:
            'You signed in without Remember me, so FitNep saves your steps only '
            'while it is open. To change this, sign out and sign in again with '
            'Remember me.',
      ),
      BackgroundSaving.notAllowed => FitNotice(
        key: const Key('client_health_data_background_off'),
        icon: Icons.schedule_rounded,
        tone: FitTone.info,
        title: 'Background saving is off',
        message:
            'Your steps are saved when you open FitNep. You can also let it '
            'read and save your daily steps after you leave the app.',
        action: TextButton(
          key: const Key('client_health_data_background_allow'),
          onPressed: _asking ? null : _allow,
          child: const Text('Allow background saving'),
        ),
      ),
      BackgroundSaving.unsupported => const FitNotice(
        key: Key('client_health_data_background_unsupported'),
        tone: FitTone.neutral,
        title: 'Background saving is not available',
        message:
            'Health Connect on this phone cannot be read while FitNep is '
            'closed. Your steps are saved when you open FitNep.',
      ),
      null => const SizedBox.shrink(),
    };
  }

  Future<void> _allow() async {
    setState(() => _asking = true);
    HealthBackgroundAccess? access;
    try {
      access = await ref.read(backgroundStepSyncProvider.notifier).allow();
    } catch (_) {
      // Reported below.
    }
    if (!mounted) return;
    setState(() => _asking = false);
    if (access == HealthBackgroundAccess.granted) return;
    ScaffoldMessenger.of(context).showMessage(
      'Background saving was not allowed. You can allow it in Health Connect '
      'settings.',
      tone: FitTone.warning,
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
        formatHealthRecord(record),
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
        ],
      ),
    );
  }
}
