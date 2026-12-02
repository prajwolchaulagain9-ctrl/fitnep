import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';

class DietPlanPortions extends StatelessWidget {
  const DietPlanPortions({
    required this.foods,
    this.onEdit,
    this.onRemove,
    this.enabled = true,
    this.showHeader = true,
    super.key,
  });

  final List<DietPlanFood> foods;
  final ValueChanged<int>? onEdit;
  final ValueChanged<int>? onRemove;
  final bool enabled;

  /// Hidden when a parent (for example a meal heading) already labels the list.
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (showHeader)
          Semantics(
            header: true,
            child: Text('Food portions', style: theme.textTheme.titleSmall),
          ),
        for (final (index, food) in foods.indexed)
          Material(
            color: theme.colorScheme.surfaceContainerHighest,
            shape: shape,
            child: ListTile(
              shape: shape,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 4,
              ),
              leading: onEdit == null
                  ? null
                  : const Icon(
                      Icons.edit_outlined,
                      semanticLabel: 'Edit amount',
                    ),
              title: Text(food.name, style: theme.textTheme.bodyMedium),
              subtitle: Text(
                food.isCustom
                    ? '${food.portionLabel} · Custom'
                    : food.portionLabel,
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
          ),
      ],
    );
  }
}
