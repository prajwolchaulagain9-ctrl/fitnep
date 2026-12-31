import 'package:flutter/material.dart';

import '../../routes/app_routes.dart';
import '../../shared/widgets/workspace_tabs.dart';

/// The dietitian destinations shown in the bottom navigation (D1,
/// 2026-12-13). Notifications opens from the bell on Home instead, with the
/// unread count; its route is unchanged.
enum DietitianTab implements WorkspaceTab {
  home(
    'Home',
    Icons.home_outlined,
    Icons.home_rounded,
    AppRoutes.dietitianHome,
  ),
  clients(
    'Clients',
    Icons.people_alt_outlined,
    Icons.people_alt_rounded,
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

  @override
  final String label;
  @override
  final IconData icon;
  @override
  final IconData selectedIcon;
  @override
  final String path;
}

/// Wraps a dietitian page with the shared bottom navigation.
class DietitianTabScaffold extends WorkspaceTabScaffold<DietitianTab> {
  const DietitianTabScaffold({required super.child, super.current, super.key});

  @override
  Widget buildTabBar() => DietitianBottomNavigation(current: current);
}

/// The dietitian bottom bar.
class DietitianBottomNavigation extends WorkspaceTabBar<DietitianTab> {
  const DietitianBottomNavigation({
    super.current = DietitianTab.home,
    super.onReselect,
    super.onNavigate,
    super.key,
  }) : super(tabs: DietitianTab.values, keyPrefix: 'dietitian_tab');
}
