import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../authentication/confirm_sign_out.dart';
import '../../authentication/widgets/dashboard_sign_out_button.dart';
import '../../shared/top_back_button.dart';

typedef RoleMenuItem = ({
  String label,
  String permission,
  String path,
  IconData icon,
});
const roleMenuItems = <RoleMenuItem>[
  (
    label: 'Staff accounts',
    permission: 'manage_staff_accounts',
    path: AppRoutes.adminStaffAccounts,
    icon: Icons.badge_outlined,
  ),
  (
    label: 'Staff account history',
    permission: 'manage_staff_accounts',
    path: AppRoutes.adminStaffHistory,
    icon: Icons.history,
  ),
  (
    label: 'My profile',
    permission: 'view_own_profile',
    path: AppRoutes.ownProfile,
    icon: Icons.person_outline,
  ),
  (
    label: 'Notifications',
    permission: 'view_own_notifications',
    path: AppRoutes.notifications,
    icon: Icons.notifications_outlined,
  ),
  (
    label: 'My records and diet plans',
    permission: 'view_client_dashboard',
    path: AppRoutes.clientRecords,
    icon: Icons.restaurant_menu,
  ),
  (
    label: 'Packages',
    permission: 'manage_own_membership',
    path: AppRoutes.clientPackages,
    icon: Icons.inventory_2_outlined,
  ),
  (
    label: 'Membership',
    permission: 'manage_own_membership',
    path: AppRoutes.clientMembership,
    icon: Icons.card_membership,
  ),
  (
    label: 'Privacy preferences',
    permission: 'manage_own_privacy',
    path: AppRoutes.clientPrivacyPreferences,
    icon: Icons.privacy_tip_outlined,
  ),
  (
    label: 'Assigned clients',
    permission: 'view_assigned_clients',
    path: AppRoutes.assignedClients,
    icon: Icons.people_outline,
  ),
  (
    label: 'Plan reviews',
    permission: 'review_plans',
    path: AppRoutes.planReviews,
    icon: Icons.fact_check_outlined,
  ),
  (
    label: 'Consultation agenda',
    permission: 'view_consultation_agenda',
    path: AppRoutes.dietitianConsultations,
    icon: Icons.event_note_outlined,
  ),
  (
    label: 'Users and roles',
    permission: 'manage_user_roles',
    path: AppRoutes.adminUsers,
    icon: Icons.manage_accounts_outlined,
  ),
  (
    label: 'Client accounts',
    permission: 'manage_client_accounts',
    path: AppRoutes.adminClients,
    icon: Icons.people_alt_outlined,
  ),
  (
    label: 'Package management',
    permission: 'manage_business_settings',
    path: AppRoutes.adminPackages,
    icon: Icons.inventory_outlined,
  ),
  (
    label: 'Payment approvals',
    permission: 'verify_payments',
    path: AppRoutes.adminPackageApprovals,
    icon: Icons.payments_outlined,
  ),
  (
    label: 'Package history',
    permission: 'manage_business_settings',
    path: AppRoutes.adminPackageHistory,
    icon: Icons.history,
  ),
  (
    label: 'Audit logs',
    permission: 'view_audit_logs',
    path: AppRoutes.auditLog,
    icon: Icons.policy_outlined,
  ),
];
List<RoleMenuItem> menusForRole(
  FitNepRole? role, {
  bool auditRead = false,
  bool paymentsVerify = false,
  bool plansReview = false,
}) {
  final authorization = AuthorizationService(
    role,
    auditRead: auditRead,
    paymentsVerify: paymentsVerify,
    plansReview: plansReview,
  );
  return roleMenuItems
      .where(
        (item) =>
            authorization.hasPermission(item.permission) &&
            // Payments are verified from the Admin dashboard only, so staff
            // get no link to them even with a payment grant.
            !(role == FitNepRole.staff &&
                item.path == AppRoutes.adminPackageApprovals),
      )
      .toList();
}

class RoleHomePage extends ConsumerWidget {
  const RoleHomePage({required this.role, super.key});
  final FitNepRole role;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: Text('${role.label} dashboard'),
      actions: const [DashboardSignOutButton(), TopBackButton()],
    ),
    drawer: const RoleNavigationDrawer(),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Center(child: FitNepWordmark(width: 90)),
        const SizedBox(height: 20),
        Text(
          'Welcome to FitNep',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        Text(
          'Your ${role.label.toLowerCase()} workspace',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 20),
        for (final item in menusForRole(
          role,
          auditRead: ref.watch(routeSessionProvider).value?.auditRead ?? false,
          paymentsVerify:
              ref.watch(routeSessionProvider).value?.paymentsVerify ?? false,
          plansReview:
              ref.watch(routeSessionProvider).value?.plansReview ?? false,
        ))
          Card(
            child: ListTile(
              leading: Icon(item.icon),
              title: Text(item.label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(item.path),
            ),
          ),
      ],
    ),
  );
}

class RoleNavigationDrawer extends ConsumerWidget {
  const RoleNavigationDrawer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider).value;
    final role = session?.role;
    final action = ref.watch(authenticationControllerProvider);
    return Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FitNepWordmark(width: 76),
                  const SizedBox(height: 12),
                  Text(
                    role?.label ?? 'Checking permissions',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ],
              ),
            ),
            if (role != null)
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: const Text('Dashboard'),
                onTap: () => context.go(dashboardForRole(role)),
              ),
            for (final item in menusForRole(
              role,
              auditRead: session?.auditRead ?? false,
              paymentsVerify: session?.paymentsVerify ?? false,
              plansReview: session?.plansReview ?? false,
            ))
              ListTile(
                leading: Icon(item.icon),
                title: Text(item.label),
                onTap: () {
                  Navigator.of(context).pop();
                  context.push(item.path);
                },
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Appearance'),
              trailing: DropdownButton<ThemeMode>(
                value: ref.watch(themeModeProvider),
                onChanged: (mode) {
                  if (mode != null) {
                    ref.read(themeModeProvider.notifier).select(mode);
                  }
                },
                items: const [
                  DropdownMenuItem(
                    value: ThemeMode.system,
                    child: Text('System'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
                ],
              ),
            ),
            if (action.errorMessage != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(action.errorMessage!),
              ),
            ListTile(
              key: const Key('drawer_sign_out'),
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: action.isLoading
                  ? null
                  : () => confirmAndSignOut(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}
