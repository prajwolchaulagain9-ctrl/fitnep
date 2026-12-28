import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// A card on the client Home that shows whether the phone's health data is
/// connected and lets the client open the Health Data screen to connect it.
class ClientHealthDataSection extends ConsumerWidget {
  const ClientHealthDataSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connected = ref.watch(clientHealthDataConnectedProvider);
    final theme = Theme.of(context);

    return FitCard(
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
                      'Health Data',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      connected
                          ? 'Your phone shares steps and activity with FitNep.'
                          : 'Connect your phone to track steps and activity '
                              'alongside your meals and water.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              FilledButton.icon(
                key: const Key('client_home_connect_health_data'),
                onPressed: connected
                    ? null
                    : () => context.push(AppRoutes.clientHealthData),
                icon: const Icon(Icons.phone_android_rounded),
                label: const Text('Connect'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
