import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// FitNep's own permission explanation screen, shown before the Android
/// Health Connect system permission prompt. Part 2 of "Connect My Phone's
/// Health Data": this screen explains why FitNep wants to connect health
/// data, what will be read, and how it will be used. No health permissions
/// are requested when this screen opens.
class ClientHealthPermissionExplanationPage extends ConsumerWidget {
  const ClientHealthPermissionExplanationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: FitAppBar(title: 'Connect Your Health Data'),
      body: FitPageList(
        children: [
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Connect Your Health Data',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'FitNep would like to read activity data from your phone so you '
            'can see your steps and active minutes alongside your meals, '
            'water, and weight — all in one place.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'What FitNep will read'),
          const SizedBox(height: AppSpacing.md),
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PermissionDataItem(
                  icon: Icons.directions_walk_rounded,
                  title: 'Daily step count',
                  description:
                      'The number of steps you take each day, so FitNep can '
                      'show your activity progress on your Health Data screen.',
                ),
                const Divider(
                  height: 1,
                  indent: AppSizes.badge + AppSpacing.md,
                ),
                _PermissionDataItem(
                  icon: Icons.fitness_center_rounded,
                  title: 'Supported physical activity',
                  description:
                      'Activity information your phone or watch records, such '
                      'as active minutes and movement.',
                ),
                const Divider(
                  height: 1,
                  indent: AppSizes.badge + AppSpacing.md,
                ),
                _PermissionDataItem(
                  icon: Icons.route_rounded,
                  title: 'Distance and active calories',
                  description:
                      'Optional. Only you can see them, on your Daily Activity '
                      'and Health Data screens. They are not uploaded to FitNep '
                      'or shared with your care team.',
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'How FitNep will use this information'),
          const SizedBox(height: AppSpacing.md),
          FitCard(
            child: Padding(
              padding: AppLayout.cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.md,
                children: [
                  Text(
                    'Your activity data will be shown on your Health Data '
                    'screen alongside your meals, water, and weight. It helps '
                    'you and your care team see your full picture.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Text(
                    'FitNep saves your daily step totals to your account so '
                    'that you can see your step history. Activity minutes, '
                    'distance and calories stay on this phone. FitNep reads the last 30 days, and only '
                    'while you use the app unless you also allow background '
                    'saving.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Text(
                    'Nothing is shared with your care team unless you choose '
                    'to.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          const SectionHeader(title: 'Important to know'),
          const SizedBox(height: AppSpacing.md),
          FitCard(
            child: Padding(
              padding: AppLayout.cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.md,
                children: [
                  Text(
                    'Permission is optional. You can use FitNep without '
                    'connecting your health data.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Text(
                    'You can disconnect at any time from the Health Data '
                    'screen. FitNep will stop reading your activity data. Steps '
                    'already saved stay until you delete them.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          FitButtonRow(
            key: const Key('client_health_permission_buttons'),
            children: [
              OutlinedButton(
                key: const Key('client_health_permission_not_now'),
                onPressed: () => context.pop(),
                child: const Text('Not Now'),
              ),
              FilledButton(
                key: const Key('client_health_permission_continue'),
                onPressed: () async {
                  final answered = await context.push<bool>(
                    AppRoutes.clientHealthPermissionRequest,
                  );
                  // Android was asked: back to where the client started.
                  if (answered == true && context.mounted) context.pop();
                },
                child: const Text('Continue'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }
}

/// One row of data FitNep intends to read: an icon badge, a title, and a
/// description.
class _PermissionDataItem extends StatelessWidget {
  const _PermissionDataItem({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: AppLayout.cardPadding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          IconBadge(icon: icon, size: AppSizes.badgeSmall),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
