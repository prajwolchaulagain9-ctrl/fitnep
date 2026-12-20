import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../widgets/ui/fitnep_ui.dart';

/// One destination in a role's bottom bar. Each role lists its own tabs in an
/// enum that implements this (`ClientTab`, `StaffTab`, `DietitianTab`,
/// `AdminTab`); the bar, its behaviour and its look are shared.
abstract interface class WorkspaceTab implements Enum {
  String get label;
  IconData get icon;
  IconData get selectedIcon;

  /// The route the tab opens.
  String get path;
}

/// The bottom bar of a role workspace. Tabs open with `context.go`, which
/// replaces the history, so a tab page never shows a back button.
class WorkspaceTabBar<T extends WorkspaceTab> extends StatelessWidget {
  const WorkspaceTabBar({
    required this.tabs,
    required this.keyPrefix,
    required this.current,
    this.badges = const {},
    this.onReselect,
    this.onNavigate,
    super.key,
  });

  final List<T> tabs;

  /// Every tab has the stable key `<keyPrefix>_<enum name>`, for example
  /// `client_tab_home`.
  final String keyPrefix;

  /// The highlighted tab, or null on a page that is not a tab.
  final T? current;

  /// Counts shown on tabs, such as unread notifications.
  final Map<T, int> badges;

  /// Called when the already selected tab is tapped again.
  final VoidCallback? onReselect;

  /// Overrides navigation; defaults to `context.go(tab.path)`.
  final ValueChanged<T>? onNavigate;

  static ValueKey<String> tabKey(String keyPrefix, WorkspaceTab tab) =>
      ValueKey('${keyPrefix}_${tab.name}');

  @override
  Widget build(BuildContext context) => FitTabBar(
    selectedIndex: current?.index ?? -1,
    items: [
      for (final tab in tabs)
        FitTabItem(
          key: tabKey(keyPrefix, tab),
          label: tab.label,
          icon: tab.icon,
          selectedIcon: tab.selectedIcon,
          badgeCount: badges[tab] ?? 0,
        ),
    ],
    onSelected: (index) {
      final tab = tabs[index];
      if (tab == current) {
        onReselect?.call();
      } else if (onNavigate case final navigate?) {
        navigate(tab);
      } else {
        context.go(tab.path);
      }
    },
  );
}

/// Adds a role's bottom bar to a page that does not draw its own. Pages that
/// are not tabs (Notifications, Profile) pass no [current], so no tab is
/// highlighted but the user can still move between tabs.
abstract class WorkspaceTabScaffold<T extends WorkspaceTab>
    extends StatelessWidget {
  const WorkspaceTabScaffold({required this.child, this.current, super.key});

  final T? current;
  final Widget child;

  /// The role's own bottom bar with [current] highlighted.
  @protected
  Widget buildTabBar();

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: child, bottomNavigationBar: buildTabBar());
}
