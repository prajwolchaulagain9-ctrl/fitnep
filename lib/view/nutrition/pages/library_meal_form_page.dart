import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/diet_plan_nutrition.dart';
import '../../../model/nutrition/library_meal.dart';
import '../../../repo/nutrition/meal_library_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../widgets/diet_plan_nutrition_summary.dart';
import '../widgets/diet_plan_portions.dart';
import '../widgets/food_catalogue_picker.dart';

/// Creates a saved meal, or edits an active one. Only meal content is
/// collected: name, type, note and foods with their quantities.
class LibraryMealFormPage extends ConsumerStatefulWidget {
  const LibraryMealFormPage({this.meal, this.initialDraft, super.key})
    : assert(meal == null || initialDraft == null);

  /// The meal to edit; null creates a new meal.
  final LibraryMeal? meal;

  /// Content for a new meal, copied from a plan meal; the dietitian reviews
  /// it before saving.
  final LibraryMealDraft? initialDraft;

  @override
  ConsumerState<LibraryMealFormPage> createState() =>
      _LibraryMealFormPageState();
}

class _LibraryMealFormPageState extends ConsumerState<LibraryMealFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.meal?.title ?? widget.initialDraft?.title,
  );
  late final _note = TextEditingController(
    text: widget.meal?.note ?? widget.initialDraft?.note,
  );
  late LibraryMealType _type =
      widget.meal?.mealType ??
      widget.initialDraft?.mealType ??
      LibraryMealType.other;
  late final List<DietPlanFood> _foods = [
    ...?widget.meal?.foods,
    ...?widget.initialDraft?.foods,
  ];
  // One ID per new meal, so a retried save never creates a second meal.
  late final String _requestId = newPackageRequestId();
  bool _saving = false;
  String? _error;

  bool get _editing => widget.meal != null;
  bool get _fromPlan => widget.initialDraft != null;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<DietPlanFood?> _pickFood({DietPlanFood? replacing}) =>
      showDialog<DietPlanFood>(
        context: context,
        builder: (_) => FoodCataloguePicker(
          savedFoods: {for (final food in _foods) food.foodId: food},
          replacing: replacing,
          allowScheduling: false,
        ),
      );

  Future<void> _editFood([int? index]) async {
    final food = index == null
        ? await _pickFood()
        : await showFoodAmountDialog(
            context,
            _foods[index],
            allowScheduling: false,
            pickReplacement: (_) => _pickFood(replacing: _foods[index]),
          );
    if (food == null || !mounted) return;
    setState(() {
      _error = null;
      if (index == null) {
        _foods.add(food);
      } else {
        _foods[index] = food;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final valid = _formKey.currentState!.validate();
    if (_foods.isEmpty) {
      setState(() => _error = 'Add at least one food to the meal.');
      return;
    }
    if (!valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final draft = LibraryMealDraft(
      title: _title.text,
      note: _note.text,
      mealType: _type,
      foods: List.unmodifiable(_foods),
    );
    final repository = ref.read(mealLibraryRepositoryProvider);
    try {
      final saved = _editing
          ? await repository.update(widget.meal!, draft)
          : await repository.create(draft, requestId: _requestId);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyErrorMessage(error, action: 'save this meal'),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _editing
              ? 'Edit saved meal'
              : _fromPlan
              ? 'Save meal to library'
              : 'New saved meal',
        ),
        leading: IconButton(
          tooltip: 'Close',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          // Not a lazy list: every field must stay built so the form
          // validates fields that are scrolled off screen.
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
                Text(
                  _fromPlan
                      ? 'Copied from the plan. Check the name and note and '
                            'remove anything about this client, such as '
                            'names, contact details or health information.'
                      : 'Save meal content only. Do not include client '
                            'names, contact details or health information.',
                  key: const Key('library_meal_privacy_hint'),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('library_meal_title'),
                  controller: _title,
                  enabled: !_saving,
                  maxLength: LibraryMeal.maxTitleLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Meal name',
                    hintText: 'e.g. Oats with milk and fruit',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a meal name.'
                      : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<LibraryMealType>(
                  key: const Key('library_meal_type'),
                  initialValue: _type,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Meal type'),
                  items: [
                    for (final type in LibraryMealType.values)
                      DropdownMenuItem(value: type, child: Text(type.label)),
                  ],
                  onChanged: _saving
                      ? null
                      : (type) => setState(() => _type = type ?? _type),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('library_meal_note'),
                  controller: _note,
                  enabled: !_saving,
                  maxLength: LibraryMeal.maxNoteLength,
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Meal note (optional)',
                    hintText: 'e.g. Soak the oats overnight',
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text('Foods', style: theme.textTheme.titleSmall),
                ),
                const SizedBox(height: 8),
                if (_foods.isNotEmpty) ...[
                  DietPlanNutritionSummary(
                    title: 'Meal nutrition',
                    total: NutritionTotal.fromFoods(_foods),
                    announceChanges: true,
                  ),
                  const SizedBox(height: 8),
                  DietPlanPortions(
                    key: const Key('library_meal_form_foods'),
                    foods: _foods,
                    enabled: !_saving,
                    showHeader: false,
                    onEdit: _editFood,
                    onMove: (index, delta) => setState(
                      () =>
                          _foods.insert(index + delta, _foods.removeAt(index)),
                    ),
                    onRemove: (index) => setState(() => _foods.removeAt(index)),
                  ),
                ] else
                  Text(
                    'No foods yet. Add the foods and quantities for this meal.',
                    style: theme.textTheme.bodyMedium,
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('library_meal_add_food'),
                    onPressed: !_saving && _foods.length < LibraryMeal.maxFoods
                        ? () => _editFood()
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Add food'),
                  ),
                ),
                if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(
                    error,
                    key: const Key('library_meal_form_error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('library_meal_save'),
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: Text(_saving ? 'Saving…' : 'Save meal'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
