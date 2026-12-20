import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/library_meal.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/meal_library.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../widgets/library_widgets.dart';
import 'library_meal_details_page.dart';
import 'library_meal_form_page.dart';

/// The signed-in dietitian's own reusable meals (US21). Meals hold meal
/// content only; the backend keeps each library private to its owner.
class MealLibraryPage extends ConsumerStatefulWidget {
  const MealLibraryPage({super.key});

  @override
  ConsumerState<MealLibraryPage> createState() => _MealLibraryPageState();
}

class _MealLibraryPageState extends ConsumerState<MealLibraryPage> {
  LibraryMealStatus _status = LibraryMealStatus.active;
  LibraryMealType? _type;

  MealLibraryFilter get _filter => (status: _status, type: _type);

  Future<void> _refresh() async {
    ref.invalidate(mealLibraryProvider);
    try {
      await ref.read(mealLibraryProvider(_filter).future);
    } catch (_) {
      // The page shows the error state.
    }
  }

  Future<void> _create() async {
    final saved = await Navigator.of(context).push<LibraryMeal>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const LibraryMealFormPage(),
      ),
    );
    if (saved == null || !mounted) return;
    ref.invalidate(mealLibraryProvider);
    ScaffoldMessenger.of(context)
        .showMessage('Meal saved.', tone: FitTone.success);
  }

  Future<void> _open(LibraryMeal meal) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => LibraryMealDetailsPage(meal: meal)),
    );
    if (mounted) ref.invalidate(mealLibraryProvider);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mealLibraryProvider(_filter));
    final library = state.value;
    final canCreate =
        _status == LibraryMealStatus.active &&
        library != null &&
        !library.activeFull;
    return Scaffold(
      appBar: const FitAppBar(title: 'Meal library'),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const Key('meal_library_new'),
              onPressed: _create,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New meal'),
            )
          : null,
      body: FitPageList(
        onRefresh: _refresh,
        hasFab: canCreate,
        children: [
          Text(
            'Save meals you use often and reuse them across plans. '
            'Your library is private to you.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          if (library != null) ...[
            LibraryUsageCard(
              key: const Key('meal_library_counts'),
              icon: Icons.menu_book_outlined,
              title: 'Active: ${library.activeCount} of ${library.activeMax}',
              subtitle:
                  'Archived: ${library.archivedCount} of '
                  '${library.archivedMax}',
              fullMessage: library.activeFull
                  ? 'Your library is full. Archive a meal before adding '
                        'another.'
                  : null,
            ),
            const SizedBox(height: 12),
          ],
          _Filters(
            status: _status,
            type: _type,
            onStatus: (status) => setState(() => _status = status),
            onType: (type) => setState(() => _type = type),
          ),
          const SizedBox(height: 16),
          ...state.when(
            skipLoadingOnReload: true,
            loading: () => [
              const FitLoadingState(label: 'Loading your meal library…'),
            ],
            error: (error, _) => [
              FitErrorState(
                key: const Key('meal_library_error'),
                title: 'Meal library unavailable',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your meal library',
                ),
                onRetry: () => ref.invalidate(mealLibraryProvider),
              ),
            ],
            data: (library) => library.meals.isEmpty
                ? [_EmptyLibrary(status: _status, filtered: _type != null)]
                : [
                    for (final meal in library.meals)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: LibraryMealCard(
                          meal: meal,
                          onTap: () => _open(meal),
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.status,
    required this.type,
    required this.onStatus,
    required this.onType,
  });

  final LibraryMealStatus status;
  final LibraryMealType? type;
  final ValueChanged<LibraryMealStatus> onStatus;
  final ValueChanged<LibraryMealType?> onType;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      FitChoiceChips(
        label: 'Status',
        options: LibraryMealStatus.values,
        selected: status,
        labelOf: (option) => option.label,
        keyOf: (option) => Key('meal_library_status_${option.apiName}'),
        onSelected: onStatus,
      ),
      FitChoiceChips<LibraryMealType?>(
        label: 'Meal type',
        options: const [null, ...LibraryMealType.values],
        selected: type,
        labelOf: (option) => option?.label ?? 'All types',
        keyOf: (option) => Key('meal_library_type_${option?.apiName ?? 'all'}'),
        onSelected: onType,
      ),
    ],
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.status, required this.filtered});

  final LibraryMealStatus status;
  final bool filtered;

  @override
  Widget build(BuildContext context) => FitEmptyState(
    key: const Key('meal_library_empty'),
    icon: Icons.menu_book_outlined,
    title: status == LibraryMealStatus.active
        ? 'No saved meals yet'
        : 'No archived meals',
    message: filtered
        ? 'No meals of this type. Choose another meal type.'
        : status == LibraryMealStatus.active
        ? 'Tap New meal to save a meal you use often.'
        : 'Meals you archive appear here and can be restored.',
  );
}

/// A saved meal in the list: name, type, status, food count and energy.
class LibraryMealCard extends StatelessWidget {
  const LibraryMealCard({required this.meal, this.onTap, super.key});

  final LibraryMeal meal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final calories = NutritionTotal.fromFoods(meal.foods).values?.caloriesKcal;
    final foods = meal.foods.length == 1
        ? '1 food'
        : '${meal.foods.length} foods';
    return LibraryItemCard(
      key: Key('library_meal_${meal.id}'),
      title: meal.title,
      chips: [
        StatusChip(label: meal.mealType.label, tone: FitTone.brand),
        StatusChip(
          label: meal.status.label,
          tone: libraryMealStatusTone(meal.status),
        ),
      ],
      caption: calories == null
          ? foods
          : '$foods · ${NumberFormat('#,##0').format(calories)} kcal',
      onTap: onTap,
    );
  }
}
