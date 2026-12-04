import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';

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
    this.onEdit,
    this.onRemove,
    this.onMove,
    this.enabled = true,
    this.showHeader = true,
    super.key,
  });

  final List<DietPlanFood> foods;
  final ValueChanged<int>? onEdit;
  final ValueChanged<int>? onRemove;

  /// Moves the food at the given index by `delta` (-1 up, 1 down).
  final void Function(int index, int delta)? onMove;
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
              trailing: onRemove == null && onMove == null
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onMove case final move?)
                          DietPlanReorderButton(
                            tooltip: 'Move ${food.name} up',
                            icon: Icons.arrow_upward,
                            onPressed: enabled && index > 0
                                ? () => move(index, -1)
                                : null,
                          ),
                        if (onMove case final move?)
                          DietPlanReorderButton(
                            tooltip: 'Move ${food.name} down',
                            icon: Icons.arrow_downward,
                            onPressed: enabled && index < foods.length - 1
                                ? () => move(index, 1)
                                : null,
                          ),
                        if (onRemove != null)
                          IconButton(
                            tooltip: 'Remove ${food.name}',
                            onPressed: enabled ? () => onRemove!(index) : null,
                            icon: const Icon(Icons.close),
                          ),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}
