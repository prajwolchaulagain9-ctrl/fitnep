import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/library_meal.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/meal_library.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import 'library_meal_details_page.dart';
import 'library_meal_form_page.dart';
import '../../shared/top_back_button.dart';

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
        .showSnackBar(const SnackBar(content: Text('Meal saved.')));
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
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Meal library'),
        actions: const [TopBackButton()],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const Key('meal_library_new'),
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('New meal'),
            )
          : null,
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              96 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Text(
                'Save meals you use often and reuse them across plans. '
                'Your library is private to you.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (library != null) ...[
                _LibraryCounts(library: library),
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
        ),
      ),
    );
  }
}

class _LibraryCounts extends StatelessWidget {
  const _LibraryCounts({required this.library});

  final LibraryMealList library;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      key: const Key('meal_library_counts'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconBadge(icon: Icons.menu_book_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  'Active: ${library.activeCount} of ${library.activeMax}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  'Archived: ${library.archivedCount} of ${library.archivedMax}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (library.activeFull)
                  Text(
                    'Your library is full. Archive a meal before adding another.',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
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
      Semantics(
        container: true,
        label: 'Status',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in LibraryMealStatus.values)
              ChoiceChip(
                key: Key('meal_library_status_${option.apiName}'),
                label: Text(option.label),
                selected: status == option,
                onSelected: (_) => onStatus(option),
              ),
          ],
        ),
      ),
      Semantics(
        container: true,
        label: 'Meal type',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              key: const Key('meal_library_type_all'),
              label: const Text('All types'),
              selected: type == null,
              onSelected: (_) => onType(null),
            ),
            for (final option in LibraryMealType.values)
              ChoiceChip(
                key: Key('meal_library_type_${option.apiName}'),
                label: Text(option.label),
                selected: type == option,
                onSelected: (_) => onType(option),
              ),
          ],
        ),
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
    final theme = Theme.of(context);
    final calories = NutritionTotal.fromFoods(meal.foods).values?.caloriesKcal;
    final foods = meal.foods.length == 1
        ? '1 food'
        : '${meal.foods.length} foods';
    return FitCard(
      key: Key('library_meal_${meal.id}'),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(meal.title, style: theme.textTheme.titleMedium),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(label: meal.mealType.label, tone: FitTone.brand),
              StatusChip(
                label: meal.status.label,
                tone: libraryMealStatusTone(meal.status),
              ),
            ],
          ),
          Text(
            calories == null
                ? foods
                : '$foods · ${NumberFormat('#,##0').format(calories)} kcal',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
