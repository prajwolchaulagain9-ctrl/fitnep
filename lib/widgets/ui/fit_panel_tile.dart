import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// One filled row inside a card or dialog: a food, a portion, an entry that
/// belongs to the content around it. A row that stands on the page by itself
/// is a `FitCard` or a `FitActionCard`.
class FitPanelTile extends StatelessWidget {
  const FitPanelTile({
    required this.title,
    this.details = const [],
    this.leading,
    this.trailing,
    this.onTap,
    super.key,
  });

  final String title;

  /// The lines below the title, in small text.
  final List<Widget> details;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  static const _shape = RoundedRectangleBorder(borderRadius: AppRadius.medium);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      // Dark mode: the featured surface.
      color: theme.brightness == Brightness.dark
          ? theme.colorScheme.surfaceContainerHigh
          : theme.colorScheme.surfaceContainerHighest,
      shape: _shape,
      child: ListTile(
        shape: _shape,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xxs,
        ),
        leading: leading,
        title: Text(
          title,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: details.isEmpty
            ? null
            : DefaultTextStyle.merge(
                style: theme.textTheme.bodySmall,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: details,
                ),
              ),
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }
}
