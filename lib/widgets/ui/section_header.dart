import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// A section title, with an optional line about the section and an action
/// such as "View all". [trailing] is for another control, usually one icon
/// button.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.trailing,
    super.key,
  }) : assert((actionLabel == null) == (onAction == null)),
       assert(trailing == null || actionLabel == null);

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Semantics(
      header: true,
      child: Text(title, style: theme.textTheme.titleLarge),
    );
    return Row(
      children: [
        Expanded(
          child: subtitle == null
              ? heading
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacing.xxs,
                  children: [
                    heading,
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
        ),
        if (actionLabel != null)
          TextButton(
            onPressed: onAction,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.hairline,
              children: [
                Text(actionLabel!),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: AppSizes.iconSmall,
                ),
              ],
            ),
          ),
        ?trailing,
      ],
    );
  }
}
