import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../viewmodel/client/health_connect_service.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/health_permissions.dart';

/// The permission request flow screen. Part 3 of "Connect My Phone's Health
/// Data": this is where the Android Health Connect system permission is
/// requested. The actual system permission request happens only after the
/// client taps "Request Permission" here — not when this screen opens.
///
/// For a client who is already connected it lists what is allowed and asks only
/// for what is missing. After repeated refusals Android may stop showing its
/// screen, depending on its version and permission behaviour. The client may
/// then need Health Connect settings, so they are always offered there.
///
/// Real Health Connect integration: this contacts the Android system through
/// [HealthConnectService]. It does not fabricate readings.
class ClientHealthPermissionRequestPage extends ConsumerStatefulWidget {
  const ClientHealthPermissionRequestPage({super.key});

  @override
  ConsumerState<ClientHealthPermissionRequestPage> createState() =>
      _ClientHealthPermissionRequestPageState();
}

class _ClientHealthPermissionRequestPageState
    extends ConsumerState<ClientHealthPermissionRequestPage> {
  bool _asking = false;

  /// The last review allowed nothing more.
  bool _nothingAdded = false;

  @override
  Widget build(BuildContext context) {
    final reviewing = ref.watch(clientHealthDataConnectedProvider).isConnected;
    final allowed = ref.watch(healthPermissionsProvider);
    ref.listen(healthPermissionsProvider, (_, _) {
      if (_nothingAdded) setState(() => _nothingAdded = false);
    });

    return Scaffold(
      appBar: FitAppBar(
        title: reviewing
            ? 'Review Health Permissions'
            : 'Request Health Data Permission',
      ),
      body: FitPageList(
        children: [
          const SizedBox(height: AppSpacing.lg),
          ...reviewing ? _review(context, allowed) : _firstRequest(context),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }

  List<Widget> _heading(BuildContext context, String title, String text) {
    final theme = Theme.of(context);
    return [
      Text(title, style: theme.textTheme.headlineMedium),
      const SizedBox(height: AppSpacing.sm),
      Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),
      const SizedBox(height: AppSpacing.section),
    ];
  }

  List<Widget> _firstRequest(BuildContext context) => [
    ..._heading(
      context,
      'Request Health Data Permission',
      'FitNep will now ask Android for permission to read your activity '
          'data through Health Connect. You can choose which data to share '
          'in the system dialog.',
    ),
    FitNotice(
      tone: FitTone.info,
      icon: Icons.info_outline_rounded,
      title: 'What happens next',
      message:
          'When you tap Request Permission, Android will show the '
          'Health Connect system permission dialog. You can review and '
          'choose which data types to grant. FitNep will only request '
          'daily step count, supported physical activity, distance and '
          'active calories.',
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
          onPressed: _asking ? null : _ask,
          child: const Text('Request Permission'),
        ),
      ],
    ),
  ];

  List<Widget> _review(BuildContext context, Set<HealthPermission> allowed) {
    final complete = allowed.length == HealthPermission.values.length;
    return [
      ..._heading(
        context,
        'Review Health Permissions',
        complete
            ? 'FitNep may read everything it uses.'
            : 'FitNep shows what you allowed. You can allow the rest here or in '
                  'Health Connect settings.',
      ),
      FitCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (permission, title) in const [
              (HealthPermission.steps, 'Daily step count'),
              (HealthPermission.activity, 'Activity minutes'),
              (HealthPermission.distance, 'Distance (optional)'),
              (HealthPermission.calories, 'Active calories (optional)'),
            ])
              _PermissionRow(
                key: Key('client_health_permission_${permission.name}'),
                title: title,
                allowed: allowed.contains(permission),
              ),
          ],
        ),
      ),
      if (_nothingAdded) ...[
        const SizedBox(height: AppSpacing.md),
        const FitNotice(
          key: Key('client_health_permission_nothing_added'),
          tone: FitTone.warning,
          liveRegion: true,
          title: 'Nothing was added',
          message:
              'If Android did not show its permission screen, open Health '
              'Connect settings and allow the missing data for FitNep there.',
        ),
      ],
      const SizedBox(height: AppSpacing.section),
      FitButtonRow(
        children: [
          OutlinedButton(
            key: const Key('client_health_permission_settings'),
            onPressed: () => unawaited(
              openHealthConnect(
                context,
                ref.read(healthConnectServiceProvider).openSettings,
              ),
            ),
            child: const Text('Health Connect settings'),
          ),
          complete
              ? FilledButton(
                  key: const Key('client_health_permission_done'),
                  onPressed: () => context.pop(true),
                  child: const Text('Done'),
                )
              : FilledButton(
                  key: const Key('client_health_permission_request_request'),
                  onPressed: _asking ? null : _ask,
                  child: const Text('Allow missing data'),
                ),
        ],
      ),
    ];
  }

  Future<void> _ask() async {
    final reviewing = ref.read(clientHealthDataConnectedProvider).isConnected;
    final before = ref.read(healthPermissionsProvider);
    setState(() {
      _asking = true;
      _nothingAdded = false;
    });
    final status = await ref
        .read(clientHealthDataConnectedProvider.notifier)
        .connect();
    if (!mounted) return;
    setState(() => _asking = false);
    final unchanged = setEquals(before, ref.read(healthPermissionsProvider));

    // The list on this page shows what is still missing.
    if (reviewing &&
        status.isConnected &&
        (unchanged || status == HealthConnectStatus.partiallyGranted)) {
      setState(() => _nothingAdded = unchanged);
      return;
    }

    final (message, tone) = switch (status) {
      HealthConnectStatus.granted => (
        'Health data connected. Your steps and activity minutes will appear on the Health Data screen.',
        FitTone.success,
      ),
      HealthConnectStatus.partiallyGranted => (
        '${missingHealthDataText(ref.read(healthPermissionsProvider)) ?? 'Some permissions are missing.'} '
            'You can review permissions at any time.',
        FitTone.warning,
      ),
      HealthConnectStatus.unavailable => (
        'Health Connect is not available on this device.',
        FitTone.danger,
      ),
      HealthConnectStatus.needsInstall => (
        'Install or update Health Connect first, then connect again.',
        FitTone.warning,
      ),
      HealthConnectStatus.denied => (
        'Permission was denied. FitNep will not read your activity data. '
            'You can allow it in Health Connect settings from the Health Data '
            'screen.',
        FitTone.warning,
      ),
      HealthConnectStatus.error || HealthConnectStatus.notRequested => (
        'Health Connect did not answer. Please try again.',
        FitTone.danger,
      ),
    };
    ScaffoldMessenger.of(context).showMessage(message, tone: tone);
    // After a failure the client can try again here.
    if (status != HealthConnectStatus.error &&
        status != HealthConnectStatus.notRequested) {
      context.pop(true);
    }
  }
}

/// One kind of data and whether FitNep may read it.
class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.title, required this.allowed, super.key});

  final String title;
  final bool allowed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          spacing: AppSpacing.md,
          children: [
            IconBadge(
              icon: allowed ? Icons.check_rounded : Icons.block_rounded,
              tone: allowed ? FitTone.success : FitTone.warning,
              size: AppSizes.badgeSmall,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  Text(
                    allowed ? 'Allowed' : 'Not allowed',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
