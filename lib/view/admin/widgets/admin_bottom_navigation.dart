import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// The five admin destinations shown in the bottom navigation. Other admin
/// pages (users and roles, staff accounts, packages, audit log) stay in the
/// drawer and the dashboard shortcuts.
enum AdminTab {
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

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Wraps an admin page with the shared bottom navigation. The router uses it
/// for the admin role only, so staff keep their existing pages.
class AdminTabScaffold extends StatelessWidget {
  const AdminTabScaffold({
    required this.current,
    required this.child,
    super.key,
  });

  final AdminTab current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: AdminBottomNavigation(current: current),
  );
}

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
  Widget build(BuildContext context, WidgetRef ref) => FitTabBar(
    selectedIndex: current.index,
    items: [
      for (final tab in AdminTab.values)
        FitTabItem(
          key: ValueKey('admin_tab_${tab.name}'),
          label: tab.label,
          icon: tab.icon,
          selectedIcon: tab.selectedIcon,
          badgeCount: tab == AdminTab.notifications
              ? ref.watch(unreadNotificationCountProvider)
              : 0,
        ),
    ],
    onSelected: (index) {
      final tab = AdminTab.values[index];
      if (tab == current) {
        onReselect?.call();
      } else {
        context.go(tab.path);
      }
    },
  );
}
