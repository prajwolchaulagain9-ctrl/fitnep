import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../viewmodel/client/step_upload.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import 'health_permissions.dart';

/// A card on the client Home that shows today's health data and lets the
/// client connect it, review its permissions or check it again.
class ClientHealthDataSection extends ConsumerWidget {
  const ClientHealthDataSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(clientHealthDataConnectedProvider);
    final allowed = ref.watch(healthPermissionsProvider);
    final today = ref.watch(healthDataTodayProvider);
    final missing = status == HealthConnectStatus.partiallyGranted
        ? missingHealthDataText(allowed)
        : null;
    // There is no reading to wait for or to miss without the permission.
    final stepsBlocked =
        missing != null &&
        !allowed.contains(HealthPermission.steps) &&
        today.value?.isMock != true;
    // Home shows no upload state, but opening it saves the latest steps.
    ref.listen(stepUploadProvider, (_, _) {});
    final theme = Theme.of(context);

    final action = switch (status) {
      HealthConnectStatus.granted => null,
      HealthConnectStatus.partiallyGranted => FilledButton.icon(
        key: const Key('client_home_review_health_permissions'),
        onPressed: () => reviewHealthPermissions(context),
        icon: const Icon(Icons.tune_rounded),
        label: const Text('Review permissions'),
      ),
      HealthConnectStatus.error => FilledButton.icon(
        key: const Key('client_home_retry_health_data'),
        onPressed: () => unawaited(
          ref.read(clientHealthDataConnectedProvider.notifier).refreshStatus(),
        ),
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Try again'),
      ),
      _ => FilledButton.icon(
        key: const Key('client_home_connect_health_data'),
        onPressed: () => context.push(AppRoutes.clientHealthData),
        icon: const Icon(Icons.phone_android_rounded),
        label: Text(
          status == HealthConnectStatus.unavailable ||
                  status == HealthConnectStatus.needsInstall
              ? 'View Health Data'
              : 'Connect',
        ),
      ),
    };
    return FitCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final beside =
              constraints.maxWidth >= 320 * textScale &&
              (status == HealthConnectStatus.notRequested ||
                  status == HealthConnectStatus.denied);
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
                    if (!stepsBlocked)
                      today.when(
                        data: (todayData) {
                          final steps = todayData.totalSteps;
                          if (steps == null) {
                            return Text(
                              status.isConnected
                                  ? 'No steps recorded yet today.'
                                  : _sectionMessage(status),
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
                                    ? 'Mock data: $steps steps'
                                    : '$steps steps today',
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
                                        : theme
                                              .colorScheme
                                              .onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                        loading: () => Text(
                          status.isConnected
                              ? 'Loading…'
                              : _sectionMessage(status),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        // ignore: unnecessary_underscores
                        error: (_, __) => Text(
                          'Could not read your steps. Pull down to retry.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    if (missing != null)
                      Text(
                        missing,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (beside) ?action,
            ],
          );
          if (beside) return summary;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              summary,
              ?action,
              if (status.isConnected)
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
    HealthConnectStatus.unavailable =>
      'Health Connect is not available on this device.',
    HealthConnectStatus.needsInstall =>
      'Install or update Health Connect to connect your phone.',
    HealthConnectStatus.denied =>
      'Permission was denied. Steps and activity data will not be read.',
    HealthConnectStatus.error => 'Could not check connection status.',
    _ => 'Connect your phone to track steps and activity alongside your meals and water.',
  };
}
