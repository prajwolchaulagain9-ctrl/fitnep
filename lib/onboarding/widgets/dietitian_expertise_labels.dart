import 'package:flutter/material.dart';

import '../../shared/theme/app_tokens.dart';

/// Informational expertise labels used on the directory and profiles.
class DietitianExpertiseLabels extends StatelessWidget {
  const DietitianExpertiseLabels({required this.areas, super.key});

  final Iterable<String> areas;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final area in areas)
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: AppRadius.small,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xxs,
              ),
              child: Text(
                area,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
