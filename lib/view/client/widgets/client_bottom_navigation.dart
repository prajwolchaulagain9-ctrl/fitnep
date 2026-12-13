import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';

import '../../routes/app_routes.dart';

/// The four client destinations shown in the bottom navigation: Home, My
/// Plan, Support Chat, Consultation (owner decision, 2026-12-13). Explore
/// opens from its Home Quick Access card; Notifications and Profile open
/// from the Home top bar.
enum ClientTab {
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

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Wraps a client page with the shared bottom navigation. Pages that are
/// not tabs (Notifications, Profile) pass no [current], so no tab is
/// highlighted but the client can still move between tabs.
class ClientTabScaffold extends StatelessWidget {
  const ClientTabScaffold({required this.child, this.current, super.key});

  final ClientTab? current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: ClientBottomNavigation(current: current),
  );
}

/// The client bottom bar.
class ClientBottomNavigation extends StatelessWidget {
  const ClientBottomNavigation({
    this.current = ClientTab.home,
    this.onReselect,
    this.onNavigate,
    super.key,
  });

  /// The highlighted tab, or null on a page that is not a tab.
  final ClientTab? current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  /// Overrides navigation; defaults to `context.go(tab.path)`.
  final ValueChanged<ClientTab>? onNavigate;

  @override
  Widget build(BuildContext context) {
    return FitTabBar(
      selectedIndex: current?.index ?? -1,
      items: [
        for (final tab in ClientTab.values)
          FitTabItem(
            key: ValueKey('client_tab_${tab.name}'),
            label: tab.label,
            icon: tab.icon,
            selectedIcon: tab.selectedIcon,
          ),
      ],
      onSelected: (index) {
        final tab = ClientTab.values[index];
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
}
