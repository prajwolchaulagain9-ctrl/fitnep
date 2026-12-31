import 'package:flutter/material.dart';

import '../../routes/app_routes.dart';
import '../../shared/widgets/workspace_tabs.dart';

/// The four client destinations shown in the bottom navigation: Home, My
/// Plan, Support Chat, Consultation (owner decision, 2026-12-13). Explore
/// opens from its Home Quick Access card; Notifications and Profile open
/// from the Home top bar.
enum ClientTab implements WorkspaceTab {
  home('Home', Icons.home_outlined, Icons.home_rounded, AppRoutes.clientHome),
  plan(
    'My Plan',
    Icons.restaurant_menu_outlined,
    Icons.restaurant_menu_rounded,
    AppRoutes.clientRecords,
  ),
  supportChat(
    'Support Chat',
    Icons.chat_bubble_outline_rounded,
    Icons.chat_bubble_rounded,
    AppRoutes.clientSupportChat,
  ),
  consultations(
    'Consultation',
    Icons.event_note_outlined,
    Icons.event_note_rounded,
    AppRoutes.clientConsultations,
  );

  const ClientTab(this.label, this.icon, this.selectedIcon, this.path);

  @override
  final String label;
  @override
  final IconData icon;
  @override
  final IconData selectedIcon;
  @override
  final String path;
}

/// Wraps a client page with the shared bottom navigation.
class ClientTabScaffold extends WorkspaceTabScaffold<ClientTab> {
  const ClientTabScaffold({required super.child, super.current, super.key});

  @override
  Widget buildTabBar() => ClientBottomNavigation(current: current);
}

/// The client bottom bar.
class ClientBottomNavigation extends WorkspaceTabBar<ClientTab> {
  const ClientBottomNavigation({
    super.current = ClientTab.home,
    super.onReselect,
    super.onNavigate,
    super.key,
  }) : super(tabs: ClientTab.values, keyPrefix: 'client_tab');
}
