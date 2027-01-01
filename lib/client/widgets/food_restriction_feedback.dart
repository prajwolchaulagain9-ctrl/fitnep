import 'package:flutter/material.dart';

import '../../nutrition/models/food_restriction_reason.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';

class FoodRestrictionsChecked extends StatelessWidget {
  const FoodRestrictionsChecked({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      spacing: AppSpacing.xs,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Icon(
            Icons.shield_outlined,
            size: AppSizes.iconSmall,
            color: color,
          ),
        ),
        Expanded(
          child: Text(
            'Checked against your recorded allergies and dietary restrictions.',
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class FoodRestrictionEmptyState extends StatelessWidget {
  const FoodRestrictionEmptyState(this.reason, {super.key});

  final FoodRestrictionReason reason;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: switch (reason) {
      FoodRestrictionReason.conflict => const FitEmptyState(
        icon: Icons.shield_outlined,
        title: 'No compatible alternatives',
        message: 'The available alternatives conflict with your recorded allergies or dietary restrictions. Contact your dietitian to explore other options.',
      ),
      FoodRestrictionReason.informationRequired => const FitEmptyState(
        icon: Icons.info_outline_rounded,
        title: 'More information needed',
        message: 'We couldn’t verify these alternatives against your allergies and dietary restrictions. Contact your dietitian for help.',
      ),
    },
  );
}
