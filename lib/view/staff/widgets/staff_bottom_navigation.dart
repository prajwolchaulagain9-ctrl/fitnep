import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';

/// The staff destinations shown in the bottom navigation. Payments appears
/// only for staff who may verify payments; the audit log stays a Home and
/// drawer shortcut.
enum StaffTab {
  home('Home', Icons.home_outlined, Icons.home_rounded, AppRoutes.staffHome),
  clients(
    'Clients',
    Icons.people_alt_outlined,
    Icons.people_alt_rounded,
    AppRoutes.assignedClients,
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

  const StaffTab(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;

  /// The stable widget key of this tab, such as `staff_tab_payments`.
  ValueKey<String> get key => ValueKey('staff_tab_$name');
}

/// The tabs a staff member may see, using the same permission check as the
/// routes, so a tab is never offered for a page the gate would deny.
List<StaffTab> staffTabsFor(AuthorizationService authorization) => [
  for (final tab in StaffTab.values)
    if (tab != StaffTab.payments ||
        authorization.hasPermission('verify_payments'))
      tab,
];

/// Wraps a staff page with the staff bottom navigation. The router uses it
/// for the staff role only.
class StaffTabScaffold extends StatelessWidget {
  const StaffTabScaffold({
    required this.current,
    required this.child,
    super.key,
  });

  final StaffTab current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: StaffBottomNavigation(current: current),
  );
}

class StaffBottomNavigation extends ConsumerWidget {
  const StaffBottomNavigation({
    this.current = StaffTab.home,
    this.onReselect,
    super.key,
  });

  final StaffTab current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watching the session keeps the tabs in step with live permission
    // changes; the selected tab is found by destination, not position.
    final session = ref.watch(routeSessionProvider).value;
    final tabs = staffTabsFor(
      session?.authorization ?? const AuthorizationService(null),
    );
    final unread = ref.watch(unreadNotificationCountProvider);
    return FitTabBar(
      selectedIndex: tabs.indexOf(current),
      items: [
        for (final tab in tabs)
          FitTabItem(
            key: tab.key,
            label: tab.label,
            icon: tab.icon,
            selectedIcon: tab.selectedIcon,
            badgeCount: tab == StaffTab.notifications ? unread : 0,
          ),
      ],
      onSelected: (index) {
        final tab = tabs[index];
        if (tab == current) {
          onReselect?.call();
        } else {
          context.go(tab.path);
        }
      },
    );
  }
}
