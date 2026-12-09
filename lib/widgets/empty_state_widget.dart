import 'package:flutter/material.dart';

import 'ui/fitnep_ui.dart';

/// The older empty-state API, kept for its call sites. It draws the shared
/// [FitEmptyState], which scrolls instead of overflowing on small screens
/// with large text.
class EmptyStateWidget extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onAction;
  final String? actionLabel;

  const EmptyStateWidget({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.search_off_rounded,
    this.onAction,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) => FitEmptyState(
    title: title,
    message: subtitle,
    icon: icon,
    action: onAction != null && actionLabel != null
        ? OutlinedButton.icon(
            onPressed: onAction,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(actionLabel!),
          )
        : null,
  );
}
