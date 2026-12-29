import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The permission request flow screen. Part 3 of "Connect My Phone's Health
/// Data": this is where the Android Health Connect system permission is
/// requested. The actual system permission request happens only after the
/// client taps "Request Permission" here — not when this screen opens.
///
/// Real Health Connect integration: this contacts the Android system through
/// [HealthConnectService]. It does not fabricate readings.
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

  Future<void> _requestPermission(WidgetRef ref, BuildContext context) async {
    final notifier = ref.read(clientHealthDataConnectedProvider.notifier);
    final status = await notifier.connect();
    if (!context.mounted) return;

    switch (status) {
      case HealthConnectStatus.granted:
        ScaffoldMessenger.of(context).showMessage(
          'Health data connected. Your steps and activity minutes will appear on the Health Data screen.',
          tone: FitTone.success,
        );
        context.pop();
      case HealthConnectStatus.unavailable:
        ScaffoldMessenger.of(context).showMessage(
          'Health Connect is not available on this device.',
          tone: FitTone.danger,
        );
        context.pop();
      case HealthConnectStatus.partiallyGranted:
        ScaffoldMessenger.of(context).showMessage(
          'Some permissions were granted. You can try again to grant all requested data types.',
          tone: FitTone.warning,
        );
        context.pop();
      case HealthConnectStatus.denied:
        ScaffoldMessenger.of(context).showMessage(
          'Permission was denied. FitNep will not read your activity data. '
          'You can try again from the Health Data screen.',
          tone: FitTone.warning,
        );
        context.pop();
      case HealthConnectStatus.error:
        ScaffoldMessenger.of(context).showMessage(
          'Could not complete the connection. Check your connection and try again.',
          tone: FitTone.danger,
        );
      case HealthConnectStatus.notRequested:
        break;
    }
  }
}
