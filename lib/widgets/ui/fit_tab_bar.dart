import 'package:flutter/material.dart';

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
            constraints: const BoxConstraints(maxWidth: 640),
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
              backgroundColor: selected ? colors.primaryContainer : null,
              foregroundColor: selected
                  ? colors.primary
                  : colors.onSurfaceVariant,
              minimumSize: const Size(0, 56),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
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
                  context,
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

  Widget _badged(BuildContext context, Widget icon) {
    if (item.badgeCount <= 0) return icon;
    final colors = Theme.of(context).colorScheme;
    return Badge.count(
      key: fitTabBadgeKey(item.key),
      count: item.badgeCount,
      maxCount: 99,
      backgroundColor: colors.primary,
      textColor: colors.onPrimary,
      child: icon,
    );
  }
}
