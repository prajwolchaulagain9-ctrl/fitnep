import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import 'diet_plan_nutrition_summary.dart';

class DietPlanPortions extends StatelessWidget {
  const DietPlanPortions({
    required this.foods,
    this.draftCatalogue = const {},
    this.onEdit,
    this.onRemove,
    this.enabled = true,
    super.key,
  });

  final List<DietPlanFood> foods;

  /// Only the editor supplies catalogue references for legacy draft portions.
  final Map<String, FoodCatalogueItem> draftCatalogue;
  final ValueChanged<int>? onEdit;
  final ValueChanged<int>? onRemove;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nutrition = DietPlanNutrition.calculate(foods, draftCatalogue);
    final bySlot = <DietPlanMealSlot?, List<int>>{};
    for (final (index, food) in foods.indexed) {
      (bySlot[food.slot] ??= []).add(index);
    }
    final days = nutrition.byDay.keys.toList()..sort();
    final missingNutrition = nutrition.foodsMissingNutrition.toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          header: true,
          child: Text('Food portions', style: theme.textTheme.titleSmall),
        ),
        for (final day in days) ...[
          DietPlanNutritionSummary(
            title: 'Day $day',
            total: nutrition.byDay[day]!,
            isDaily: true,
            announceChanges: onEdit != null,
          ),
          for (final meal in DietPlanMeal.values)
            if (bySlot[(day: day, meal: meal)] case final indices?) ...[
              DietPlanNutritionSummary(
                title: meal.label,
                total: nutrition.byMeal[(day: day, meal: meal)]!,
              ),
              for (final index in indices)
                _portionRow(
                  theme,
                  index,
                  missingNutrition.contains(foods[index]),
                ),
            ],
        ],
        if (bySlot[null] case final indices?) ...[
          if (days.isNotEmpty)
            Semantics(
              header: true,
              child: Text('Unscheduled', style: theme.textTheme.titleSmall),
            ),
          Text(
            'Unscheduled portions are excluded from meal and daily totals.',
            style: theme.textTheme.bodySmall,
          ),
          for (final index in indices)
            _portionRow(theme, index, missingNutrition.contains(foods[index])),
        ],
      ],
    );
  }

  Widget _portionRow(ThemeData theme, int index, bool missingNutrition) {
    final food = foods[index];
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    );
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      shape: shape,
      child: ListTile(
        shape: shape,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: onEdit == null
            ? null
            : const Icon(Icons.edit_outlined, semanticLabel: 'Edit amount'),
        title: Text(food.name, style: theme.textTheme.bodyMedium),
        subtitle: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              food.isCustom
                  ? '${food.portionLabel} · Custom'
                  : food.portionLabel,
              style: theme.textTheme.bodySmall,
            ),
            if (missingNutrition)
              Text('Nutrition unavailable', style: theme.textTheme.bodySmall),
          ],
        ),
        onTap: enabled && onEdit != null ? () => onEdit!(index) : null,
        trailing: onRemove == null
            ? null
            : IconButton(
                tooltip: 'Remove ${food.name}',
                onPressed: enabled ? () => onRemove!(index) : null,
                icon: const Icon(Icons.close),
              ),
      ),
    );
  }
}
