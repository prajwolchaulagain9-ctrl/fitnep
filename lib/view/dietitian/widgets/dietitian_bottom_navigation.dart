import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// The five dietitian destinations shown in the bottom navigation.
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

  const DietitianTab(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Wraps a dietitian page with the shared bottom navigation.
class DietitianTabScaffold extends StatelessWidget {
  const DietitianTabScaffold({
    required this.current,
    required this.child,
    super.key,
  });

  final DietitianTab current;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: DietitianBottomNavigation(current: current),
  );
}

class DietitianBottomNavigation extends ConsumerWidget {
  const DietitianBottomNavigation({
    this.current = DietitianTab.home,
    this.onReselect,
    this.onNavigate,
    super.key,
  });

  final DietitianTab current;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  /// Overrides navigation; defaults to `context.go(tab.path)`.
  final ValueChanged<DietitianTab>? onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FitTabBar(
    selectedIndex: current.index,
    items: [
      for (final tab in DietitianTab.values)
        FitTabItem(
          key: ValueKey('dietitian_tab_${tab.name}'),
          label: tab.label,
          icon: tab.icon,
          selectedIcon: tab.selectedIcon,
          badgeCount: tab == DietitianTab.notifications
              ? ref.watch(unreadNotificationCountProvider)
              : 0,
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
