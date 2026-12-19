import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import 'diet_plan_nutrition_summary.dart';

/// A food conflict warning shown under a portion in the plan editor.
class DietPlanPortionWarning {
  const DietPlanPortionWarning({
    required this.messages,
    this.acknowledged = false,
    this.onAcknowledge,
  });

  final List<String> messages;
  final bool acknowledged;
  final VoidCallback? onAcknowledge;
}

/// Asks the dietitian for the written reason required to keep a food that
/// conflicts with the client's allergies or dietary restrictions. [uses] is
/// how many uses of the food the reason covers now, this one included, and
/// [unconfirmedUses] how many others wait for their food checks.
Future<String?> showDietPlanAcknowledgementDialog(
  BuildContext context, {
  required String foodName,
  required List<String> messages,
  int uses = 1,
  int unconfirmedUses = 0,
}) => showDialog<String>(
  context: context,
  builder: (_) => _DietPlanAcknowledgementDialog(
    foodName: foodName,
    messages: messages,
    uses: uses,
    unconfirmedUses: unconfirmedUses,
  ),
);

class _DietPlanAcknowledgementDialog extends StatefulWidget {
  const _DietPlanAcknowledgementDialog({
    required this.foodName,
    required this.messages,
    required this.uses,
    required this.unconfirmedUses,
  });

  final String foodName;
  final List<String> messages;
  final int uses;
  final int unconfirmedUses;

  /// Says "all" only when no other use still waits for its checks.
  String? get coverage {
    if (unconfirmedUses == 0) {
      return uses == 1
          ? null
          : 'Your reason covers all $uses places in this plan where '
                '$foodName has the same warning.';
    }
    final covered = uses == 1
        ? 'For now your reason covers only this place.'
        : 'For now your reason covers $uses places.';
    final waiting = unconfirmedUses == 1
        ? '1 other place'
        : '$unconfirmedUses other places';
    return '$covered The food checks for $foodName are not confirmed yet in '
        '$waiting, which may still ask for a reason. Yours is used there too '
        'if the same warning is confirmed, at the latest when the plan is '
        'saved.';
  }

  @override
  State<_DietPlanAcknowledgementDialog> createState() =>
      _DietPlanAcknowledgementDialogState();
}

class _DietPlanAcknowledgementDialogState
    extends State<_DietPlanAcknowledgementDialog> {
  final _formKey = GlobalKey<FormState>();
  String _reason = '';

  void _confirm() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(_reason.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Acknowledge food warning'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Keeping ${widget.foodName} requires a written reason.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              for (final message in widget.messages)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              if (widget.coverage case final coverage?)
                Text(
                  coverage,
                  key: const Key('plan_acknowledgement_uses'),
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              TextFormField(
                autofocus: true,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Reason for keeping this food (required)',
                  helperText:
                      'Explain why this ingredient is safe for this client.',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a written reason.'
                    : null,
                onChanged: (value) => _reason = value,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('Confirm acknowledgement'),
        ),
      ],
    );
  }
}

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
    this.warningFor,
    this.showFoodSource = false,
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

  /// Resolves the warning (and acknowledgement state) for a portion index.
  final DietPlanPortionWarning? Function(int index)? warningFor;

  /// For dietitians and staff: says where each food's nutrition comes from
  /// (calculated from the catalogue, entered by the dietitian, or
  /// unavailable) and marks manually added foods.
  final bool showFoodSource;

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
    final warning = warningFor?.call(index);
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
                  : food.isManual && showFoodSource
                  ? '${food.portionLabel} · Added manually'
                  : food.portionLabel,
              style: theme.textTheme.bodySmall,
            ),
            if (food.preparation case final preparation?)
              Text(
                'Preparation: $preparation',
                style: theme.textTheme.bodySmall,
              ),
            if (food.isManual) ...[
              if (showFoodSource)
                Text(switch (food.enteredNutrition) {
                  final entered? => 'Entered nutrition: ${entered.label}',
                  null => 'Nutrition not entered',
                }, style: theme.textTheme.bodySmall),
            ] else if (missingNutrition && food.amount != null)
              Text('Nutrition unavailable', style: theme.textTheme.bodySmall)
            else if (showFoodSource)
              if (DietPlanNutrition.forPortion(
                    food,
                    draftCatalogue[food.foodId],
                  )
                  case final values?)
                Text(
                  'Calculated: ${formatFoodNumber(double.parse(values.caloriesKcal.toStringAsFixed(1)))} kcal',
                  style: theme.textTheme.bodySmall,
                )
              else
                Text('Nutrition unavailable', style: theme.textTheme.bodySmall),
            if (warning != null && warning.messages.isNotEmpty) ...[
              const SizedBox(height: 4),
              if (warning.acknowledged)
                Text(
                  'Food warning acknowledged.',
                  style: theme.textTheme.bodySmall,
                )
              else ...[
                for (final message in warning.messages)
                  Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                Wrap(
                  spacing: 4,
                  children: [
                    if (onRemove != null)
                      TextButton(
                        onPressed: enabled ? () => onRemove!(index) : null,
                        child: const Text('Remove'),
                      ),
                    if (warning.onAcknowledge != null)
                      TextButton(
                        onPressed: enabled ? warning.onAcknowledge : null,
                        child: const Text('Acknowledge'),
                      ),
                  ],
                ),
              ],
            ],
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
