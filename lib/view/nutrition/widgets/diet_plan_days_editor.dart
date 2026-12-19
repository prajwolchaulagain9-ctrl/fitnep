import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

import '../../../model/nutrition/day_plan_food_checks.dart';
import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/plan_food_reasons.dart';
import '../../../model/shared/nepal_time.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart'
    show dietMealTime;
import 'diet_plan_nutrition_summary.dart';
import 'copy_plan_day_dialog.dart';
import 'diet_plan_portions.dart';
import 'food_catalogue_picker.dart';
import 'manual_food_dialog.dart';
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
    this.conflictsConfirmed,
    this.planTools = false,
    this.newDayMealTitles = const [],
    this.onDayCountChanged,
    this.allowManualFoods = false,
    this.foodChecks,
    super.key,
  });

  final List<DietPlanDay> initialDays;
  final bool enabled;

  /// The Diet Plan Builder layout: the whole day's schedule on one screen,
  /// each meal with its own Add food and actions, a Review day step, meal
  /// categories when adding a meal, Duplicate day, Copy meals to other days,
  /// Replace meal and preparation notes. Off: the earlier one-meal-at-a-time
  /// editor.
  final bool planTools;

  /// Offers "Add Food Manually" beside the catalogue (client plans only;
  /// shared templates stay catalogue-only).
  final bool allowManualFoods;

  /// On-screen allergy and dietary restriction warnings from the client's
  /// intake. They never replace the server's checks.
  final DayPlanFoodChecks? foodChecks;

  /// Meal names every new day starts with. Empty: one unnamed meal.
  final List<String> newDayMealTitles;

  /// Called after days are added, duplicated or removed.
  final ValueChanged<int>? onDayCountChanged;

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

  /// Whether [conflictsFor] is final for a food: the client's intake and the
  /// food's allergen tags are known. Until then a missing conflict may only be
  /// unknown, so no written reason is removed. Null: always confirmed.
  final bool Function(DietPlanFood food)? conflictsConfirmed;

  @override
  State<DietPlanDaysEditor> createState() => DietPlanDaysEditorState();
}

class DietPlanDaysEditorState extends State<DietPlanDaysEditor> {
  static const maxDays = 60;
  static const _maxDays = maxDays;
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
    _shareAcknowledgements();
  }

  /// The client's intake and the catalogue load after this editor opens, so
  /// the conflicts can change with a new widget. Nothing changes when every
  /// use already holds exactly its current reasons.
  @override
  void didUpdateWidget(DietPlanDaysEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _shareAcknowledgements();
  }

  @override
  void dispose() {
    for (final day in _days) {
      day.dispose();
    }
    super.dispose();
  }

  List<DietPlanDay> get days => [for (final day in _days) day.toDay()];

  int get dayCount => _days.length;

  /// Whether the day at [index] holds any food, note or meal time.
  bool dayHasContent(int index) => _days[index].meals.any(
    (meal) =>
        meal.foods.isNotEmpty ||
        meal.note.text.trim().isNotEmpty ||
        meal.time != null,
  );

  _DayDraft _newDay() => widget.newDayMealTitles.isEmpty
      ? _DayDraft.empty()
      : _DayDraft([
          for (final title in widget.newDayMealTitles) _MealDraft.named(title),
        ]);

  /// Adds empty days at the end, or removes days from the end, so the plan
  /// has [count] days (1 to [maxDays]).
  void setDayCount(int count) {
    final target = count.clamp(1, _maxDays);
    if (target == _days.length) return;
    setState(() {
      while (_days.length < target) {
        _days.add(_newDay());
      }
      while (_days.length > target) {
        _days.removeLast().dispose();
      }
      if (_dayIndex >= _days.length) {
        _dayIndex = _days.length - 1;
        _mealIndex = 0;
      }
    });
    widget.onDayCountChanged?.call(_days.length);
  }

  void _countChanged() => widget.onDayCountChanged?.call(_days.length);

  Future<void> _addMeal() async {
    final day = _day;
    if (!widget.planTools) {
      setState(() {
        day.meals.add(_MealDraft.empty());
        _mealIndex = day.meals.length - 1;
      });
      return;
    }
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _MealCategoryDialog(),
    );
    if (title == null || !mounted || day.meals.length >= _maxMealsPerDay) {
      return;
    }
    setState(() {
      day.meals.add(
        title.isEmpty ? _MealDraft.empty() : _MealDraft.named(title),
      );
      _mealIndex = day.meals.length - 1;
    });
  }

  void _duplicateDay() {
    if (_days.length >= _maxDays) return;
    final source = _day.toDay();
    setState(() {
      _days.insert(
        _dayIndex + 1,
        _DayDraft([for (final meal in source.meals) _MealDraft.fromMeal(meal)]),
      );
      _shareAcknowledgements();
      _libraryFeedback = (
        message: 'Day ${_dayIndex + 1} duplicated as day ${_dayIndex + 2}.',
        error: false,
      );
      _dayIndex++;
      _mealIndex = 0;
    });
    _countChanged();
  }

  Future<void> _copyMeals() async {
    final source = _day.toDay();
    final choice = await showDialog<_MealCopy>(
      context: context,
      builder: (_) => _CopyMealsDialog(
        dayNumber: _dayIndex + 1,
        meals: source.meals,
        dayCount: _days.length,
      ),
    );
    if (choice == null || !mounted) return;
    final meals = [for (final index in choice.meals) source.meals[index]];
    var skipped = 0;
    setState(() {
      for (final number in choice.days) {
        final day = _days[number - 1];
        if (choice.replace) {
          for (final meal in day.meals) {
            meal.dispose();
          }
          day.meals
            ..clear()
            ..addAll([for (final meal in meals) _MealDraft.fromMeal(meal)]);
          continue;
        }
        for (final meal in meals) {
          // Fill an empty meal with the same name before adding a new one.
          final slot = day.meals.indexWhere(
            (draft) =>
                draft.foods.isEmpty &&
                draft.note.text.trim().isEmpty &&
                (draft.title.text.trim().isEmpty ||
                    draft.title.text.trim().toLowerCase() ==
                        meal.title.toLowerCase()),
          );
          if (slot != -1) {
            final previous = day.meals[slot];
            day.meals[slot] = _MealDraft.fromMeal(
              meal,
              reminderId: previous.reminderId,
            );
            previous.dispose();
          } else if (day.meals.length < _maxMealsPerDay) {
            day.meals.add(_MealDraft.fromMeal(meal));
          } else {
            skipped++;
          }
        }
      }
      _shareAcknowledgements();
      final count = choice.days.length;
      _libraryFeedback = (
        message:
            'Copied ${meals.length == 1 ? '1 meal' : '${meals.length} meals'} '
            'to ${count == 1 ? '1 day' : '$count days'}.'
            '${skipped == 0 ? '' : ' $skipped could not be added: a day can have up to $_maxMealsPerDay meals.'}',
        error: skipped > 0,
      );
    });
  }

  Future<void> _replaceMeal() async {
    final current = _meal;
    final others = <({String label, DietPlanMeal meal})>[
      for (final (dayIndex, day) in _days.indexed)
        for (final (mealIndex, meal) in day.meals.indexed)
          if (!identical(meal, current) && !meal.isBlank)
            (
              label:
                  'Day ${dayIndex + 1} · '
                  '${meal.title.text.trim().isEmpty ? 'Meal ${mealIndex + 1}' : meal.title.text.trim()}',
              meal: meal.toMeal(),
            ),
    ];
    final source = await showDialog<_ReplaceSource>(
      context: context,
      builder: (_) => _ReplaceMealDialog(
        savedMeals: widget.onInsertSavedMeal != null,
        planMeals: others,
      ),
    );
    if (source == null || !mounted) return;
    DietPlanMeal? replacement = source.meal;
    if (source.savedMeal) {
      setState(() {
        _libraryBusy = true;
        _libraryFeedback = null;
      });
      replacement = await widget.onInsertSavedMeal!({
        for (final draft in _days.expand((day) => day.meals))
          for (final food in draft.foods) food.foodId: food,
      });
      if (!mounted) return;
      setState(() => _libraryBusy = false);
    }
    if (replacement == null) return;
    final meal = replacement;
    final day = _day;
    final index = day.meals.indexOf(current);
    if (index == -1) return;
    setState(() {
      day.meals[index] = _MealDraft.fromMeal(
        meal,
        reminderId: current.reminderId,
      );
      current.dispose();
      _shareAcknowledgements();
      _swapUndo = null;
      _libraryFeedback = (
        message:
            'Replaced meal ${index + 1} on day ${_dayIndex + 1} with “${meal.title}”.',
        error: false,
      );
    });
  }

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

  DietPlanPortionWarning? _warningFor(int index) =>
      _warningForFood(_meal, _mealIndex, index);

  DietPlanPortionWarning? _warningForFood(
    _MealDraft meal,
    int mealIndex,
    int index,
  ) {
    final food = meal.foods[index];
    final conflicts = widget.conflictsFor?.call(food) ?? const {};
    if (conflicts.isEmpty) return null;
    final pending = {
      for (final entry in conflicts.entries)
        if ((food.acknowledgements[entry.key] ?? '').trim().isEmpty)
          entry.key: entry.value,
    };
    final title = meal.title.text.trim();
    final mealLabel = title.isEmpty ? 'Meal ${mealIndex + 1}' : title;
    final scope = 'Day ${_dayIndex + 1}, $mealLabel: ';
    final shown = pending.isEmpty ? conflicts : pending;
    return DietPlanPortionWarning(
      messages: [
        for (final label in shown.values) '$scope${food.name} - $label',
      ],
      acknowledged: pending.isEmpty,
      onAcknowledge: pending.isEmpty
          ? null
          : () => _acknowledgeFood(meal, index, pending),
    );
  }

  PlanFoodReasons get _reasons => PlanFoodReasons(
    conflictsFor: widget.conflictsFor,
    confirmed: (food) => widget.conflictsConfirmed?.call(food) ?? true,
  );

  /// Updates every food's written reasons by the rules in [PlanFoodReasons].
  /// Runs after every change to the foods or their conflicts, never while
  /// building.
  void _shareAcknowledgements() {
    final rows = [
      for (final meal in _days.expand((day) => day.meals))
        for (final (row, food) in meal.foods.indexed)
          (meal: meal, row: row, food: food),
    ];
    final shared = _reasons.share([for (final row in rows) row.food]);
    for (final (index, (:meal, :row, :food)) in rows.indexed) {
      final updated = shared[index];
      if (identical(updated, food)) continue;
      meal.foods[row] = updated;
      // Sharing is not a change to the plan, so a swap can still be undone.
      if (_swapUndo case final undo? when identical(undo.replacement, food)) {
        _swapUndo = (
          meal: undo.meal,
          index: undo.index,
          original: undo.original,
          replacement: updated,
          content: undo.content,
        );
      }
    }
  }

  Future<void> _acknowledgeFood(
    _MealDraft meal,
    int index,
    Map<String, String> pending,
  ) async {
    if (index >= meal.foods.length) return;
    final food = meal.foods[index];
    final uses = _reasons.uses(food, pending, [
      for (final other in _days.expand((day) => day.meals))
        for (final (row, use) in other.foods.indexed)
          if (row != index || !identical(other, meal)) use,
    ]);
    final reason = await showDietPlanAcknowledgementDialog(
      context,
      foodName: food.name,
      messages: [for (final label in pending.values) '${food.name} - $label'],
      uses: uses.covered,
      unconfirmedUses: uses.unconfirmed,
    );
    if (reason == null || !mounted) return;
    setState(() {
      // The checks may have finished while the dialog was open.
      final current = meal.foods[index];
      meal.foods[index] = current.withAcknowledgements({
        ...current.acknowledgements,
        for (final key in pending.keys) key: reason,
      });
      _shareAcknowledgements();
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
      _days.addAll(List.generate(count, (_) => _newDay()));
      _dayIndex = firstAdded;
      _mealIndex = 0;
    });
    _countChanged();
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
      _shareAcknowledgements();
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
          allowPreparation: widget.planTools,
        ),
      );

  String _mealLabel(_MealDraft meal) {
    final title = meal.title.text.trim();
    return title.isEmpty ? 'Meal ${_day.meals.indexOf(meal) + 1}' : title;
  }

  Future<DietPlanFood?> _addFood(_MealDraft meal) async {
    if (!widget.allowManualFoods) return _pickFood();
    final source = await chooseAddFoodSource(
      context,
      mealLabel: _mealLabel(meal),
    );
    if (source == null || !mounted) return null;
    return switch (source) {
      AddFoodSource.catalogue => _pickFood(),
      AddFoodSource.manual => showManualFoodDialog(context),
    };
  }

  Future<void> _editPortion(_MealDraft meal, [int? index]) async {
    final food = index == null
        ? await _addFood(meal)
        : meal.foods[index].isManual
        ? await showManualFoodDialog(context, food: meal.foods[index])
        : await showFoodAmountDialog(
            context,
            meal.foods[index],
            allowScheduling: false,
            allowPreparation: widget.planTools,
            pickReplacement: (_) => _pickFood(replacing: meal.foods[index]),
          );
    if (food == null || !mounted) return;
    setState(() {
      if (index == null) {
        meal.foods.add(_reasons.entered(food));
      } else {
        meal.foods[index] = _reasons.entered(food, previous: meal.foods[index]);
      }
      if (food.refreshNutrition) _refreshPortions(food);
      _shareAcknowledgements();
    });
  }

  /// Gives every other use of [food] its refreshed catalogue details.
  void _refreshPortions(DietPlanFood food) {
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
          preparation: portion.preparation,
          allergenTags: food.allergenTags.isNotEmpty
              ? food.allergenTags
              : portion.allergenTags,
          acknowledgements: portion.acknowledgements,
        );
      }
    }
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
      _shareAcknowledgements();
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
      meal.foods[swap.index] = _reasons.entered(swap.food);
      _shareAcknowledgements();
      _libraryFeedback = (
        message:
            'Replaced ${original.name} with ${swap.food.name} in $mealLabel.',
        error: false,
      );
      _swapUndo = (
        meal: meal,
        index: swap.index,
        original: original,
        replacement: meal.foods[swap.index],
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
      _shareAcknowledgements();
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

  final _dayTopKey = GlobalKey();

  String _dayContent(_DayDraft day) => jsonEncode(day.toDay().toJson());

  void _showDayTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = _dayTopKey.currentContext;
    if (target != null && target.mounted) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
      );
    }
  });

  Future<void> _removeEmptyMeals() async {
    final day = _day;
    final empty = [
      for (final meal in day.meals)
        if (meal.foods.isEmpty) meal,
    ];
    if (empty.isEmpty || empty.length == day.meals.length) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('plan_remove_empty_meals_dialog'),
        title: Text(
          empty.length == 1
              ? 'Remove 1 empty meal?'
              : 'Remove ${empty.length} empty meals?',
        ),
        content: Text(
          'These meals on day ${_dayIndex + 1} have no foods: '
          '${empty.map(_mealLabel).join(', ')}. Their names, times and notes '
          'are removed too.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('plan_remove_empty_meals_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      for (final meal in empty) {
        day.meals.remove(meal);
        meal.dispose();
      }
      _mealIndex = 0;
      _swapUndo = null;
      _libraryFeedback = (
        message: empty.length == 1
            ? 'Removed 1 empty meal from day ${_dayIndex + 1}.'
            : 'Removed ${empty.length} empty meals from day ${_dayIndex + 1}.',
        error: false,
      );
    });
  }

  void _removeMeal(_MealDraft meal) {
    final day = _day;
    if (day.meals.length < 2) return;
    setState(() {
      day.meals.remove(meal);
      meal.dispose();
      _mealIndex = math.min(_mealIndex, day.meals.length - 1);
      _swapUndo = null;
    });
  }

  void _moveMeal(int index, int offset) => setState(() {
    final day = _day;
    day.meals.insert(index + offset, day.meals.removeAt(index));
    _mealIndex = index + offset;
  });

  Future<void> _reviewDay() async {
    final day = _day;
    final number = _dayIndex + 1;
    final hasNext = _dayIndex < _days.length - 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ReviewDayDialog(
        number: number,
        day: day.toDay(),
        checks: widget.foodChecks,
        conflictsFor: widget.conflictsFor,
        hasNext: hasNext,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      day.reviewedContent = _dayContent(day);
      _libraryFeedback = (message: 'Day $number reviewed.', error: false);
      if (hasNext) {
        _dayIndex++;
        _mealIndex = 0;
      }
    });
    if (hasNext) _showDayTop();
  }

  Widget _buildFullDay(BuildContext context) {
    final theme = Theme.of(context);
    final day = _day;
    final enabled = widget.enabled;
    final dailyFoods = day.meals.expand((meal) => meal.foods);
    final emptyMeals = day.meals.where((meal) => meal.foods.isEmpty).toList();
    final reviewed =
        day.reviewedContent != null && day.reviewedContent == _dayContent(day);
    final number = _dayIndex + 1;
    return Column(
      key: const Key('plan_full_day'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        KeyedSubtree(key: _dayTopKey, child: _daySelector()),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              key: const Key('plan_duplicate_day'),
              onPressed: enabled && _days.length < _maxDays
                  ? _duplicateDay
                  : null,
              icon: const Icon(Icons.control_point_duplicate_outlined),
              label: const Text('Duplicate day'),
            ),
            TextButton.icon(
              key: const Key('plan_copy_meals'),
              onPressed: enabled && _days.length > 1 ? _copyMeals : null,
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Copy meals to other days'),
            ),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Day $number schedule',
                key: const Key('plan_day_heading'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            StatusChip(
              key: const Key('plan_day_review_status'),
              label: reviewed ? 'Reviewed' : 'Not reviewed',
              tone: reviewed ? FitTone.success : FitTone.neutral,
            ),
          ],
        ),
        Text(
          day.meals.length == 1
              ? '1 meal · ${emptyMeals.isEmpty ? 'all planned' : 'no foods yet'}'
              : '${day.meals.length} meals'
                    '${emptyMeals.isEmpty ? '' : ' · ${emptyMeals.length} without foods'}',
          style: theme.textTheme.bodySmall,
        ),
        if (dailyFoods.isNotEmpty)
          DietPlanNutritionSummary(
            title: 'Daily nutrition',
            total: NutritionTotal.fromFoods(dailyFoods),
            isDaily: true,
            announceChanges: true,
          ),
        if (emptyMeals.isNotEmpty && emptyMeals.length < day.meals.length)
          _DayNotice(
            key: const Key('plan_empty_meals_notice'),
            icon: Icons.info_outline_rounded,
            tone: FitTone.warning,
            text: emptyMeals.length == 1
                ? '${_mealLabel(emptyMeals.single)} has no foods yet.'
                : '${emptyMeals.length} meals have no foods yet: '
                      '${emptyMeals.map(_mealLabel).join(', ')}.',
            action: TextButton(
              key: const Key('plan_remove_empty_meals'),
              onPressed: enabled ? _removeEmptyMeals : null,
              child: Text(
                emptyMeals.length == 1
                    ? 'Remove empty meal'
                    : 'Remove empty meals',
              ),
            ),
          ),
        for (final (index, meal) in day.meals.indexed)
          _mealCard(context, index, meal),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('plan_add_meal'),
            onPressed: enabled && day.meals.length < _maxMealsPerDay
                ? _addMeal
                : null,
            icon: const Icon(Icons.add),
            label: const Text('Add meal'),
          ),
        ),
        if (_libraryFeedback case final feedback?)
          Semantics(
            liveRegion: true,
            child: Text(
              feedback.message,
              key: const Key('plan_library_feedback'),
              style: feedback.error
                  ? TextStyle(color: theme.colorScheme.error)
                  : theme.textTheme.bodyMedium,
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
        FilledButton.tonalIcon(
          key: const Key('plan_review_day'),
          onPressed: enabled ? _reviewDay : null,
          icon: const Icon(Icons.fact_check_outlined),
          label: Text(
            _dayIndex < _days.length - 1
                ? 'Review day $number and continue'
                : 'Review day $number',
          ),
        ),
      ],
    );
  }

  Widget _mealCard(BuildContext context, int index, _MealDraft meal) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = widget.enabled;
    final day = _day;
    final checks = widget.foodChecks;
    final warnings = [
      if (checks != null && widget.conflictsFor == null)
        for (final food in meal.foods)
          if (checks(food) case final found
              when found.allergy || found.restrictions.isNotEmpty)
            (food: food, warnings: found),
    ];
    final empty = meal.foods.isEmpty;
    final time = dietMealTime(meal.time ?? '')?.format(context);
    void select() => _mealIndex = index;
    return Container(
      key: ValueKey('plan_meal_card_$index'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: empty ? colors.outline : colors.outlineVariant,
          width: empty ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  key: ObjectKey(meal.title),
                  controller: meal.title,
                  enabled: enabled,
                  maxLength: DietPlanMeal.maxTitleLength,
                  textCapitalization: TextCapitalization.sentences,
                  style: theme.textTheme.titleSmall,
                  decoration: const InputDecoration(
                    labelText: 'Meal name',
                    hintText: 'e.g. Breakfast',
                    counterText: '',
                  ),
                ),
              ),
              PopupMenuButton<_MealAction>(
                key: ValueKey('plan_meal_menu_$index'),
                tooltip: 'More actions for ${_mealLabel(meal)}',
                enabled: enabled && !_libraryBusy,
                onSelected: (action) {
                  setState(select);
                  switch (action) {
                    case _MealAction.moveUp:
                      _moveMeal(index, -1);
                    case _MealAction.moveDown:
                      _moveMeal(index, 1);
                    case _MealAction.replace:
                      _replaceMeal();
                    case _MealAction.insertSaved:
                      _insertSavedMeal();
                    case _MealAction.saveToLibrary:
                      _saveMealToLibrary();
                    case _MealAction.swap:
                      _swapFood();
                    case _MealAction.remove:
                      _removeMeal(meal);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _MealAction.moveUp,
                    enabled: index > 0,
                    child: const Text('Move meal up'),
                  ),
                  PopupMenuItem(
                    value: _MealAction.moveDown,
                    enabled: index < day.meals.length - 1,
                    child: const Text('Move meal down'),
                  ),
                  const PopupMenuItem(
                    key: Key('plan_replace_meal'),
                    value: _MealAction.replace,
                    child: Text('Replace meal'),
                  ),
                  if (widget.onInsertSavedMeal != null)
                    PopupMenuItem(
                      key: const Key('plan_insert_saved_meal'),
                      value: _MealAction.insertSaved,
                      enabled:
                          meal.isBlank || day.meals.length < _maxMealsPerDay,
                      child: Text(
                        meal.isBlank
                            ? 'Fill with a saved meal'
                            : 'Insert saved meal below',
                      ),
                    ),
                  if (widget.onSaveMealToLibrary != null)
                    PopupMenuItem(
                      key: const Key('plan_save_meal_to_library'),
                      value: _MealAction.saveToLibrary,
                      enabled:
                          meal.title.text.trim().isNotEmpty &&
                          meal.foods.isNotEmpty,
                      child: const Text('Save meal to library'),
                    ),
                  if (widget.onSwapFood != null)
                    PopupMenuItem(
                      key: const Key('plan_exchange_swap'),
                      value: _MealAction.swap,
                      enabled: meal.foods.isNotEmpty,
                      child: const Text('Swap a food from an exchange list'),
                    ),
                  PopupMenuItem(
                    key: const Key('plan_remove_meal'),
                    value: _MealAction.remove,
                    enabled: day.meals.length > 1,
                    child: const Text('Remove meal'),
                  ),
                ],
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Tooltip(
                message: time == null
                    ? 'Set a time for ${_mealLabel(meal)}'
                    : 'Change the time for ${_mealLabel(meal)}',
                child: OutlinedButton.icon(
                  key: ValueKey('plan_meal_time_$index'),
                  onPressed: enabled ? () => _pickMealTime(meal) : null,
                  icon: const Icon(Icons.schedule_rounded, size: 18),
                  label: Text(
                    time == null
                        ? 'Set meal time (optional)'
                        : '$time (Nepal time)',
                  ),
                ),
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
          if (empty)
            _DayNotice(
              key: ValueKey('plan_meal_empty_$index'),
              icon: Icons.no_meals_outlined,
              tone: FitTone.warning,
              text:
                  'No foods yet. Add foods, or remove this meal if it is '
                  'not needed.',
              action: day.meals.length > 1
                  ? TextButton(
                      key: ValueKey('plan_remove_empty_meal_$index'),
                      onPressed: enabled ? () => _removeMeal(meal) : null,
                      child: const Text('Remove meal'),
                    )
                  : null,
            )
          else ...[
            DietPlanNutritionSummary(
              title: 'Meal nutrition',
              total: NutritionTotal.fromFoods(meal.foods),
            ),
            DietPlanPortions(
              foods: meal.foods,
              enabled: enabled,
              showHeader: false,
              showFoodSource: true,
              warningFor: widget.conflictsFor == null
                  ? null
                  : (row) => _warningForFood(meal, index, row),
              onEdit: (row) => _editPortion(meal, row),
              onMove: (row, delta) => setState(
                () => meal.foods.insert(row + delta, meal.foods.removeAt(row)),
              ),
              onRemove: (row) => setState(() => meal.foods.removeAt(row)),
            ),
          ],
          if (warnings.isNotEmpty)
            _FoodWarnings(
              key: ValueKey('plan_meal_warnings_$index'),
              warnings: warnings,
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('plan_add_food_$index'),
              onPressed: enabled && meal.foods.length < _maxFoodsPerMeal
                  ? () => _editPortion(meal)
                  : null,
              icon: const Icon(Icons.add),
              label: const Text('Add food'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _daySelector() => _selector(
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
    onRemove: () {
      setState(() {
        _days.removeAt(_dayIndex).dispose();
        _dayIndex = math.min(_dayIndex, _days.length - 1);
        _mealIndex = 0;
      });
      _countChanged();
    },
  );

  @override
  Widget build(BuildContext context) {
    if (widget.planTools) return _buildFullDay(context);
    final day = _day;
    final meal = _meal;
    final enabled = widget.enabled;
    final dailyFoods = day.meals.expand((meal) => meal.foods);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _daySelector(),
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
            onAdd: day.meals.length < _maxMealsPerDay ? _addMeal : null,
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

  /// The day's content when the dietitian last reviewed it; the day shows
  /// as reviewed only while its content is unchanged. Not saved.
  String? reviewedContent;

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

  _MealDraft.named(String name)
    : reminderId = _newReminderId(),
      title = TextEditingController(text: name),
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

/// Standard meal categories offered when adding a meal. Names stay free text,
/// so dietitians can rename them or add their own.
const planMealCategories = [
  'Early Morning',
  'Breakfast',
  'Mid-morning Snack',
  'Lunch',
  'Evening Snack',
  'Dinner',
  'Bedtime',
];

class _MealCategoryDialog extends StatelessWidget {
  const _MealCategoryDialog();

  @override
  Widget build(BuildContext context) => SimpleDialog(
    key: const Key('plan_meal_category_dialog'),
    title: const Text('Add meal'),
    children: [
      for (final category in planMealCategories)
        SimpleDialogOption(
          onPressed: () => Navigator.of(context).pop(category),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Text(category),
        ),
      SimpleDialogOption(
        key: const Key('plan_meal_category_custom'),
        onPressed: () => Navigator.of(context).pop(''),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: const Text('Custom meal (enter a name)'),
      ),
    ],
  );
}

typedef _MealCopy = ({List<int> meals, List<int> days, bool replace});

class _CopyMealsDialog extends StatefulWidget {
  const _CopyMealsDialog({
    required this.dayNumber,
    required this.meals,
    required this.dayCount,
  });

  final int dayNumber;
  final List<DietPlanMeal> meals;
  final int dayCount;

  @override
  State<_CopyMealsDialog> createState() => _CopyMealsDialogState();
}

class _CopyMealsDialogState extends State<_CopyMealsDialog> {
  late final _meals = <int>{
    for (final (index, meal) in widget.meals.indexed)
      if (meal.foods.isNotEmpty || meal.note != null) index,
  };
  final _days = <int>{};
  bool _replace = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('plan_copy_meals_dialog'),
      scrollable: true,
      title: Text('Copy meals from day ${widget.dayNumber}'),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Meals', style: theme.textTheme.titleSmall),
            for (final (index, meal) in widget.meals.indexed)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _meals.contains(index),
                title: Text(
                  meal.title.isEmpty ? 'Meal ${index + 1}' : meal.title,
                ),
                subtitle: Text(
                  meal.foods.length == 1
                      ? '1 food'
                      : '${meal.foods.length} foods',
                ),
                onChanged: (selected) => setState(() {
                  if (selected == true) {
                    _meals.add(index);
                  } else {
                    _meals.remove(index);
                  }
                }),
              ),
            const SizedBox(height: 8),
            Text('Copy to', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (var number = 1; number <= widget.dayCount; number++)
                  if (number != widget.dayNumber)
                    FilterChip(
                      label: Text('Day $number'),
                      selected: _days.contains(number),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _days.add(number);
                        } else {
                          _days.remove(number);
                        }
                      }),
                    ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(
                  () => _days.addAll([
                    for (var number = 1; number <= widget.dayCount; number++)
                      if (number != widget.dayNumber) number,
                  ]),
                ),
                child: const Text('Select all days'),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _replace,
              title: const Text('Replace the meals already on those days'),
              subtitle: Text(
                _replace ? 'Existing meals on the chosen days are removed.' : 'Copies fill empty meals with the same name, or are added.',
              ),
              onChanged: (value) => setState(() => _replace = value),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('plan_copy_meals_confirm'),
          onPressed: _meals.isEmpty || _days.isEmpty
              ? null
              : () => Navigator.of(context).pop((
                  meals: _meals.toList()..sort(),
                  days: _days.toList()..sort(),
                  replace: _replace,
                )),
          child: const Text('Copy meals'),
        ),
      ],
    );
  }
}

typedef _ReplaceSource = ({bool savedMeal, DietPlanMeal? meal});

class _ReplaceMealDialog extends StatelessWidget {
  const _ReplaceMealDialog({required this.savedMeals, required this.planMeals});

  final bool savedMeals;
  final List<({String label, DietPlanMeal meal})> planMeals;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('plan_replace_meal_dialog'),
    scrollable: true,
    title: const Text('Replace meal'),
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Only the selected meal changes. Other meals and days stay as they are.',
          ),
          if (savedMeals)
            ListTile(
              key: const Key('plan_replace_with_saved'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('A saved meal from my library'),
              onTap: () =>
                  Navigator.of(context).pop((savedMeal: true, meal: null)),
            ),
          if (planMeals.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'A meal from this plan',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final option in planMeals)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.restaurant_outlined),
                title: Text(option.label),
                subtitle: Text(
                  option.meal.foods.length == 1
                      ? '1 food'
                      : '${option.meal.foods.length} foods',
                ),
                onTap: () =>
                    Navigator.of(context)
                        .pop((savedMeal: false, meal: option.meal)),
              ),
          ] else if (!savedMeals)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Add foods to another meal first.'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}

enum _MealAction {
  moveUp,
  moveDown,
  replace,
  insertSaved,
  saveToLibrary,
  swap,
  remove,
}

typedef _FoodWarning = ({DietPlanFood food, DayPlanFoodWarnings warnings});

/// A short notice inside the day editor, with an optional action.
class _DayNotice extends StatelessWidget {
  const _DayNotice({
    required this.icon,
    required this.tone,
    required this.text,
    this.action,
    super.key,
  });

  final IconData icon;
  final FitTone tone;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => FitCard(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(icon: icon, tone: tone, size: 32),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
        ?action,
      ],
    ),
  );
}

/// Allergy and dietary restriction warnings for the foods of one meal.
class _FoodWarnings extends StatelessWidget {
  const _FoodWarnings({required this.warnings, super.key});

  final List<_FoodWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onErrorContainer,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: colors.onErrorContainer,
                      size: 20,
                    ),
                    Expanded(
                      child: Text(
                        'Check against the client’s intake',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                for (final (:food, :warnings) in warnings) ...[
                  if (warnings.allergy)
                    Text(
                      '${food.name}: allergy conflict with the client’s '
                      'reported allergies. Remove this food or acknowledge the '
                      'warning with a written reason before submitting.',
                    ),
                  for (final restriction in warnings.restrictions)
                    Text(
                      '${food.name}: $restriction. Remove this food or '
                      'acknowledge the warning with a written reason before '
                      'submitting.',
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Review day step: a summary of one day before moving to the next.
class _ReviewDayDialog extends StatelessWidget {
  const _ReviewDayDialog({
    required this.number,
    required this.day,
    required this.checks,
    required this.conflictsFor,
    required this.hasNext,
  });

  final int number;
  final DietPlanDay day;
  final DayPlanFoodChecks? checks;

  /// The server's food conflicts; when given, only warnings that have no
  /// written acknowledgement are listed.
  final Map<String, String> Function(DietPlanFood food)? conflictsFor;
  final bool hasNext;

  bool _pending(DietPlanFood food, String prefix) =>
      conflictsFor!(food).keys.any(
        (key) =>
            key.startsWith(prefix) &&
            (food.acknowledgements[key] ?? '').trim().isEmpty,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foods = day.meals.expand((meal) => meal.foods).toList();
    final allergies = [
      if (conflictsFor != null)
        for (final food in foods)
          if (_pending(food, 'allergy:')) food.name,
      if (conflictsFor == null && checks != null)
        for (final food in foods)
          if (checks!.allergyConflict(food)) food.name,
    ];
    final restrictions = [
      if (conflictsFor != null)
        for (final food in foods)
          if (_pending(food, 'restriction:')) food.name,
      if (conflictsFor == null && checks != null)
        for (final food in foods)
          if (checks!.restrictionWarnings(food).isNotEmpty) food.name,
    ];
    final empty = day.meals.where((meal) => meal.foods.isEmpty).length;
    final untitled = day.meals.where((meal) => meal.title.isEmpty).length;
    final manual = foods.where((food) => food.isManual).length;
    Widget issue(String text, FitTone tone, String key) => Row(
      key: Key(key),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        IconBadge(
          icon: tone == FitTone.danger
              ? Icons.error_outline_rounded
              : Icons.info_outline_rounded,
          tone: tone,
          size: 28,
        ),
        Expanded(child: Text(text)),
      ],
    );
    return AlertDialog(
      key: const Key('plan_review_day_dialog'),
      scrollable: true,
      title: Text('Review day $number'),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            for (final (index, meal) in day.meals.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(
                      dietMealTime(meal.time ?? '')?.format(context) ??
                          'No time',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${meal.title.isEmpty ? 'Meal ${index + 1}' : meal.title}'
                      ' · ${switch (meal.foods.length) {
                        0 => 'no foods',
                        1 => '1 food',
                        final count => '$count foods',
                      }}',
                    ),
                  ),
                ],
              ),
            if (foods.isNotEmpty)
              DietPlanNutritionSummary(
                title: 'Daily nutrition',
                total: NutritionTotal.fromFoods(foods),
                isDaily: true,
              ),
            if (allergies.isNotEmpty)
              issue(
                'Allergy conflict: ${allergies.toSet().join(', ')}. Remove '
                    'these foods or acknowledge each warning with a written '
                    'reason before submitting.',
                FitTone.danger,
                'plan_review_allergies',
              ),
            if (restrictions.isNotEmpty)
              issue(
                'Dietary restriction conflict: '
                    '${restrictions.toSet().join(', ')}. Remove these foods or '
                    'acknowledge each warning with a written reason before '
                    'submitting.',
                FitTone.danger,
                'plan_review_restrictions',
              ),
            if (untitled > 0)
              issue(
                untitled == 1
                    ? '1 meal has no name. Name it before saving.'
                    : '$untitled meals have no name. Name them before saving.',
                FitTone.danger,
                'plan_review_untitled',
              ),
            if (empty > 0)
              issue(
                empty == 1
                    ? '1 meal has no foods.'
                    : '$empty meals have no foods.',
                FitTone.warning,
                'plan_review_empty',
              ),
            if (manual > 0)
              issue(
                manual == 1
                    ? '1 manually added food is not part of the calculated '
                          'totals.'
                    : '$manual manually added foods are not part of the '
                          'calculated totals.',
                FitTone.info,
                'plan_review_manual',
              ),
            if (checks == null)
              issue(
                'Allergy and restriction warnings are not available here. '
                    'The server still checks allergies when the plan is submitted.',
                FitTone.info,
                'plan_review_no_checks',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep editing'),
        ),
        FilledButton(
          key: const Key('plan_review_day_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(hasNext ? 'Continue to day ${number + 1}' : 'Done'),
        ),
      ],
    );
  }
}
