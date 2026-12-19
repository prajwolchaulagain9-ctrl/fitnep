import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/library_meal.dart';
import '../../../repo/nutrition/meal_library_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/meal_library.dart';
import '../pages/library_meal_form_page.dart';
import 'diet_plan_days_editor.dart' show PlanMealFeedback;
import 'saved_meal_picker.dart';

/// Lets the dietitian choose a saved meal and returns a copy for the plan,
/// or null when they cancel or the copy cannot be made.
Future<DietPlanMeal?> pickSavedMealForPlan(
  BuildContext context,
  Map<String, DietPlanFood> planFoods,
) async {
  final meal = await showDialog<LibraryMeal>(
    context: context,
    builder: (_) => const SavedMealPicker(),
  );
  if (meal == null || !context.mounted) return null;
  try {
    return meal.toPlanMeal(planFoods: planFoods);
  } on LibraryMealUnitConflict catch (conflict) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('plan_saved_meal_conflict'),
        title: const Text('Cannot insert this meal'),
        content: Text(
          '“${conflict.foodName}” is measured in ${conflict.planUnit} in this '
          'plan but in ${conflict.mealUnit} in “${meal.title}”. Add that food '
          'with Add food instead.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return null;
  }
}

/// Copies a plan meal's content into the dietitian's library after they
/// review it. Warns before saving a meal already in the library. Returns the
/// message to show, or null when the dietitian cancels.
Future<PlanMealFeedback?> savePlanMealToLibrary(
  BuildContext context,
  WidgetRef ref,
  DietPlanMeal meal,
) async {
  final draft = LibraryMealDraft.fromPlanMeal(meal);
  final manualFoods = meal.foods.where((food) => food.isManual).length;
  if (draft.foods.isEmpty && manualFoods > 0) {
    return (
      message:
          'Manually added foods cannot be saved to the meal library. Add '
          'catalogue foods to this meal first.',
      error: true,
    );
  }
  final LibraryMealList library;
  try {
    library = await ref.read(mealLibraryRepositoryProvider).list();
  } catch (error) {
    return (
      message: friendlyErrorMessage(error, action: 'check your meal library'),
      error: true,
    );
  }
  if (!context.mounted) return null;
  if (library.activeFull) {
    return (
      message: 'Your meal library is full. Archive a saved meal first.',
      error: true,
    );
  }
  final duplicate = library.meals.where((saved) => saved.hasSameContent(draft));
  if (duplicate.isNotEmpty) {
    final saveCopy = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('plan_library_duplicate_dialog'),
        title: const Text('Already in your library'),
        content: Text(
          '“${duplicate.first.title}” with the same foods and quantities is '
          'already saved. Save another copy?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('plan_library_duplicate_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save copy'),
          ),
        ],
      ),
    );
    if (saveCopy != true || !context.mounted) return null;
  }
  final saved = await Navigator.of(context).push<LibraryMeal>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => LibraryMealFormPage(initialDraft: draft),
    ),
  );
  if (saved == null || !context.mounted) return null;
  ref.invalidate(mealLibraryProvider);
  return (
    message:
        'Saved “${saved.title}” to your meal library.'
        '${switch (manualFoods) {
          0 => '',
          1 => ' 1 manually added food was left out.',
          _ => ' $manualFoods manually added foods were left out.',
        }}',
    error: false,
  );
}
