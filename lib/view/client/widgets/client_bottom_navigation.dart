import 'package:flutter/material.dart';

class ClientBottomNavigation extends StatelessWidget {
  const ClientBottomNavigation({required this.onHomePressed, super.key});

  final VoidCallback onHomePressed;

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
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  _Tab(
                    label: 'Home',
                    icon: Icons.home_outlined,
                    selected: true,
                    onPressed: onHomePressed,
                  ),
                  const _Tab(
                    label: 'Pro',
                    icon: Icons.workspace_premium_outlined,
                  ),
                  const _Tab(label: 'Explore', icon: Icons.explore_outlined),
                  const _Tab(label: 'Store', icon: Icons.shopping_bag_outlined),
                  const _Tab(label: 'Tools', icon: Icons.build_outlined),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.icon,
    this.selected = false,
    this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Semantics(
          selected: selected,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              backgroundColor: selected ? colors.primaryContainer : null,
              foregroundColor: selected
                  ? colors.primary
                  : colors.onSurfaceVariant,
              disabledForegroundColor: colors.onSurfaceVariant,
              minimumSize: const Size(0, 56),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              textStyle: theme.textTheme.labelMedium?.copyWith(
                letterSpacing: 0,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 26),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, maxLines: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
