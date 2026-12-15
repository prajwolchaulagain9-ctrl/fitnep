import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// The dietitian destinations shown in the bottom navigation (D1,
/// 2026-12-13). Notifications opens from the bell on Home instead, with the
/// unread count; its route is unchanged.
enum DietitianTab {
  home(
    'Home',
    Icons.home_outlined,
    Icons.home_rounded,
    AppRoutes.dietitianHome,
  ),
  clients(
    'Clients',
    Icons.people_outline_rounded,
    Icons.people_rounded,
    AppRoutes.assignedClients,
  ),
  agenda(
    'Agenda',
    Icons.event_note_outlined,
    Icons.event_note_rounded,
    AppRoutes.dietitianConsultations,
  ),
  profile(
    'Profile',
    Icons.person_outline_rounded,
    Icons.person_rounded,
    AppRoutes.ownProfile,
  );

  const DietitianTab(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Wraps a dietitian page with the shared bottom navigation. Pages that are
/// not tabs (Notifications) pass no [current], so no tab is highlighted but
/// the dietitian can still move between tabs.
class DietitianTabScaffold extends StatelessWidget {
  const DietitianTabScaffold({required this.child, this.current, super.key});

  final DietitianTab? current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: DietitianBottomNavigation(current: current),
  );
}

class DietitianBottomNavigation extends StatelessWidget {
  const DietitianBottomNavigation({
    this.current = DietitianTab.home,
    this.onReselect,
    this.onNavigate,
    super.key,
  });

  /// The highlighted tab, or null on a page that is not a tab.
  final DietitianTab? current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  /// Overrides navigation; defaults to `context.go(tab.path)`.
  final ValueChanged<DietitianTab>? onNavigate;

  @override
  Widget build(BuildContext context) => FitTabBar(
    selectedIndex: current?.index ?? -1,
    items: [
      for (final tab in DietitianTab.values)
        FitTabItem(
          key: ValueKey('dietitian_tab_${tab.name}'),
          label: tab.label,
          icon: tab.icon,
          selectedIcon: tab.selectedIcon,
        ),
    ],
    onSelected: (index) {
      final tab = DietitianTab.values[index];
      if (tab == current) {
        onReselect?.call();
      } else if (onNavigate != null) {
        onNavigate!(tab);
      } else {
        context.go(tab.path);
      }
    },
  );
}
