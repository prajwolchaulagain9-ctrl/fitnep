import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import 'diet_plan_nutrition_summary.dart';

/// Compact reorder control shared by portion rows and the day-wise editor.
class DietPlanReorderButton extends StatelessWidget {
  const DietPlanReorderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon, size: 18),
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
  );
}

class DietPlanPortions extends StatelessWidget {
  const DietPlanPortions({
    required this.foods,
    this.draftCatalogue = const {},
    this.onEdit,
    this.onRemove,
    this.onMove,
    this.enabled = true,
    this.showHeader = true,
    this.showDailyNutrition = true,
    this.showEmptyDays = false,
    super.key,
  });

  final List<DietPlanFood> foods;

  /// Only the editor supplies catalogue references for legacy draft portions.
  final Map<String, FoodCatalogueItem> draftCatalogue;
  final ValueChanged<int>? onEdit;
  final ValueChanged<int>? onRemove;

  /// Moves the food at the given index by `delta` (-1 up, 1 down).
  final void Function(int index, int delta)? onMove;
  final bool enabled;

  /// Hidden when a parent (for example a meal heading) already labels the list.
  final bool showHeader;
  final bool showDailyNutrition;
  final bool showEmptyDays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nutrition = DietPlanNutrition.calculate(foods, draftCatalogue);
    final bySlot = <DietPlanMealSlot?, List<int>>{};
    for (final (index, food) in foods.indexed) {
      (bySlot[food.slot] ??= []).add(index);
    }
    final days = showEmptyDays
        ? List.generate(DietPlanFood.dayCount, (index) => index + 1)
        : (nutrition.byDay.keys.toList()..sort());
    final missingNutrition = nutrition.foodsMissingNutrition.toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (showHeader)
          Semantics(
            header: true,
            child: Text('Food portions', style: theme.textTheme.titleSmall),
          ),
        for (final day in days) ...[
          if (showDailyNutrition)
            if (nutrition.byDay[day] case final total?)
              DietPlanNutritionSummary(
                title: 'Day $day',
                total: total,
                isDaily: true,
                announceChanges: onEdit != null,
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Day $day'),
                subtitle: const Text('No meals on this day.'),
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
          if (showHeader)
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
            if (missingNutrition && food.amount != null)
              Text('Nutrition unavailable', style: theme.textTheme.bodySmall),
          ],
        ),
        onTap: enabled && onEdit != null ? () => onEdit!(index) : null,
        trailing: onRemove == null && onMove == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onMove != null) ...[
                    DietPlanReorderButton(
                      tooltip: 'Move ${food.name} up',
                      icon: Icons.keyboard_arrow_up,
                      onPressed: enabled && index > 0
                          ? () => onMove!(index, -1)
                          : null,
                    ),
                    DietPlanReorderButton(
                      tooltip: 'Move ${food.name} down',
                      icon: Icons.keyboard_arrow_down,
                      onPressed: enabled && index + 1 < foods.length
                          ? () => onMove!(index, 1)
                          : null,
                    ),
                  ],
                  if (onRemove != null)
                    IconButton(
                      tooltip: 'Remove ${food.name}',
                      onPressed: enabled ? () => onRemove!(index) : null,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
      ),
    );
  }
}
