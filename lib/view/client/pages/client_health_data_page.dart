import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Connect the client's phone to FitNep so steps and activity minutes are
/// tracked automatically. Part 3 of "Connect My Phone's Health Data": real
/// Health Connect permission handling replaces the Part 1 toggle. The screen
/// shows an empty state when disconnected and never invents readings.
class ClientHealthDataPage extends ConsumerWidget {
  const ClientHealthDataPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final connected = status == HealthConnectStatus.granted;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: FitAppBar(title: 'Health Data'),
      body: FitPageList(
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
          StatTile(
            icon: Icons.directions_walk_rounded,
            label: 'Steps',
            value: '—',
            caption: connected ? 'No data yet' : _statusCaption(status),
            tone: connected ? FitTone.info : FitTone.neutral,
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Activity minutes'),
          const SizedBox(height: AppSpacing.md),
          StatTile(
            icon: Icons.fitness_center_rounded,
            label: 'Active minutes',
            value: '—',
            caption: connected ? 'No data yet' : _statusCaption(status),
            tone: connected ? FitTone.info : FitTone.neutral,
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
                            _statusMessage(status),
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
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: status == HealthConnectStatus.unavailable
                      ? _unavailableButton()
                      : _connectButton(ref, context, status),
                ),
              ],
            ),
          ),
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

  String _statusCaption(HealthConnectStatus status) => switch (status) {
        HealthConnectStatus.granted => 'No data yet',
        HealthConnectStatus.unavailable => 'Health Connect unavailable',
        HealthConnectStatus.partiallyGranted => 'Partially connected',
        HealthConnectStatus.error => 'Could not check',
        _ => 'Not connected',
      };

  IconData _statusIcon(HealthConnectStatus status) => switch (status) {
        HealthConnectStatus.granted => Icons.check_circle_rounded,
        HealthConnectStatus.unavailable => Icons.cloud_off_outlined,
        HealthConnectStatus.partiallyGranted => Icons.remove_circle_outlined,
        HealthConnectStatus.error => Icons.error_outline_rounded,
        _ => Icons.cloud_off_outlined,
      };

  FitTone _statusTone(HealthConnectStatus status) => switch (status) {
        HealthConnectStatus.granted => FitTone.success,
        HealthConnectStatus.unavailable => FitTone.danger,
        HealthConnectStatus.partiallyGranted => FitTone.warning,
        HealthConnectStatus.error => FitTone.danger,
        _ => FitTone.danger,
      };

  String _statusTitle(HealthConnectStatus status) => switch (status) {
        HealthConnectStatus.granted => 'Connected',
        HealthConnectStatus.unavailable => 'Health Connect Unavailable',
        HealthConnectStatus.partiallyGranted => 'Partially Connected',
        HealthConnectStatus.error => 'Connection Error',
        _ => 'Not Connected',
      };

  String _statusMessage(HealthConnectStatus status) => switch (status) {
        HealthConnectStatus.granted =>
            'Your phone is sharing activity data with FitNep.',
        HealthConnectStatus.unavailable =>
            'Health Connect is not available on this device.',
        HealthConnectStatus.partiallyGranted =>
            'Some permissions were granted. Steps and activity data may be incomplete.',
        HealthConnectStatus.error =>
            'Could not check Health Connect status. Try again.',
        _ =>
            'Connect your phone to track steps and activity.',
      };

  Widget _connectButton(
      WidgetRef ref, BuildContext context, HealthConnectStatus status) {
    final canConnect = status != HealthConnectStatus.granted;
    return FilledButton.icon(
      key: const Key('client_health_data_connect'),
      onPressed:
          canConnect ? () => _connect(ref, context) : null,
      icon: const Icon(Icons.phone_android_rounded),
      label: const Text('Connect Health Data'),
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

  Future<void> _connect(WidgetRef ref, BuildContext context) async {
    final notifier = ref.read(clientHealthDataConnectedProvider.notifier);
    final status = await notifier.connect();
    if (!context.mounted) return;
    switch (status) {
      case HealthConnectStatus.granted:
        ScaffoldMessenger.of(context).showMessage(
          'Health data connected. Steps and activity minutes will appear here.',
          tone: FitTone.success,
        );
      case HealthConnectStatus.unavailable:
        ScaffoldMessenger.of(context).showMessage(
          'Health Connect is not available on this device.',
          tone: FitTone.danger,
        );
      case HealthConnectStatus.partiallyGranted:
        ScaffoldMessenger.of(context).showMessage(
          'Some permissions were granted. You can try again to grant all.',
          tone: FitTone.warning,
        );
      case HealthConnectStatus.error:
        ScaffoldMessenger.of(context).showMessage(
          'Could not complete the connection. Try again.',
          tone: FitTone.danger,
        );
      case HealthConnectStatus.notRequested:
        break;
    }
  }
}
