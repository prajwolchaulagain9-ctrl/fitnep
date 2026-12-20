import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// One labelled value on a details page, with an optional icon.
///
/// The label sits above the value, so long values and large text never
/// squeeze into a fixed-width column.
class FitDetailRow extends StatelessWidget {
  const FitDetailRow({
    required this.label,
    required this.value,
    this.icon,
    super.key,
  });

  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          if (icon case final icon?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.hairline),
              child: Icon(
                icon,
                size: AppSizes.iconSmall,
                color: colors.onSurfaceVariant,
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.hairline,
              children: [
                Text(label, style: theme.textTheme.bodySmall),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
