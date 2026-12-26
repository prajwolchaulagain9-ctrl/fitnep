import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Calories and macronutrients of a meal or a day. Only catalogue foods are
/// calculated; what was left out is always said.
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
    final manual = total.manualPortions;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDaily
            ? colors.primaryContainer
            // The featured surface in dark mode, where the card has the low one.
            : theme.brightness == Brightness.dark
            ? colors.surfaceContainerHigh
            : colors.surfaceContainerLow,
        borderRadius: AppRadius.medium,
      ),
      child: Padding(
        padding: AppLayout.panelPadding,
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
                    ? Text(
                        manual > 0 && excluded == 0
                            ? 'No calculated totals: manually added foods are '
                                  'not calculated'
                            : 'Nutrition totals unavailable',
                      )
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
              if (values != null && manual > 0)
                Text(
                  manual == 1
                      ? 'Calculated from catalogue foods. 1 manually added '
                            'food is not included.'
                      : 'Calculated from catalogue foods. $manual manually '
                            'added foods are not included.',
                  key: const Key('nutrition_summary_manual_note'),
                  style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
