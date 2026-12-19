import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// The staff destinations shown in the bottom navigation, always these five.
/// Notifications and Profile open from the bell and avatar on Home. Payment
/// verification belongs to the Admin dashboard and has no staff tab.
enum StaffTab {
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

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;

  /// The stable widget key of this tab, such as `staff_tab_plans`.
  ValueKey<String> get key => ValueKey('staff_tab_$name');
}

/// Wraps a staff page with the staff bottom navigation. The router uses it
/// for the staff role only. Pages that are not tabs (Notifications, Profile)
/// pass no [current], so no tab is highlighted.
class StaffTabScaffold extends StatelessWidget {
  const StaffTabScaffold({required this.child, this.current, super.key});

  final StaffTab? current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: StaffBottomNavigation(current: current),
  );
}

class StaffBottomNavigation extends StatelessWidget {
  const StaffBottomNavigation({
    required this.current,
    this.onReselect,
    super.key,
  });

  /// The highlighted tab, or null on a page that is not a tab.
  final StaffTab? current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  @override
  Widget build(BuildContext context) => FitTabBar(
    selectedIndex: current?.index ?? -1,
    items: [
      for (final tab in StaffTab.values)
        FitTabItem(
          key: tab.key,
          label: tab.label,
          icon: tab.icon,
          selectedIcon: tab.selectedIcon,
        ),
    ],
    onSelected: (index) {
      final tab = StaffTab.values[index];
      if (tab == current) {
        onReselect?.call();
      } else {
        context.go(tab.path);
      }
    },
  );
}
