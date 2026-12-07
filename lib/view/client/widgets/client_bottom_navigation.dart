import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

import '../../routes/app_routes.dart';

/// The five client destinations shown in the bottom navigation.
enum ClientTab {
  home('Home', Icons.home_outlined, Icons.home_rounded, AppRoutes.clientHome),
  plan(
    'My Plan',
    Icons.restaurant_menu_outlined,
    Icons.restaurant_menu_rounded,
    AppRoutes.clientRecords,
  ),
  consultations(
    'Consultations',
    Icons.event_note_outlined,
    Icons.event_note_rounded,
    AppRoutes.clientConsultations,
  ),
  notifications(
    'Notifications',
    Icons.notifications_none_rounded,
    Icons.notifications_rounded,
    AppRoutes.clientNotifications,
  ),
  profile(
    'Profile',
    Icons.person_outline_rounded,
    Icons.person_rounded,
    AppRoutes.ownProfile,
  );

  const ClientTab(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Wraps a client page with the shared bottom navigation.
class ClientTabScaffold extends StatelessWidget {
  const ClientTabScaffold({
    required this.current,
    required this.child,
    super.key,
  });

  final ClientTab current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: ClientBottomNavigation(current: current),
  );
}

/// The client bottom bar. The Notifications tab shows the unread count from
/// the signed-in account's notification list (loaded once per session).
class ClientBottomNavigation extends ConsumerWidget {
  const ClientBottomNavigation({
    this.current = ClientTab.home,
    this.onReselect,
    this.onNavigate,
    super.key,
  });

  final ClientTab current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  /// Overrides navigation; defaults to `context.go(tab.path)`.
  final ValueChanged<ClientTab>? onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadNotificationCountProvider);
    return FitTabBar(
      selectedIndex: current.index,
      items: [
        for (final tab in ClientTab.values)
          FitTabItem(
            key: ValueKey('client_tab_${tab.name}'),
            label: tab.label,
            icon: tab.icon,
            selectedIcon: tab.selectedIcon,
            badgeCount: tab == ClientTab.notifications ? unread : 0,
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
