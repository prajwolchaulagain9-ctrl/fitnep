import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/library_meal.dart';
import '../../../repo/nutrition/meal_library_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/meal_library.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../widgets/diet_plan_nutrition_summary.dart';
import '../widgets/diet_plan_portions.dart';
import 'library_meal_form_page.dart';
import '../../shared/top_back_button.dart';

/// One saved meal: type, status, note, foods with quantities and units, and
/// its nutrition. Active meals can be edited or archived; archived meals can
/// be restored.
class LibraryMealDetailsPage extends ConsumerStatefulWidget {
  const LibraryMealDetailsPage({required this.meal, super.key});

  final LibraryMeal meal;

  @override
  ConsumerState<LibraryMealDetailsPage> createState() =>
      _LibraryMealDetailsPageState();
}

class _LibraryMealDetailsPageState
    extends ConsumerState<LibraryMealDetailsPage> {
  late LibraryMeal _meal = widget.meal;
  bool _busy = false;
  String? _error;

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<LibraryMeal>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LibraryMealFormPage(meal: _meal),
      ),
    );
    if (saved == null || !mounted) return;
    ref.invalidate(mealLibraryProvider);
    setState(() {
      _meal = saved;
      _error = null;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Meal updated.')));
  }

  Future<void> _changeStatus() async {
    final archiving = !_meal.isArchived;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('library_meal_status_dialog'),
        title: Text(archiving ? 'Archive this meal?' : 'Restore this meal?'),
        content: Text(
          archiving
              ? '“${_meal.title}” moves to your archive. You can restore it '
                    'later. Plans that already use this meal are not changed.'
              : '“${_meal.title}” returns to your active meals.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('library_meal_status_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(archiving ? 'Archive' : 'Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repository = ref.read(mealLibraryRepositoryProvider);
    try {
      final updated = archiving
          ? await repository.archive(_meal)
          : await repository.restore(_meal);
      if (!mounted) return;
      ref.invalidate(mealLibraryProvider);
      setState(() => _meal = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(archiving ? 'Meal archived.' : 'Meal restored.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyErrorMessage(
          error,
          action: archiving ? 'archive this meal' : 'restore this meal',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meal = _meal;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Saved meal'),
        actions: [
          if (!meal.isArchived)
            IconButton(
              key: const Key('library_meal_edit'),
              tooltip: 'Edit meal',
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(meal.title, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusChip(label: meal.mealType.label, tone: FitTone.brand),
                  StatusChip(
                    label: meal.status.label,
                    tone: libraryMealStatusTone(meal.status),
                  ),
                ],
              ),
              if (meal.note case final note?) ...[
                const SizedBox(height: 16),
                FitCard(
                  key: const Key('library_meal_note'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text('Note', style: theme.textTheme.titleSmall),
                      Text(note),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              DietPlanNutritionSummary(
                title: 'Meal nutrition',
                total: NutritionTotal.fromFoods(meal.foods),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text('Foods', style: theme.textTheme.titleSmall),
              ),
              const SizedBox(height: 8),
              DietPlanPortions(
                key: const Key('library_meal_foods'),
                foods: meal.foods,
                showHeader: false,
              ),
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  key: const Key('library_meal_error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              const SizedBox(height: 16),
              if (meal.isArchived)
                FilledButton.icon(
                  key: const Key('library_meal_restore'),
                  onPressed: _busy ? null : _changeStatus,
                  icon: const Icon(Icons.unarchive_outlined),
                  label: const Text('Restore meal'),
                )
              else
                OutlinedButton.icon(
                  key: const Key('library_meal_archive'),
                  onPressed: _busy ? null : _changeStatus,
                  icon: const Icon(Icons.archive_outlined),
                  label: const Text('Archive meal'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
