import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../constants/app_assets.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../widgets/today_focus_card.dart';

class ClientHomePage extends ConsumerWidget {
  static const notificationButtonKey = Key('client_notification_button');
  static const notificationBadgeKey = Key('client_notification_badge');

  const ClientHomePage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    final purchase = ref.watch(membershipControllerProvider).purchase;
    final intake = ref.watch(ownClientIntakeProvider(clientId));
    final intakeError = intake.error;
    final showIntake =
        !intake.isLoading &&
        !intake.hasValue &&
        intakeError is ClientIntakeException &&
        intakeError.failure == ClientIntakeFailure.notFound;

    return Scaffold(
      drawer: const RoleNavigationDrawer(),
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        titleSpacing: 16,
        title: const _ClientAppBarTitle(),
        actions: [
          IconButton(
            tooltip: 'Privacy preferences',
            onPressed: () => context.push(AppRoutes.clientPrivacyPreferences),
            icon: const Icon(Icons.privacy_tip_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Semantics(
              button: true,
              label: unreadCount > 0
                  ? 'Notifications, $unreadCount unread'
                  : 'Notifications',
              child: IconButton(
                key: notificationButtonKey,
                tooltip: 'Notifications',
                onPressed: () => context.push(AppRoutes.clientNotifications),
                icon: unreadCount > 0
                    ? Badge.count(
                        key: notificationBadgeKey,
                        count: unreadCount,
                        maxCount: 99,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        textColor: Theme.of(context).colorScheme.onPrimary,
                        child: const Icon(Icons.notifications_none_rounded),
                      )
                    : const Icon(Icons.notifications_none_rounded),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Text('Welcome back', style: theme.textTheme.headlineLarge),
            if (showIntake) ...[
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.assignment_outlined),
                  title: const Text('Continue your onboarding'),
                  subtitle: const Text(
                    'Finish your fitness and nutrition setup',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () =>
                      context.pushNamed(AppRoutes.clientOnboardingName),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text('Your plan today', style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: 12),
            const TodayFocusCard(
              title: 'Training',
              summary: 'Strength, mobility and movement',
              photo: AppAssets.training,
              icon: Icons.fitness_center_rounded,
            ),
            const SizedBox(height: 12),
            TodayFocusCard(
              title: 'Nutrition',
              summary: 'Diet plans and meal records',
              photo: AppAssets.nutrition,
              icon: Icons.restaurant_menu_rounded,
              action: TextButton.icon(
                onPressed: () => context.push(AppRoutes.clientRecords),
                label: const Text('View nutrition'),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                iconAlignment: IconAlignment.end,
              ),
            ),
            const SizedBox(height: 24),
            if (purchase != null) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.card_membership_rounded),
                  title: Text(purchase.packageName),
                  subtitle: Text(
                    purchase.isPending
                        ? 'Payment needed or under review'
                        : purchase.statusLabel,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(AppRoutes.clientMembership),
                ),
              ),
              const SizedBox(height: 12),
            ],
            const _MembershipActions(),
          ],
        ),
      ),
    );
  }
}

class _MembershipActions extends StatelessWidget {
  const _MembershipActions();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('client_view_packages_button'),
            onPressed: () => context.push(AppRoutes.clientPackages),
            icon: const Icon(Icons.inventory_2_outlined),
            label: const Text('Packages'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            key: const Key('client_membership_button'),
            onPressed: () => context.push(AppRoutes.clientMembership),
            icon: const Icon(Icons.card_membership_rounded),
            label: const Text('Membership'),
          ),
        ),
      ],
    );
  }
}

class _ClientAppBarTitle extends StatelessWidget {
  const _ClientAppBarTitle();

  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FitNepWordmark(width: 32),
        SizedBox(width: 9),
        Flexible(
          child: Text('FitNEP', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}
