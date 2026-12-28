import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Connect the client's phone to FitNep so steps and activity minutes are
/// tracked automatically. Part 1 of "Connect My Phone's Health Data": no
/// real Health Connect permissions are implemented yet, so the screen shows
/// an empty state when disconnected and never invents readings.
class ClientHealthDataPage extends ConsumerWidget {
  const ClientHealthDataPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connected = ref.watch(clientHealthDataConnectedProvider);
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
            caption: connected ? 'No data yet' : 'Not connected',
            tone: connected ? FitTone.info : FitTone.neutral,
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionHeader(title: 'Activity minutes'),
          const SizedBox(height: AppSpacing.md),
          StatTile(
            icon: Icons.fitness_center_rounded,
            label: 'Active minutes',
            value: '—',
            caption: connected ? 'No data yet' : 'Not connected',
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
                      icon: connected
                          ? Icons.check_circle_rounded
                          : Icons.cloud_off_outlined,
                      tone: connected ? FitTone.success : FitTone.danger,
                      size: AppSizes.badgeSmall,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            connected ? 'Connected' : 'Not Connected',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            connected
                                ? 'Your phone is sharing activity data with '
                                    'FitNep.'
                                : 'Connect your phone to track steps and '
                                    'activity.',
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
                  child: FilledButton.icon(
                    key: const Key('client_health_data_connect'),
                    onPressed:
                        connected ? null : () => _connectHealthData(ref, context),
                    icon: const Icon(Icons.phone_android_rounded),
                    label: const Text('Connect Health Data'),
                  ),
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
                  'Real Health Connect permission is not available yet. Tap '
                  'Connect Health Data to see the connection flow; no readings '
                  'are shown until your phone shares them.',
              action: TextButton(
                onPressed: () => _connectHealthData(ref, context),
                child: const Text('Try connecting'),
              ),
            ),
        ],
      ),
    );
  }

  void _connectHealthData(WidgetRef ref, BuildContext context) {
    ref.read(clientHealthDataConnectedProvider.notifier).setConnected(true);
    ScaffoldMessenger.of(context).showMessage(
      'Health data connection is being set up. Real Health Connect '
      'permission handling comes in the next part.',
      tone: FitTone.info,
    );
  }
}
