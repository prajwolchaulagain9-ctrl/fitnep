import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../routes/route_access_gate.dart';
import 'diet_plan_days_editor.dart';
import 'diet_plan_portions.dart';
import 'exchange_substitution.dart';
import 'food_catalogue_picker.dart';
import 'nutrition_form_dialog.dart';
import 'plan_changes_requested.dart';
import 'plan_meal_library_actions.dart';

class DietPlanEditor extends ConsumerStatefulWidget {
  const DietPlanEditor({
    required this.plan,
    required this.onSave,
    this.revisionContext,
    super.key,
  });

  final Map<String, dynamic>? plan;
  final ReturnedPlanRevisionContext? revisionContext;
  final Future<String?> Function(Map<String, dynamic>) onSave;

  @override
  ConsumerState<DietPlanEditor> createState() => _DietPlanEditorState();
}

class _DietPlanEditorState extends ConsumerState<DietPlanEditor> {
  final _formKey = GlobalKey<FormState>();
  final _daysKey = GlobalKey<DietPlanDaysEditorState>();
  late final _title = TextEditingController(
    text: widget.plan?['title'] as String?,
  );
  late final _description = TextEditingController(
    text: widget.plan?['description'] as String?,
  );
  late final _savedFoods = DietPlanFood.readList(widget.plan?['food_items']);
  late final _foods = [..._savedFoods];
  late final _legacyCatalogue =
      _savedFoods.any((food) => food.nutrition == null)
      ? ref
            .read(foodCatalogueRepositoryProvider)
            .search('')
            .then((foods) => {for (final food in foods) food.id: food})
      : null;

  late bool _dayWise =
      widget.plan == null || DietPlanDay.isCatalogueDays(widget.plan?['days']);
  late List<DietPlanDay> _dayDraft = DietPlanDay.readList(widget.plan?['days']);

  bool _saving = false;
  String? _saveError;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<DietPlanFood?> _pickFood({
    DietPlanMealSlot? slot,
    DietPlanFood? replacing,
  }) => showDialog<DietPlanFood>(
    context: context,
    builder: (_) => FoodCataloguePicker(
      savedFoods: {
        for (final food in _savedFoods) food.foodId: food,
        for (final food in _foods)
          if (food.refreshNutrition) food.foodId: food,
      },
      initialSlot: slot,
      replacing: replacing,
    ),
  );

  Future<void> _addFood() async {
    final food = await _pickFood();
    if (food != null && mounted) _acceptFood(food);
  }

  Future<void> _changeAmount(int index) async {
    final existing = _foods[index];
    final food = await showFoodAmountDialog(
      context,
      existing,
      pickReplacement: (slot) => _pickFood(slot: slot, replacing: existing),
    );
    if (food != null && mounted) _acceptFood(food, index: index);
  }

  void _acceptFood(DietPlanFood food, {int? index}) {
    setState(() {
      if (index == null) {
        _foods.add(food);
      } else {
        _foods[index] = food;
      }
      if (!food.refreshNutrition) return;
      for (final (row, portion) in _foods.indexed) {
        if (portion.foodId != food.foodId || portion.refreshNutrition) continue;
        _foods[row] = DietPlanFood(
          foodId: portion.foodId,
          name: food.name,
          unit: food.unit,
          amount: portion.amount,
          amountText: portion.amountText,
          slot: portion.slot,
          nutrition: food.nutrition,
          refreshNutrition: true,
        );
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final formValid = _formKey.currentState!.validate();
    final dayEditor = _dayWise ? _daysKey.currentState! : null;
    final dayError = dayEditor?.validate();
    if (!formValid || dayError != null) {
      setState(() => _saveError = dayError);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final error = await widget.onSave({
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      if (dayEditor != null)
        'days': dayEditor.days.map((day) => day.toJson()).toList()
      else if (_foods.isNotEmpty || widget.plan?['food_items'] != null)
        'food_items': _foods.map((food) => food.toSelection()).toList(),
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveError = error;
    });
    if (error == null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthorizationService(ref.watch(routeSessionProvider).value?.role)
        .hasPermission('manage_diet_plans')) {
      return const AlertDialog(
        title: Text('Access denied'),
        content: Text('You do not have permission to access this feature.'),
      );
    }
    final theme = Theme.of(context);
    // US21: saved meals are offered only in day-wise plans, and only to
    // accounts that may use a meal library.
    final mealLibrary = AuthorizationService(
      ref.watch(routeSessionProvider).value?.role,
    ).hasPermission('manage_meal_library');
    final exchangeLists = AuthorizationService(
      ref.watch(routeSessionProvider).value?.role,
    ).hasPermission('manage_exchange_lists');
    return PopScope(
      canPop: !_saving,
      child: NutritionFormDialog(
        title: widget.plan == null ? 'Create new plan' : 'Edit diet plan',
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (PlanChangesRequested.isNeeded(widget.plan))
                PlanChangesRequested(
                  plan: widget.plan,
                  revisionContext: widget.revisionContext,
                ),
              TextFormField(
                controller: _title,
                enabled: !_saving,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Plan title'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a plan title.'
                    : null,
              ),
              TextFormField(
                controller: _description,
                enabled: !_saving,
                maxLength: 10000,
                minLines: _dayWise ? 2 : 4,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Diet plan'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the diet plan.'
                    : null,
              ),
              if (widget.plan == null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (label, dayWise) in const [
                      ('Day-wise meals', true),
                      ('Flat food list', false),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _dayWise == dayWise,
                        onSelected: _saving
                            ? null
                            : (selected) {
                                if (!selected) return;
                                setState(() {
                                  if (_dayWise) {
                                    _dayDraft = _daysKey.currentState!.days;
                                  }
                                  _saveError = null;
                                  _dayWise = dayWise;
                                });
                              },
                      ),
                  ],
                ),
              if (_dayWise)
                DietPlanDaysEditor(
                  key: _daysKey,
                  initialDays: _dayDraft,
                  enabled: !_saving,
                  onInsertSavedMeal: mealLibrary
                      ? (planFoods) => pickSavedMealForPlan(context, planFoods)
                      : null,
                  onSaveMealToLibrary: mealLibrary
                      ? (meal) => savePlanMealToLibrary(context, ref, meal)
                      : null,
                  // US21: manual swaps from the dietitian's own exchange
                  // lists, only in day-wise plans.
                  onSwapFood: exchangeLists
                      ? (meal, label, planFoods) => swapFoodFromExchangeList(
                          context,
                          meal,
                          label,
                          planFoods,
                        )
                      : null,
                )
              else ...[
                if (_foods.isNotEmpty)
                  FutureBuilder<Map<String, FoodCatalogueItem>>(
                    future: _legacyCatalogue,
                    builder: (_, snapshot) => DietPlanPortions(
                      foods: _foods,
                      draftCatalogue: snapshot.data ?? const {},
                      enabled: !_saving,
                      onEdit: _changeAmount,
                      onRemove: (index) =>
                          setState(() => _foods.removeAt(index)),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _addFood,
                    icon: const Icon(Icons.add),
                    label: const Text('Add food'),
                  ),
                ),
              ],
              if (_saveError case final String error)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? 'Saving…' : 'Save plan'),
          ),
        ],
      ),
    );
  }
}
