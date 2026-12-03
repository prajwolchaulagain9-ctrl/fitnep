import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';

class DietPlanPortions extends StatelessWidget {
  const DietPlanPortions({
    required this.foods,
    this.onEdit,
    this.onRemove,
    this.enabled = true,
    super.key,
  });

  final List<DietPlanFood> foods;
  final ValueChanged<int>? onEdit;
  final ValueChanged<int>? onRemove;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bySlot = <DietPlanMealSlot?, List<int>>{};
    for (final (index, food) in foods.indexed) {
      (bySlot[food.slot] ??= []).add(index);
    }
    final days = bySlot.keys.nonNulls.map((slot) => slot.day).toSet().toList()
      ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          header: true,
          child: Text('Food portions', style: theme.textTheme.titleSmall),
        ),
        for (final day in days) ...[
          Semantics(
            header: true,
            child: Text('Day $day', style: theme.textTheme.titleSmall),
          ),
          for (final meal in DietPlanMeal.values)
            if (bySlot[(day: day, meal: meal)] case final indices?) ...[
              Semantics(
                header: true,
                child: Text(meal.label, style: theme.textTheme.labelLarge),
              ),
              for (final index in indices) _portionRow(theme, index),
            ],
        ],
        if (bySlot[null] case final indices?) ...[
          if (days.isNotEmpty)
            Semantics(
              header: true,
              child: Text('Unscheduled', style: theme.textTheme.titleSmall),
            ),
          for (final index in indices) _portionRow(theme, index),
        ],
      ],
    );
  }

  Widget _portionRow(ThemeData theme, int index) {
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
        subtitle: Text(
          food.isCustom ? '${food.portionLabel} · Custom' : food.portionLabel,
          style: theme.textTheme.bodySmall,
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
