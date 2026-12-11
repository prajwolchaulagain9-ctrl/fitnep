import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/library_meal.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/meal_library.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../pages/meal_library_page.dart' show LibraryMealCard;
import 'nutrition_form_dialog.dart';

/// Lets a dietitian choose one of their active saved meals (US21) to copy
/// into a day-wise plan. Pops with the chosen [LibraryMeal], or null.
class SavedMealPicker extends ConsumerStatefulWidget {
  const SavedMealPicker({super.key});

  @override
  ConsumerState<SavedMealPicker> createState() => _SavedMealPickerState();
}

class _SavedMealPickerState extends ConsumerState<SavedMealPicker> {
  final _search = TextEditingController();
  LibraryMealType? _type;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(LibraryMeal meal, String query) =>
      query.isEmpty ||
      meal.title.toLowerCase().contains(query) ||
      meal.foods.any((food) => food.name.toLowerCase().contains(query));

  @override
  Widget build(BuildContext context) {
    final filter = (status: LibraryMealStatus.active, type: _type);
    final state = ref.watch(mealLibraryProvider(filter));
    final query = _search.text.trim().toLowerCase();
    return NutritionFormDialog(
      title: 'Insert saved meal',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            'A copy goes into the selected day. Changing it in the plan does '
            'not change your saved meal.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          TextField(
            key: const Key('saved_meal_search'),
            controller: _search,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              labelText: 'Search saved meals',
              hintText: 'Meal or food name',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (_) => setState(() {}),
          ),
          Semantics(
            container: true,
            label: 'Meal type',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('saved_meal_type_all'),
                  label: const Text('All types'),
                  selected: _type == null,
                  onSelected: (_) => setState(() => _type = null),
                ),
                for (final option in LibraryMealType.values)
                  ChoiceChip(
                    key: Key('saved_meal_type_${option.apiName}'),
                    label: Text(option.label),
                    selected: _type == option,
                    onSelected: (_) => setState(() => _type = option),
                  ),
              ],
            ),
          ),
          ...state.when(
            skipLoadingOnReload: true,
            loading: () => [
              const FitLoadingState(label: 'Loading your saved meals…'),
            ],
            error: (error, _) => [
              FitErrorState(
                key: const Key('saved_meal_error'),
                title: 'Saved meals unavailable',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your saved meals',
                ),
                onRetry: () => ref.invalidate(mealLibraryProvider(filter)),
              ),
            ],
            data: (library) {
              final meals = [
                for (final meal in library.meals)
                  if (_matches(meal, query)) meal,
              ];
              if (meals.isEmpty) {
                final none = library.meals.isEmpty && _type == null;
                return [
                  FitEmptyState(
                    key: const Key('saved_meal_empty'),
                    icon: Icons.menu_book_outlined,
                    title: none ? 'No saved meals yet' : 'No matching meals',
                    message: none
                        ? 'Save a meal from a plan, or add one in your meal '
                              'library.'
                        : 'Try another name or meal type.',
                  ),
                ];
              }
              return [
                for (final meal in meals)
                  Semantics(
                    onTapHint: 'insert this meal',
                    child: LibraryMealCard(
                      meal: meal,
                      onTap: () => Navigator.of(context).pop(meal),
                    ),
                  ),
              ];
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
