import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/shared/nepal_time.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart'
    show dietMealTime;
import 'diet_plan_nutrition_summary.dart';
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

  @override
  State<DietPlanDaysEditor> createState() => DietPlanDaysEditorState();
}

class DietPlanDaysEditorState extends State<DietPlanDaysEditor> {
  static const _maxDays = 60;
  static const _maxMealsPerDay = 20;
  static const _maxFoodsPerMeal = 50;
  late final List<_DayDraft> _days;
  int _dayIndex = 0;
  int _mealIndex = 0;
  _DayDraft get _day => _days[_dayIndex];
  _MealDraft get _meal => _day.meals[_mealIndex];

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

  String? validate() {
    for (final (dayIndex, day) in _days.indexed) {
      final mealIndex = day.meals.indexWhere(
        (meal) => meal.title.text.trim().isEmpty,
      );
      if (mealIndex == -1) continue;
      setState(() {
        _dayIndex = dayIndex;
        _mealIndex = mealIndex;
      });
      return 'Enter a name for meal ${mealIndex + 1} on day ${dayIndex + 1}.';
    }
    return null;
  }

  Future<void> _pickMealTime(_MealDraft meal) async {
    final selected = await showTimePicker(
      context: context,
      initialTime:
          dietMealTime(meal.time ?? '') ??
          TimeOfDay.fromDateTime(nepalWallClock(DateTime.now())),
      helpText: 'Meal time (Nepal time)',
    );
    if (selected == null || !mounted) return;
    final hour = selected.hour.toString().padLeft(2, '0');
    final minute = selected.minute.toString().padLeft(2, '0');
    setState(() => meal.time = '$hour:$minute');
  }

  Future<DietPlanFood?> _pickFood({DietPlanFood? replacing}) =>
      showDialog<DietPlanFood>(
        context: context,
        builder: (_) => FoodCataloguePicker(
          savedFoods: {
            for (final meal in _days.expand((day) => day.meals))
              for (final food in meal.foods) food.foodId: food,
          },
          replacing: replacing,
          allowScheduling: false,
        ),
      );

  Future<void> _editPortion(_MealDraft meal, [int? index]) async {
    final food = index == null
        ? await _pickFood()
        : await showFoodAmountDialog(
            context,
            meal.foods[index],
            allowScheduling: false,
            pickReplacement: (_) => _pickFood(replacing: meal.foods[index]),
          );
    if (food == null || !mounted) return;
    setState(() {
      if (index == null) {
        meal.foods.add(food);
      } else {
        meal.foods[index] = food;
      }
      if (!food.refreshNutrition) return;
      for (final draft in _days.expand((day) => day.meals)) {
        for (final (row, portion) in draft.foods.indexed) {
          if (portion.foodId != food.foodId || portion.refreshNutrition) {
            continue;
          }
          draft.foods[row] = DietPlanFood(
            foodId: portion.foodId,
            name: food.name,
            unit: food.unit,
            amount: portion.amount,
            amountText: portion.amountText,
            nutrition: food.nutrition,
            refreshNutrition: true,
          );
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    final meal = _meal;
    final enabled = widget.enabled;
    final dailyFoods = day.meals.expand((meal) => meal.foods);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _selector(
          label: 'Plan day',
          index: _dayIndex,
          options: [for (var i = 0; i < _days.length; i++) 'Day ${i + 1}'],
          onSelect: (index) => setState(() {
            _dayIndex = index;
            _mealIndex = 0;
          }),
          onAdd: _days.length < _maxDays
              ? () => setState(() {
                  _days.add(_DayDraft.empty());
                  _dayIndex = _days.length - 1;
                  _mealIndex = 0;
                })
              : null,
          addLabel: 'Add day',
          item: 'day ${_dayIndex + 1}',
          onMove: (offset) => setState(() {
            _days.insert(_dayIndex + offset, _days.removeAt(_dayIndex));
            _dayIndex += offset;
          }),
          onRemove: () => setState(() {
            _days.removeAt(_dayIndex).dispose();
            _dayIndex = math.min(_dayIndex, _days.length - 1);
            _mealIndex = 0;
          }),
        ),
        _selector(
          label: 'Meal',
          index: _mealIndex,
          options: [
            for (final (index, meal) in day.meals.indexed)
              meal.title.text.trim().isEmpty
                  ? 'Meal ${index + 1}'
                  : meal.title.text.trim(),
          ],
          onSelect: (index) => setState(() => _mealIndex = index),
          onAdd: day.meals.length < _maxMealsPerDay
              ? () => setState(() {
                  day.meals.add(_MealDraft.empty());
                  _mealIndex = day.meals.length - 1;
                })
              : null,
          addLabel: 'Add meal',
          item: 'meal ${_mealIndex + 1} in day ${_dayIndex + 1}',
          onMove: (offset) => setState(() {
            day.meals.insert(
              _mealIndex + offset,
              day.meals.removeAt(_mealIndex),
            );
            _mealIndex += offset;
          }),
          onRemove: () => setState(() {
            day.meals.removeAt(_mealIndex).dispose();
            _mealIndex = math.min(_mealIndex, day.meals.length - 1);
          }),
        ),
        if (dailyFoods.isNotEmpty)
          DietPlanNutritionSummary(
            title: 'Daily nutrition',
            total: NutritionTotal.fromFoods(dailyFoods),
            isDaily: true,
            announceChanges: true,
          ),
        TextFormField(
          key: ObjectKey(meal.title),
          controller: meal.title,
          enabled: enabled,
          maxLength: DietPlanMeal.maxTitleLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Meal name',
            hintText: 'e.g. Breakfast',
            counterText: '',
          ),
          onChanged: (_) => setState(() {}),
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: enabled ? () => _pickMealTime(meal) : null,
              icon: const Icon(Icons.schedule_rounded),
              label: Text(switch (dietMealTime(meal.time ?? '')
                  ?.format(context)) {
                final time? => 'Meal time: $time (NPT)',
                null => 'Set optional meal time (NPT)',
              }),
            ),
            if (meal.time != null && enabled)
              IconButton(
                tooltip: 'Remove meal time',
                onPressed: () => setState(() => meal.time = null),
                icon: const Icon(Icons.close_rounded),
              ),
          ],
        ),
        TextFormField(
          key: ObjectKey(meal.note),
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
        if (meal.foods.isNotEmpty) ...[
          DietPlanNutritionSummary(
            title: 'Meal nutrition',
            total: NutritionTotal.fromFoods(meal.foods),
          ),
          DietPlanPortions(
            foods: meal.foods,
            enabled: enabled,
            showHeader: false,
            onEdit: (index) => _editPortion(meal, index),
            onMove: (index, delta) => setState(
              () =>
                  meal.foods.insert(index + delta, meal.foods.removeAt(index)),
            ),
            onRemove: (index) => setState(() => meal.foods.removeAt(index)),
          ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: enabled && meal.foods.length < _maxFoodsPerMeal
                ? () => _editPortion(meal)
                : null,
            icon: const Icon(Icons.add),
            label: const Text('Add food'),
          ),
        ),
      ],
    );
  }

  Widget _selector({
    required String label,
    required int index,
    required List<String> options,
    required ValueChanged<int> onSelect,
    required VoidCallback? onAdd,
    required String addLabel,
    required String item,
    required ValueChanged<int> onMove,
    required VoidCallback onRemove,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      InputDecorator(
        decoration: InputDecoration(labelText: label, enabled: widget.enabled),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            key: ValueKey(label),
            isExpanded: true,
            isDense: true,
            value: index,
            items: [
              for (final (i, option) in options.indexed)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    option,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: widget.enabled ? (value) => onSelect(value!) : null,
          ),
        ),
      ),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: widget.enabled ? onAdd : null,
            icon: const Icon(Icons.add),
            label: Text(addLabel),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DietPlanReorderButton(
                tooltip: 'Move $item up',
                icon: Icons.arrow_upward,
                onPressed: widget.enabled && index > 0
                    ? () => onMove(-1)
                    : null,
              ),
              DietPlanReorderButton(
                tooltip: 'Move $item down',
                icon: Icons.arrow_downward,
                onPressed: widget.enabled && index < options.length - 1
                    ? () => onMove(1)
                    : null,
              ),
              IconButton(
                tooltip: 'Remove $item',
                onPressed: widget.enabled && options.length > 1
                    ? onRemove
                    : null,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class _DayDraft {
  _DayDraft(this.meals);

  _DayDraft.empty() : meals = [_MealDraft.empty()];

  factory _DayDraft.fromDay(DietPlanDay day) => day.meals.isEmpty
      ? _DayDraft.empty()
      : _DayDraft([
          for (final (index, meal) in day.meals.indexed)
            _MealDraft.fromMeal(meal, index),
        ]);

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
  _MealDraft({
    required this.reminderId,
    required this.title,
    required this.note,
    required this.foods,
    this.time,
  });

  _MealDraft.empty()
    : reminderId =
          'meal-${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 31)}',
      title = TextEditingController(),
      note = TextEditingController(),
      foods = [];

  factory _MealDraft.fromMeal(DietPlanMeal meal, int index) => _MealDraft(
    reminderId: meal.reminderId ?? 'meal-$index',
    title: TextEditingController(text: meal.title),
    note: TextEditingController(text: meal.note ?? ''),
    foods: meal.foods.toList(),
    time: meal.time,
  );

  final TextEditingController title;
  final String reminderId;
  final TextEditingController note;
  final List<DietPlanFood> foods;
  String? time;

  DietPlanMeal toMeal() {
    final text = note.text.trim();
    return DietPlanMeal(
      title: title.text.trim(),
      reminderId: reminderId,
      note: text.isEmpty ? null : text,
      time: time,
      foods: List.unmodifiable(foods),
    );
  }

  void dispose() {
    title.dispose();
    note.dispose();
  }
}
