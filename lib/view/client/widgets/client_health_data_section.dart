import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

const _hcSectionTag = 'HealthConnectSection';

/// A card on the client Home that shows today's health data and lets the
/// client open the Health Data screen to connect or refresh it.
class ClientHealthDataSection extends ConsumerWidget {
  const ClientHealthDataSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final connected = status == HealthConnectStatus.granted;
    final today = ref.watch(healthDataTodayProvider);
    final todayDesc = today.when(
      data: (d) => 'steps=${d.totalSteps} hasData=${d.hasData}',
      loading: () => 'loading',
      error: (Object e, StackTrace s) => 'error',
    );
    debugPrint(
      '$_hcSectionTag · build → status=$status connected=$connected today=$todayDesc',
    );
    final theme = Theme.of(context);

    final connect = FilledButton.icon(
      key: const Key('client_home_connect_health_data'),
      onPressed: connected
          ? null
          : () => context.push(AppRoutes.clientHealthData),
      icon: const Icon(Icons.phone_android_rounded),
      label: const Text('Connect'),
    );
    return FitCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final stacked = constraints.maxWidth < 320 * textScale;
          final summary = Row(
            spacing: AppSpacing.md,
            children: [
              IconBadge(
                icon: _statusIcon(status),
                tone: _statusTone(status),
                size: AppSizes.badgeSmall,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Health Data', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    today.when(
                      data: (todayData) {
                        if (!todayData.hasData) {
                          return Text(
                            _sectionMessage(status),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              todayData.isMock
                                  ? 'Mock data: ${todayData.totalSteps} steps'
                                  : '${todayData.totalSteps} steps today',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Container(
                              margin: const EdgeInsets.only(
                                top: AppSpacing.xxs,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                                vertical: AppSpacing.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: todayData.isMock
                                    ? theme.colorScheme.primaryContainer
                                    : theme.colorScheme.secondaryContainer,
                                borderRadius: AppRadius.medium,
                              ),
                              child: Text(
                                todayData.sourceDisplayLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: todayData.isMock
                                      ? theme.colorScheme.onPrimaryContainer
                                      : theme.colorScheme.onSecondaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                      loading: () => Text(
                        'Loading…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      // ignore: unnecessary_underscores
                      error: (_, __) => Text(
                        'Could not load',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!stacked) connect,
            ],
          );
          if (!stacked && !connected) return summary;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              summary,
              if (stacked) connect,
              if (connected)
                OutlinedButton.icon(
                  key: const Key('client_home_view_daily_activity'),
                  onPressed: () => context.push(AppRoutes.clientActivity),
                  icon: const Icon(Icons.directions_walk_rounded),
                  label: const Text('View Daily Activity'),
                ),
            ],
          );
        },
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

  String _sectionMessage(HealthConnectStatus status) => switch (status) {
    HealthConnectStatus.granted =>
      'Your phone shares steps and activity with FitNep.',
    HealthConnectStatus.unavailable =>
      'Health Connect is not available on this device.',
    HealthConnectStatus.partiallyGranted =>
      'Some permissions granted. Steps and activity may be incomplete.',
    HealthConnectStatus.denied =>
      'Permission was denied. Steps and activity data will not be read.',
    HealthConnectStatus.error => 'Could not check connection status.',
    _ => 'Connect your phone to track steps and activity alongside your meals and water.',
  };
}
