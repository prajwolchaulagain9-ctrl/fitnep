import 'package:flutter/material.dart';

import '../../routes/app_routes.dart';
import '../../shared/widgets/workspace_tabs.dart';

/// The staff destinations shown in the bottom navigation, always these five.
/// Notifications and Profile open from the bell and avatar on Home. Payment
/// verification belongs to the Admin dashboard and has no staff tab.
enum StaffTab implements WorkspaceTab {
  home('Home', Icons.home_outlined, Icons.home_rounded, AppRoutes.staffHome),
  clients(
    'Clients',
    Icons.people_alt_outlined,
    Icons.people_alt_rounded,
    AppRoutes.assignedClients,
  ),
  plans(
    'Plans',
    Icons.restaurant_menu_outlined,
    Icons.restaurant_menu_rounded,
    AppRoutes.staffPlans,
  ),
  chat(
    'Chat',
    Icons.chat_bubble_outline_rounded,
    Icons.chat_bubble_rounded,
    AppRoutes.staffChat,
  ),
  shifts(
    'Shifts',
    Icons.schedule_outlined,
    Icons.schedule_rounded,
    AppRoutes.staffShifts,
  );

  const StaffTab(this.label, this.icon, this.selectedIcon, this.path);

  @override
  final String label;
  @override
  final IconData icon;
  @override
  final IconData selectedIcon;
  @override
  final String path;

  static const keyPrefix = 'staff_tab';

  /// The stable widget key of this tab, such as `staff_tab_plans`.
  ValueKey<String> get key => WorkspaceTabBar.tabKey(keyPrefix, this);
}

/// Wraps a staff page with the staff bottom navigation. The router uses it
/// for the staff role only.
class StaffTabScaffold extends WorkspaceTabScaffold<StaffTab> {
  const StaffTabScaffold({required super.child, super.current, super.key});

  @override
  Widget buildTabBar() => StaffBottomNavigation(current: current);
}

/// The staff bottom bar.
class StaffBottomNavigation extends WorkspaceTabBar<StaffTab> {
  const StaffBottomNavigation({
    required super.current,
    super.onReselect,
    super.onNavigate,
    super.key,
  }) : super(tabs: StaffTab.values, keyPrefix: StaffTab.keyPrefix);
}
