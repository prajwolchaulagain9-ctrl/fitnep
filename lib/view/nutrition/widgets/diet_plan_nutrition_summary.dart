import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/nutrition/diet_plan_nutrition.dart';

class DietPlanNutritionSummary extends StatelessWidget {
  const DietPlanNutritionSummary({
    required this.title,
    required this.total,
    this.isDaily = false,
    this.announceChanges = false,
    super.key,
  });

  final String title;
  final NutritionTotal total;
  final bool isDaily;
  final bool announceChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = isDaily ? colors.onPrimaryContainer : colors.onSurface;
    final format = NumberFormat(
      '#,##0.##',
      Localizations.localeOf(context).toString(),
    ).format;
    final values = total.values;
    final excluded = total.excludedPortions;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDaily ? colors.primaryContainer : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Semantics(
          liveRegion: announceChanges,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style:
                      (isDaily
                              ? theme.textTheme.titleSmall
                              : theme.textTheme.labelLarge)
                          ?.copyWith(color: foreground),
                ),
              ),
              DefaultTextStyle.merge(
                style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                child: values == null
                    ? const Text('Nutrition totals unavailable')
                    : Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text('${format(values.caloriesKcal)} kcal'),
                          Text('${format(values.proteinGrams)} g protein'),
                          Text('${format(values.carbohydrateGrams)} g carbs'),
                          Text('${format(values.fatGrams)} g fat'),
                        ],
                      ),
              ),
              if (values != null && excluded > 0)
                Text(
                  excluded == 1
                      ? '1 portion excluded'
                      : '$excluded portions excluded',
                  style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
