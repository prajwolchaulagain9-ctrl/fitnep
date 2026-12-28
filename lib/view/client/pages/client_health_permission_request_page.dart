import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The permission request flow screen. Part 2 of "Connect My Phone's Health
/// Data": this is where the Android Health Connect system permission would be
/// requested. The actual system permission request happens only after the
/// client taps "Request Permission" here — not when this screen opens.
///
/// Real Health Connect integration is not implemented yet, so this screen
/// simulates the flow and explains what would happen next.
class ClientHealthPermissionRequestPage extends ConsumerWidget {
  const ClientHealthPermissionRequestPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: FitAppBar(title: 'Request Health Data Permission'),
      body: FitPageList(
        children: [
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Request Health Data Permission',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'FitNep will now ask Android for permission to read your activity '
            'data through Health Connect. You can choose which data to share '
            'in the system dialog.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          FitNotice(
            tone: FitTone.info,
            icon: Icons.info_outline_rounded,
            title: 'What happens next',
            message:
                'When you tap Request Permission, Android will show the '
                'Health Connect system permission dialog. You can review and '
                'choose which data types to grant. FitNep will only request '
                'daily step count and supported physical activity.',
          ),
          const SizedBox(height: AppSpacing.section),
          FitButtonRow(
            key: const Key('client_health_permission_request_buttons'),
            children: [
              OutlinedButton(
                key: const Key('client_health_permission_request_cancel'),
                onPressed: () => context.pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('client_health_permission_request_request'),
                onPressed: () => _requestPermission(ref, context),
                child: const Text('Request Permission'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }

  void _requestPermission(WidgetRef ref, BuildContext context) {
    // Real Health Connect permission handling comes in a later part. For now
    // this simulates the request flow and updates the connection state so the
    // Health Data screen reflects the result.
    ref.read(clientHealthDataConnectedProvider.notifier).setConnected(true);
    ScaffoldMessenger.of(context).showMessage(
      'Health Connect permission would be requested here. Real system '
      'permission handling comes in the next part.',
      tone: FitTone.info,
    );
    if (context.mounted) context.pop();
  }
}
