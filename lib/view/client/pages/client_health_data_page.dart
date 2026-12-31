import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/client/health_data_record.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authentication/authentication_controller.dart'
    show authenticationStateProvider;
import '../../../viewmodel/client/client_health_data.dart';
import '../../../viewmodel/client/health_connect_service.dart'
    show HealthConnectService;
import '../../../viewmodel/client/health_data_sync_controller.dart'
    show healthDataSyncControllerProvider;
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

const _hcUiTag = 'HealthConnectUI';

/// Connect the client's phone to FitNep so steps and activity minutes are
/// tracked automatically. Part 3 of "Connect My Phone's Health Data": real
/// Health Connect permission handling replaces the Part 1 toggle. Part 4 adds
/// mock fixture data for development and demonstration. Part 5 integrates the
/// health-data repository with the client dashboard: today's steps and
/// activity minutes are shown with a source indicator, and pull-to-refresh
/// updates the data. No fabricated readings are ever shown.
class ClientHealthDataPage extends ConsumerWidget {
  const ClientHealthDataPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final connected = status == HealthConnectStatus.granted;
    final today = ref.watch(healthDataTodayProvider);
    final authState = ref.watch(authenticationStateProvider);
    final uid = authState.asData?.value?.uid;
    final lastSync = uid != null && connected
        ? ref.watch(healthDataLastSyncProvider(uid))
        : null;
    final backgroundReadSupported = ref.watch(healthConnectBackgroundReadSupportedProvider);
    final backgroundReadPermission = ref.watch(healthConnectBackgroundReadPermissionProvider);
    final todayDesc = today.when(
      data: (d) =>
          'steps=${d.totalSteps} minutes=${d.totalActiveMinutes} hasData=${d.hasData} source=${d.sourceDisplayLabel}',
      loading: () => 'loading',
      error: (Object e, StackTrace s) => 'error',
    );
    debugPrint(
        '$_hcUiTag · build → status=$status connected=$connected today=$todayDesc');
    final theme = Theme.of(context);

    return Scaffold(
      appBar: FitAppBar(title: 'Health Data'),
      body: FitPageList(
        onRefresh: () async {
          ref.invalidate(healthDataRecordsProvider);
          await ref.read(healthDataRecordsProvider.future);
          await ref.read(healthDataSyncControllerProvider.notifier).sync();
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
            'and show them alongside your meals, water and weight. Nothing is '
            'shared with your care team unless you choose to.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Steps today'),
          const SizedBox(height: AppSpacing.md),
          _StepsTodayCard(today: today),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Activity minutes'),
          const SizedBox(height: AppSpacing.md),
          _ActivityMinutesTodayCard(today: today),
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
                            _statusMessage(status),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (lastSync != null)
                            lastSync.when(
                              data: (lastSyncTime) => Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpacing.xxs,
                                ),
                                child: Text(
                                  lastSyncTime == null
                                      ? 'Not synchronized yet'
                                      : 'Last synced: ${DateFormat.yMd().add_jm().format(lastSyncTime.toLocal())}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color:
                                        theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              loading: () => Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpacing.xxs,
                                ),
                                child: Text(
                                  'Last synced: Checking…',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color:
                                        theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              error: (error, stackTrace) => const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: status == HealthConnectStatus.unavailable
                      ? _unavailableButton()
                      : connected
                      ? _disconnectButton(ref, context)
                      : _connectButton(ref, context, status),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          _BackgroundSyncStatusBanner(
            supported: backgroundReadSupported,
            permission: backgroundReadPermission,
            onRequestPermission: () async {
              final service = HealthConnectService();
              await service.requestBackgroundReadPermission();
              ref.invalidate(healthConnectBackgroundReadPermissionProvider);
            },
          ),
          const SizedBox(height: AppSpacing.section),
          _RecordsSection(),
          const SizedBox(height: AppSpacing.section),
          if (!connected)
            FitNotice(
              tone: FitTone.info,
              icon: Icons.info_outline_rounded,
              message:
                  'Real Health Connect permission handling is available on '
                  'Android. Tap Connect to review and grant the step count and '
                  'activity permissions FitNep needs. No readings are shown '
                  'until your phone shares them.',
              action: status == HealthConnectStatus.unavailable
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
    HealthConnectStatus.partiallyGranted => 'Partially Connected',
    HealthConnectStatus.denied => 'Permission Denied',
    HealthConnectStatus.error => 'Connection Error',
    _ => 'Not Connected',
  };

  String _statusMessage(HealthConnectStatus status) => switch (status) {
    HealthConnectStatus.granted =>
      'Your phone is sharing activity data with FitNep.',
    HealthConnectStatus.unavailable =>
      'Health Connect is not available on this device.',
    HealthConnectStatus.partiallyGranted => 'Some permissions were granted. Steps and activity data may be incomplete.',
    HealthConnectStatus.denied =>
      'Permission was denied. FitNep will not read your activity data. '
          'You can try again or revoke through Android Health Connect settings.',
    HealthConnectStatus.error =>
      'Could not check Health Connect status. Try again.',
    _ => 'Connect your phone to track steps and activity.',
  };

  Widget _connectButton(
    WidgetRef ref,
    BuildContext context,
    HealthConnectStatus status,
  ) {
    final canConnect = status != HealthConnectStatus.granted;
    return FilledButton.icon(
      key: const Key('client_health_data_connect'),
      onPressed: canConnect ? () => _connect(ref, context) : null,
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
          'FitNep will not read any new data until you reconnect. You can '
          'reconnect at any time from this screen.',
    );
    if (!context.mounted || confirmed != true) return;
    await _disconnect(ref, context);
  }

  Future<void> _disconnect(WidgetRef ref, BuildContext context) async {
    final notifier = ref.read(clientHealthDataConnectedProvider.notifier);
    await notifier.disconnect();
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
  const _StepsTodayCard({required this.today});

  final AsyncValue<HealthDataToday> today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncStatus = ref.watch(healthDataSyncControllerProvider);
    return today.when(
      data: (todayData) => _MetricCard(
        icon: Icons.directions_walk_rounded,
        label: 'Steps today',
        value: todayData.hasData ? todayData.totalSteps.toString() : '—',
        caption: todayData.hasData
            ? '${todayData.latestRecordedAtDisplay ?? ''} · ${todayData.sourceDisplayLabel}'
            : 'Not connected',
        tone: todayData.hasData ? FitTone.info : FitTone.neutral,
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
        error: friendlyErrorMessage(error, action: 'load your steps'),
        onRetry: syncStatus.isSyncing
            ? null
            : () => ref
                .read(healthDataSyncControllerProvider.notifier)
                .sync(),
      ),
    );
  }
}

/// Shows today's total active minutes from the health-data repository, with
/// source indicator and recording date.
class _ActivityMinutesTodayCard extends ConsumerWidget {
  const _ActivityMinutesTodayCard({required this.today});

  final AsyncValue<HealthDataToday> today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncStatus = ref.watch(healthDataSyncControllerProvider);
    return today.when(
      data: (todayData) => _MetricCard(
        icon: Icons.fitness_center_rounded,
        label: 'Activity minutes',
        value: todayData.hasData
            ? todayData.totalActiveMinutes.toString()
            : '—',
        caption: todayData.hasData
            ? '${todayData.latestRecordedAtDisplay ?? ''} · ${todayData.sourceDisplayLabel}'
            : 'Not connected',
        tone: todayData.hasData ? FitTone.info : FitTone.neutral,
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
        error: friendlyErrorMessage(error, action: 'load your active minutes'),
        onRetry: syncStatus.isSyncing
            ? null
            : () => ref
                .read(healthDataSyncControllerProvider.notifier)
                .sync(),
      ),
    );
  }
}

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
    this.onRetry,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;
  final FitTone tone;
  final bool isMock;
  final String? error;
  final VoidCallback? onRetry;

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
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                          if (onRetry != null)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppSpacing.xxs,
                              ),
                              child: TextButton.icon(
                                onPressed: onRetry,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Retry'),
                              ),
                            ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Text(
                            value,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (isMock) ...[
                            const SizedBox(width: AppSpacing.xs),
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
                            const SizedBox(width: AppSpacing.xs),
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
  const _RecordsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(healthDataRecordsResilientProvider);
    final syncStatus = ref.watch(healthDataSyncControllerProvider);
    return records.when(
      data: (result) {
        if (result.isLoading) {
          return const FitLoadingState(label: 'Loading health data…');
        }
        if (!result.hasData) {
          return FitInlineError(
            title: 'Could not load health data',
            message: result.error ?? 'An unexpected error occurred.',
            onRetry: syncStatus.isSyncing
                ? null
                : () => ref
                    .read(healthDataSyncControllerProvider.notifier)
                    .sync(),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (result.hasError)
              FitInlineError(
                title: 'Could not refresh health data',
                message:
                    'Showing previously saved records. ${result.error ?? ''}',
                onRetry: syncStatus.isSyncing
                    ? null
                    : () => ref
                        .read(healthDataSyncControllerProvider.notifier)
                        .sync(),
              ),
            const SizedBox(height: AppSpacing.md),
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
      loading: () => const FitLoadingState(label: 'Loading health data…'),
      error: (error, _) => FitInlineError(
        title: 'Could not load health data',
        message: error.toString(),
        onRetry: syncStatus.isSyncing
            ? null
            : () => ref
                .read(healthDataSyncControllerProvider.notifier)
                .sync(),
      ),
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

/// A banner showing whether background Health Connect reads are supported
/// and whether background-read permission is granted.
class _BackgroundSyncStatusBanner extends ConsumerWidget {
  const _BackgroundSyncStatusBanner({
    required this.supported,
    required this.permission,
    required this.onRequestPermission,
  });

  final AsyncValue<bool> supported;
  final AsyncValue<Map<String, List<String>>> permission;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return supported.when(
      data: (isSupported) => permission.when(
        data: (perm) => _buildPermissionUI(context, isSupported, perm),
        loading: () => const FitNotice(
          title: 'Background sync',
          message: 'Checking permission…',
          tone: FitTone.neutral,
          icon: Icons.schedule_rounded,
        ),
        error: (Object e, StackTrace s) => _buildPermissionUI(context, isSupported, {'granted': <String>[], 'denied': <String>[]}),
      ),
      loading: () => const FitNotice(
        title: 'Background sync',
        message: 'Checking support…',
        tone: FitTone.neutral,
        icon: Icons.schedule_rounded,
      ),
      error: (Object e, StackTrace s) => _buildPermissionUI(context, false, {'granted': <String>[], 'denied': <String>[]}),
    );
  }

  Widget _buildPermissionUI(BuildContext context, bool isSupported, Map<String, List<String>> perm) {
    final granted = perm['granted'] ?? <String>[];

    if (!isSupported) {
      return FitNotice(
        title: 'Background sync not supported',
        message:
            'This device or Health Connect version does not support '
            'reading activity data in the background. Foreground sync still '
            'works when you open the app.',
        tone: FitTone.warning,
        icon: Icons.cancel_rounded,
      );
    }

    if (granted.isNotEmpty) {
      return FitNotice(
        title: 'Background sync enabled',
        message:
            'Activity data is synchronized in the background when the device '
            'allows it.',
        tone: FitTone.success,
        icon: Icons.cloud_sync_rounded,
      );
    }

    return FitNotice(
      title: 'Background sync permission needed',
      message:
          'Background activity synchronization is supported but not granted. '
          'Grant it to keep your records up to date when the app is closed.',
      tone: FitTone.info,
      icon: Icons.schedule_rounded,
      action: TextButton.icon(
        onPressed: onRequestPermission,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Request permission'),
      ),
    );
  }
}
