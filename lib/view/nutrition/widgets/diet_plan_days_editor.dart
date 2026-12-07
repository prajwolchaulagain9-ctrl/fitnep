import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'diet_plan_portions.dart';
import 'food_catalogue_picker.dart';

/// Editable day-wise plan content: ordered days, free-text meals and portions.
///
/// The parent form reads [DietPlanDaysEditorState.days] when it saves, so meal
/// names typed into the form are included even when no rebuild has happened.
class DietPlanDaysEditor extends StatefulWidget {
  const DietPlanDaysEditor({
    required this.initialDays,
    this.enabled = true,
    super.key,
  });

  final List<DietPlanDay> initialDays;
  final bool enabled;

  static const maxDays = 60;
  static const maxMealsPerDay = 20;

  @override
  State<DietPlanDaysEditor> createState() => DietPlanDaysEditorState();
}

class DietPlanDaysEditorState extends State<DietPlanDaysEditor> {
  late final List<_DayDraft> _days;

  @override
  void initState() {
    super.initState();
    _days = widget.initialDays.isEmpty
        ? [_DayDraft.empty()]
        : widget.initialDays.map(_DayDraft.fromDay).toList();
  }

  @override
  void dispose() {
    for (final day in _days) {
      day.dispose();
    }
    super.dispose();
  }

  List<DietPlanDay> get days => [for (final day in _days) day.toDay()];

  void _addDay() {
    setState(() => _days.add(_DayDraft.empty()));
  }

  void _removeDay(int index) {
    setState(() => _days.removeAt(index).dispose());
  }

  /// Days are ordered by their position, so moving a day renumbers both left.
  void _move<T>(List<T> items, int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= items.length) return;
    setState(() => items.insert(target, items.removeAt(index)));
  }

  void _addMeal(_DayDraft day) {
    setState(() => day.meals.add(_MealDraft.empty()));
  }

  void _removeMeal(_DayDraft day, int index) {
    setState(() => day.meals.removeAt(index).dispose());
  }

  Future<void> _addFood(_MealDraft meal) async {
    final food = await showDialog<DietPlanFood>(
      context: context,
      builder: (_) => const FoodCataloguePicker(allowScheduling: false),
    );
    if (food != null && mounted) setState(() => meal.foods.add(food));
  }

  Future<void> _changeAmount(_MealDraft meal, int index) async {
    final food = await showFoodAmountDialog(
      context,
      meal.foods[index],
      allowScheduling: false,
    );
    if (food != null && mounted) setState(() => meal.foods[index] = food);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (index, day) in _days.indexed)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'Day ${index + 1}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    DietPlanReorderButton(
                      tooltip: 'Move day ${index + 1} up',
                      icon: Icons.arrow_upward,
                      onPressed: widget.enabled && index > 0
                          ? () => _move(_days, index, -1)
                          : null,
                    ),
                    DietPlanReorderButton(
                      tooltip: 'Move day ${index + 1} down',
                      icon: Icons.arrow_downward,
                      onPressed: widget.enabled && index < _days.length - 1
                          ? () => _move(_days, index, 1)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Remove day ${index + 1}',
                      onPressed: widget.enabled && _days.length > 1
                          ? () => _removeDay(index)
                          : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
                for (final (mealIndex, meal) in day.meals.indexed)
                  _MealFields(
                    meal: meal,
                    number: mealIndex + 1,
                    mealCount: day.meals.length,
                    dayNumber: index + 1,
                    enabled: widget.enabled,
                    canRemove: day.meals.length > 1,
                    onMove: (delta) => _move(day.meals, mealIndex, delta),
                    onRemove: () => _removeMeal(day, mealIndex),
                    onAddFood: () => _addFood(meal),
                    onEditFood: (index) => _changeAmount(meal, index),
                    onMoveFood: (index, delta) =>
                        _move(meal.foods, index, delta),
                    onRemoveFood: (index) =>
                        setState(() => meal.foods.removeAt(index)),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed:
                        widget.enabled &&
                            day.meals.length < DietPlanDaysEditor.maxMealsPerDay
                        ? () => _addMeal(day)
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Add meal'),
                  ),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed:
                widget.enabled && _days.length < DietPlanDaysEditor.maxDays
                ? _addDay
                : null,
            icon: const Icon(Icons.add),
            label: const Text('Add day'),
          ),
        ),
      ],
    );
  }
}

class _MealFields extends StatelessWidget {
  const _MealFields({
    required this.meal,
    required this.number,
    required this.mealCount,
    required this.dayNumber,
    required this.enabled,
    required this.canRemove,
    required this.onMove,
    required this.onRemove,
    required this.onAddFood,
    required this.onEditFood,
    required this.onMoveFood,
    required this.onRemoveFood,
  });

  final _MealDraft meal;
  final int number;
  final int mealCount;
  final int dayNumber;
  final bool enabled;
  final bool canRemove;
  final ValueChanged<int> onMove;
  final VoidCallback onRemove;
  final VoidCallback onAddFood;
  final ValueChanged<int> onEditFood;
  final void Function(int index, int delta) onMoveFood;
  final ValueChanged<int> onRemoveFood;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: meal.title,
                enabled: enabled,
                maxLength: DietPlanMeal.maxTitleLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Meal name',
                  hintText: 'e.g. Breakfast',
                  counterText: '',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a meal name.'
                    : null,
              ),
            ),
            DietPlanReorderButton(
              tooltip: 'Move meal $number in day $dayNumber up',
              icon: Icons.arrow_upward,
              onPressed: enabled && number > 1 ? () => onMove(-1) : null,
            ),
            DietPlanReorderButton(
              tooltip: 'Move meal $number in day $dayNumber down',
              icon: Icons.arrow_downward,
              onPressed: enabled && number < mealCount ? () => onMove(1) : null,
            ),
            IconButton(
              tooltip: 'Remove meal $number',
              onPressed: enabled && canRemove ? onRemove : null,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        TextFormField(
          controller: meal.note,
          enabled: enabled,
          maxLength: DietPlanMeal.maxNoteLength,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Meal note (optional)',
            counterText: '',
          ),
        ),
        if (meal.foods.isNotEmpty)
          DietPlanPortions(
            foods: meal.foods,
            enabled: enabled,
            showHeader: false,
            onEdit: onEditFood,
            onMove: onMoveFood,
            onRemove: onRemoveFood,
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: enabled ? onAddFood : null,
            icon: const Icon(Icons.add),
            label: const Text('Add food'),
          ),
        ),
      ],
    );
  }
}

class _DayDraft {
  _DayDraft(this.meals);

  _DayDraft.empty() : meals = [_MealDraft.empty()];

  factory _DayDraft.fromDay(DietPlanDay day) =>
      _DayDraft(day.meals.map(_MealDraft.fromMeal).toList());

  final List<_MealDraft> meals;

  DietPlanDay toDay() =>
      DietPlanDay(meals: List.unmodifiable(meals.map((meal) => meal.toMeal())));

  void dispose() {
    for (final meal in meals) {
      meal.dispose();
    }
  }
}

class _MealDraft {
  _MealDraft({required this.title, required this.note, required this.foods});

  _MealDraft.empty()
    : title = TextEditingController(),
      note = TextEditingController(),
      foods = [];

  factory _MealDraft.fromMeal(DietPlanMeal meal) => _MealDraft(
    title: TextEditingController(text: meal.title),
    note: TextEditingController(text: meal.note ?? ''),
    foods: meal.foods.toList(),
  );

  final TextEditingController title;
  final TextEditingController note;
  final List<DietPlanFood> foods;

  DietPlanMeal toMeal() {
    final text = note.text.trim();
    return DietPlanMeal(
      title: title.text.trim(),
      note: text.isEmpty ? null : text,
      foods: List.unmodifiable(foods),
    );
  }

  void dispose() {
    title.dispose();
    note.dispose();
  }
}
