import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/shared/nepal_time.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart'
    show dietMealTime;
import 'diet_plan_nutrition_summary.dart';
import 'copy_plan_day_dialog.dart';
import 'diet_plan_portions.dart';
import 'food_catalogue_picker.dart';
import 'plan_day_controls.dart';

/// A status line under the day-wise editor's saved-meal actions.
typedef PlanMealFeedback = ({String message, bool error});

/// A confirmed exchange-list swap: the food at [index] in the selected meal
/// becomes [food].
typedef PlanFoodSwap = ({int index, DietPlanFood food});

/// What one-step Undo puts back, while the plan is unchanged since the swap.
typedef _SwapUndo = ({
  _MealDraft meal,
  int index,
  DietPlanFood original,
  DietPlanFood replacement,
  String content,
});

/// Editable day-wise plan content: ordered days, free-text meals and portions.
///
/// The parent form reads [DietPlanDaysEditorState.days] when it saves, so meal
/// names typed into the form are included even when no rebuild has happened.
class DietPlanDaysEditor extends StatefulWidget {
  const DietPlanDaysEditor({
    required this.initialDays,
    this.enabled = true,
    this.onInsertSavedMeal,
    this.onSaveMealToLibrary,
    this.onSwapFood,
    this.conflictsFor,
    super.key,
  });

  final List<DietPlanDay> initialDays;
  final bool enabled;

  /// Chooses a saved meal (US21) and returns a copy to add to the selected
  /// day, given the foods the plan already holds. Null hides the action.
  final Future<DietPlanMeal?> Function(Map<String, DietPlanFood> planFoods)?
  onInsertSavedMeal;

  /// Saves the selected meal's content to the dietitian's meal library.
  /// Null hides the action.
  final Future<PlanMealFeedback?> Function(DietPlanMeal meal)?
  onSaveMealToLibrary;

  /// Lets the dietitian replace one food in the selected meal with an
  /// alternative from an exchange list, after reviewing and confirming it
  /// (US21). Null hides the action.
  final Future<PlanFoodSwap?> Function(
    DietPlanMeal meal,
    String mealLabel,
    Map<String, DietPlanFood> planFoods,
  )?
  onSwapFood;

  /// Resolves the client's allergy and dietary restriction conflicts for a
  /// food in this plan. Null disables inline conflict warnings.
  final Map<String, String> Function(DietPlanFood food)? conflictsFor;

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
  bool _libraryBusy = false;
  PlanMealFeedback? _libraryFeedback;
  _SwapUndo? _swapUndo;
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

  DietPlanPortionWarning? _warningFor(int index) {
    final food = _meal.foods[index];
    final conflicts = widget.conflictsFor?.call(food) ?? const {};
    if (conflicts.isEmpty) return null;
    final pending = {
      for (final entry in conflicts.entries)
        if ((food.acknowledgements[entry.key] ?? '').trim().isEmpty)
          entry.key: entry.value,
    };
    final title = _meal.title.text.trim();
    final mealLabel = title.isEmpty ? 'Meal ${_mealIndex + 1}' : title;
    final scope = 'Day ${_dayIndex + 1}, $mealLabel: ';
    final shown = pending.isEmpty ? conflicts : pending;
    return DietPlanPortionWarning(
      messages: [
        for (final label in shown.values) '$scope${food.name} - $label',
      ],
      acknowledged: pending.isEmpty,
      onAcknowledge: pending.isEmpty
          ? null
          : () => _acknowledgeFood(index, pending),
    );
  }

  Future<void> _acknowledgeFood(int index, Map<String, String> pending) async {
    final meal = _meal;
    if (index >= meal.foods.length) return;
    final food = meal.foods[index];
    final reason = await showDietPlanAcknowledgementDialog(
      context,
      foodName: food.name,
      messages: [for (final label in pending.values) '${food.name} - $label'],
    );
    if (reason == null || !mounted) return;
    setState(() {
      final updated = {...food.acknowledgements};
      for (final key in pending.keys) {
        updated[key] = reason;
      }
      meal.foods[index] = food.withAcknowledgements(updated);
    });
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

  void _selectDay(int index) => setState(() {
    _dayIndex = index;
    _mealIndex = 0;
  });

  Future<void> _addDays() async {
    final count = await showAddPlanDays(context, _maxDays - _days.length);
    if (count == null || !mounted) return;
    final firstAdded = _days.length;
    setState(() {
      _days.addAll(List.generate(count, (_) => _DayDraft.empty()));
      _dayIndex = firstAdded;
      _mealIndex = 0;
    });
  }

  Future<void> _copyDay() async {
    final source = _day;
    final destinations = await showCopyPlanDay(
      context,
      sourceIndex: _dayIndex,
      occupiedDays: [
        for (final day in _days) day.meals.any((meal) => !meal.isBlank),
      ],
    );
    if (destinations == null || !mounted) return;
    final meals = source.meals
        .where((meal) => !meal.isBlank)
        .map((meal) => meal.toMeal())
        .toList();
    setState(() {
      for (final destination in destinations) {
        _days[destination].dispose();
        _days[destination] = _DayDraft([
          for (final meal in meals) _MealDraft.fromMeal(meal),
        ]);
      }
    });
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
            allergenTags: food.allergenTags.isNotEmpty
                ? food.allergenTags
                : portion.allergenTags,
            acknowledgements: portion.acknowledgements,
          );
        }
      }
    });
  }

  Future<void> _insertSavedMeal() async {
    setState(() {
      _libraryBusy = true;
      _libraryFeedback = null;
    });
    final meal = await widget.onInsertSavedMeal!({
      for (final draft in _days.expand((day) => day.meals))
        for (final food in draft.foods) food.foodId: food,
    });
    if (!mounted) return;
    setState(() {
      _libraryBusy = false;
      if (meal == null) return;
      final day = _day;
      final copy = _MealDraft.fromMeal(meal);
      if (_meal.isBlank) {
        day.meals[_mealIndex].dispose();
        day.meals[_mealIndex] = copy;
      } else {
        day.meals.insert(++_mealIndex, copy);
      }
      _libraryFeedback = (
        message: 'Inserted “${meal.title}” into day ${_dayIndex + 1}.',
        error: false,
      );
    });
  }

  /// The plan content as it would be saved, to tell whether anything changed
  /// since a swap.
  String _content() => jsonEncode([for (final day in days) day.toJson()]);

  bool get _canUndoSwap {
    final undo = _swapUndo;
    if (undo == null) return false;
    final foods = undo.meal.foods;
    return undo.index < foods.length &&
        identical(foods[undo.index], undo.replacement) &&
        _content() == undo.content;
  }

  Future<void> _swapFood() async {
    final meal = _meal;
    final title = meal.title.text.trim();
    final mealLabel =
        '${title.isEmpty ? 'Meal ${_mealIndex + 1}' : title}, '
        'day ${_dayIndex + 1}';
    setState(() {
      _libraryBusy = true;
      _libraryFeedback = null;
      _swapUndo = null;
    });
    final swap = await widget.onSwapFood!(meal.toMeal(), mealLabel, {
      for (final draft in _days.expand((day) => day.meals))
        for (final food in draft.foods) food.foodId: food,
    });
    if (!mounted) return;
    setState(() {
      _libraryBusy = false;
      // Applied only after the dietitian confirmed the swap.
      if (swap == null || swap.index >= meal.foods.length) return;
      final original = meal.foods[swap.index];
      meal.foods[swap.index] = swap.food;
      _libraryFeedback = (
        message:
            'Replaced ${original.name} with ${swap.food.name} in $mealLabel.',
        error: false,
      );
      _swapUndo = (
        meal: meal,
        index: swap.index,
        original: original,
        replacement: swap.food,
        content: _content(),
      );
    });
  }

  void _undoSwap() {
    final undo = _swapUndo;
    if (undo == null) return;
    if (!_canUndoSwap) {
      // Text edits do not rebuild the editor, so the button can outlive a
      // change; Undo then refuses rather than overwrite newer work.
      setState(() {
        _swapUndo = null;
        _libraryFeedback = (
          message: 'The plan changed after the swap, so it cannot be undone.',
          error: true,
        );
      });
      return;
    }
    setState(() {
      undo.meal.foods[undo.index] = undo.original;
      _swapUndo = null;
      _libraryFeedback = (
        message: 'Swap undone. ${undo.original.name} is back.',
        error: false,
      );
    });
  }

  Future<void> _saveMealToLibrary() async {
    setState(() {
      _libraryBusy = true;
      _libraryFeedback = null;
    });
    final feedback = await widget.onSaveMealToLibrary!(_meal.toMeal());
    if (!mounted) return;
    setState(() {
      _libraryBusy = false;
      _libraryFeedback = feedback;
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
          useDayPicker: true,
          index: _dayIndex,
          options: [for (var i = 0; i < _days.length; i++) 'Day ${i + 1}'],
          onSelect: _selectDay,
          onAdd: _days.length < _maxDays ? _addDays : null,
          addLabel: 'Add days',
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
        if (_days.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ListenableBuilder(
              listenable: Listenable.merge([meal.title, meal.note]),
              builder: (context, child) => TextButton.icon(
                onPressed: enabled && day.meals.any((meal) => !meal.isBlank)
                    ? _copyDay
                    : null,
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copy day'),
              ),
            ),
          ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: meal.title,
          builder: (context, _, child) => _selector(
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
        ),
        if (widget.onInsertSavedMeal != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('plan_insert_saved_meal'),
              onPressed:
                  enabled &&
                      !_libraryBusy &&
                      (meal.isBlank || day.meals.length < _maxMealsPerDay)
                  ? _insertSavedMeal
                  : null,
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('Insert saved meal'),
            ),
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
            warningFor: widget.conflictsFor == null ? null : _warningFor,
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
        if (widget.onSwapFood != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('plan_exchange_swap'),
              onPressed: enabled && !_libraryBusy && meal.foods.isNotEmpty
                  ? _swapFood
                  : null,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Swap a food from an exchange list'),
            ),
          ),
        if (widget.onSaveMealToLibrary != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('plan_save_meal_to_library'),
              onPressed:
                  enabled &&
                      !_libraryBusy &&
                      meal.title.text.trim().isNotEmpty &&
                      meal.foods.isNotEmpty
                  ? _saveMealToLibrary
                  : null,
              icon: const Icon(Icons.bookmark_add_outlined),
              label: const Text('Save meal to library'),
            ),
          ),
        if (_libraryFeedback case final feedback?)
          Semantics(
            liveRegion: true,
            child: Text(
              feedback.message,
              key: const Key('plan_library_feedback'),
              style: feedback.error
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        if (_canUndoSwap)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('plan_exchange_undo'),
              onPressed: enabled ? _undoSwap : null,
              icon: const Icon(Icons.undo),
              label: const Text('Undo swap'),
            ),
          ),
      ],
    );
  }

  Widget _selector({
    required String label,
    bool useDayPicker = false,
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
      if (useDayPicker)
        OutlinedButton.icon(
          key: ValueKey(label),
          icon: const Icon(Icons.unfold_more_rounded),
          label: Text('Plan day · ${options[index]}'),
          onPressed: widget.enabled
              ? () async {
                  final selected = await showPlanDayPicker(
                    context,
                    dayCount: options.length,
                    selectedIndex: index,
                  );
                  if (selected != null && mounted) onSelect(selected);
                }
              : null,
        )
      else
        InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            enabled: widget.enabled,
          ),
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
          if (useDayPicker)
            IconButton(
              tooltip: addLabel,
              onPressed: widget.enabled ? onAdd : null,
              icon: const Icon(Icons.add),
            )
          else
            TextButton.icon(
              onPressed: widget.enabled ? onAdd : null,
              icon: const Icon(Icons.add),
              label: Text(addLabel),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!useDayPicker)
                IconButton(
                  tooltip: 'Previous ${label.toLowerCase()}',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: widget.enabled && index > 0
                      ? () => onSelect(index - 1)
                      : null,
                ),
              if (!useDayPicker)
                IconButton(
                  tooltip: 'Next ${label.toLowerCase()}',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: widget.enabled && index < options.length - 1
                      ? () => onSelect(index + 1)
                      : null,
                ),
              PopupMenuButton<int>(
                tooltip: 'Reorder $item',
                icon: const Icon(Icons.swap_vert),
                enabled: widget.enabled && options.length > 1,
                onSelected: onMove,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: -1,
                    enabled: index > 0,
                    child: const Text('Move up'),
                  ),
                  PopupMenuItem(
                    value: 1,
                    enabled: index < options.length - 1,
                    child: const Text('Move down'),
                  ),
                ],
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
            _MealDraft.fromMeal(
              meal,
              reminderId: meal.reminderId ?? 'meal-$index',
            ),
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
    : reminderId = _newReminderId(),
      title = TextEditingController(),
      note = TextEditingController(),
      foods = [];

  factory _MealDraft.fromMeal(DietPlanMeal meal, {String? reminderId}) =>
      _MealDraft(
        reminderId: reminderId ?? _newReminderId(),
        title: TextEditingController(text: meal.title),
        note: TextEditingController(text: meal.note ?? ''),
        foods: meal.foods.toList(),
        time: meal.time,
      );

  static String _newReminderId() =>
      'meal-${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 31)}';

  final TextEditingController title;
  final String reminderId;
  final TextEditingController note;
  final List<DietPlanFood> foods;
  String? time;

  bool get isBlank =>
      title.text.trim().isEmpty &&
      note.text.trim().isEmpty &&
      foods.isEmpty &&
      time == null;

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
