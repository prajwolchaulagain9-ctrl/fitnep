import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/providers/notification_controller.dart';
import '../../routes/app_routes.dart';
import '../../shared/widgets/workspace_tabs.dart';

/// The five admin destinations shown in the bottom navigation. Other admin
/// pages (users and roles, staff accounts, packages, audit log) open from
/// the dashboard shortcuts.
enum AdminTab implements WorkspaceTab {
  home('Home', Icons.home_outlined, Icons.home_rounded, AppRoutes.adminHome),
  clients(
    'Clients',
    Icons.people_alt_outlined,
    Icons.people_alt_rounded,
    AppRoutes.adminClients,
  ),
  payments(
    'Payments',
    Icons.payments_outlined,
    Icons.payments_rounded,
    AppRoutes.adminPackageApprovals,
  ),
  notifications(
    'Notifications',
    Icons.notifications_none_rounded,
    Icons.notifications_rounded,
    AppRoutes.notifications,
  ),
  profile(
    'Profile',
    Icons.person_outline_rounded,
    Icons.person_rounded,
    AppRoutes.ownProfile,
  );

  const AdminTab(this.label, this.icon, this.selectedIcon, this.path);

  @override
  final String label;
  @override
  final IconData icon;
  @override
  final IconData selectedIcon;
  @override
  final String path;
}

/// Wraps an admin page with the shared bottom navigation. The router uses it
/// for the admin role only, so staff keep their existing pages.
class AdminTabScaffold extends WorkspaceTabScaffold<AdminTab> {
  const AdminTabScaffold({
    required super.child,
    required AdminTab super.current,
    super.key,
  });

  @override
  Widget buildTabBar() => AdminBottomNavigation(current: current!);
}

/// The admin bottom bar, with the unread count on the Notifications tab.
class AdminBottomNavigation extends ConsumerWidget {
  const AdminBottomNavigation({
    this.current = AdminTab.home,
    this.onReselect,
    super.key,
  });

  final AdminTab current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  @override
  Widget build(BuildContext context, WidgetRef ref) => WorkspaceTabBar(
    tabs: AdminTab.values,
    keyPrefix: 'admin_tab',
    current: current,
    badges: {
      AdminTab.notifications: ref.watch(unreadNotificationCountProvider),
    },
    onReselect: onReselect,
  );
}
