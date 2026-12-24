import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';
import '../../view/theme/app_tokens.dart';

/// One destination in a [FitTabBar].
class FitTabItem {
  const FitTabItem({
    required this.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.badgeCount = 0,
    this.badgeDescription = 'unread',
  });

  final Key key;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// A count shown on the icon, such as unread notifications. Hidden at 0
  /// and shown as "99+" above 99.
  final int badgeCount;

  /// Read after the count by screen readers ("Notifications, 3 unread").
  final String badgeDescription;

  String get semanticLabel =>
      badgeCount > 0 ? '$label, $badgeCount $badgeDescription' : label;
}

/// The key of the count badge drawn on the tab with [tabKey].
Key fitTabBadgeKey(Key tabKey) => ValueKey(('fit_tab_badge', tabKey));

/// The pill-style bottom bar used by role workspaces. Labels scale down
/// instead of overflowing, so five tabs fit at 320 px with large text.
class FitTabBar extends StatelessWidget {
  const FitTabBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  final List<FitTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppLayout.tabBarWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                children: [
                  for (final (index, item) in items.indexed)
                    _FitTab(
                      key: item.key,
                      item: item,
                      selected: index == selectedIndex,
                      onPressed: () => onSelected(index),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FitTab extends StatelessWidget {
  const _FitTab({
    required this.item,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final FitTabItem item;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final selectedFill = dark ? colors.primaryContainer : colors.primary;
    final selectedInk = AppTheme.selectedTabForeground(colors);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Semantics(
          selected: selected,
          button: true,
          label: item.semanticLabel,
          excludeSemantics: true,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              backgroundColor: selected ? selectedFill : null,
              foregroundColor: selected ? selectedInk : colors.onSurfaceVariant,
              animationDuration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppMotion.fast,
              minimumSize: const Size(0, 56),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.large,
              ),
              textStyle: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 0,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _badged(
                  Icon(selected ? item.selectedIcon : item.icon, size: 24),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(item.label, maxLines: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _badged(Widget icon) {
    if (item.badgeCount <= 0) return icon;
    return Badge.count(
      key: fitTabBadgeKey(item.key),
      count: item.badgeCount,
      maxCount: 99,
      child: icon,
    );
  }
}
