import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/diet_plan_conflicts.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../routes/route_access_gate.dart';
import 'diet_plan_days_editor.dart';
import 'diet_plan_portions.dart';
import 'exchange_substitution.dart';
import 'food_catalogue_picker.dart';
import 'nutrition_form_dialog.dart';
import 'plan_changes_requested.dart';
import 'plan_meal_library_actions.dart';

const createNewPlanTitle = 'Create New Plan';

class DietPlanEditor extends ConsumerStatefulWidget {
  const DietPlanEditor({
    required this.plan,
    required this.onSave,
    this.revisionContext,
    this.clientId,
    this.viewerId,
    super.key,
  });

  final Map<String, dynamic>? plan;
  final ReturnedPlanRevisionContext? revisionContext;
  final Future<String?> Function(Map<String, dynamic>) onSave;
  final String? clientId;
  final String? viewerId;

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
  late bool _dayWise;
  late List<DietPlanDay> _dayDraft;
  Future<Map<String, FoodCatalogueItem>>? _catalogue;

  bool _saving = false;
  String? _saveError;

  bool get _canCheckIntake =>
      widget.clientId != null && widget.viewerId != null;

  @override
  void initState() {
    super.initState();
    _dayWise =
        widget.plan == null ||
        DietPlanDay.isCatalogueDays(widget.plan?['days']);
    _dayDraft = DietPlanDay.readList(widget.plan?['days']);
    final dayFoods = [
      for (final day in _dayDraft)
        for (final meal in day.meals) ...meal.foods,
    ];
    final needsCatalogue =
        _savedFoods.any((food) => food.nutrition == null) ||
        (_canCheckIntake &&
            [
              ..._savedFoods,
              ...dayFoods,
            ].any((food) => food.allergenTags.isEmpty));
    if (needsCatalogue) {
      _catalogue = ref
          .read(foodCatalogueRepositoryProvider)
          .search('')
          .then((foods) => {for (final food in foods) food.id: food});
    }
  }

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
          allergenTags: food.allergenTags.isNotEmpty
              ? food.allergenTags
              : portion.allergenTags,
          acknowledgements: portion.acknowledgements,
        );
      }
    });
  }

  List<String> _tagsFor(
    DietPlanFood food,
    Map<String, FoodCatalogueItem> catalogue,
  ) => food.allergenTags.isNotEmpty
      ? food.allergenTags
      : catalogue[food.foodId]?.allergenTags ?? const [];

  Map<String, String> _conflictsFor(
    DietPlanFood food,
    DietPlanChecks checks,
    Map<String, FoodCatalogueItem> catalogue,
  ) => checks.structuredConflicts(
    foodId: food.foodId,
    name: food.name,
    allergenTags: _tagsFor(food, catalogue),
  );

  DietPlanPortionWarning? _flatWarning(
    int index,
    DietPlanChecks checks,
    Map<String, FoodCatalogueItem> catalogue,
  ) {
    final food = _foods[index];
    final conflicts = _conflictsFor(food, checks, catalogue);
    if (conflicts.isEmpty) return null;
    final pending = {
      for (final entry in conflicts.entries)
        if ((food.acknowledgements[entry.key] ?? '').trim().isEmpty)
          entry.key: entry.value,
    };
    final slot = food.slot;
    final scope = slot == null ? '' : 'Day ${slot.day}, ${slot.meal.label}: ';
    final shown = pending.isEmpty ? conflicts : pending;
    return DietPlanPortionWarning(
      messages: [
        for (final label in shown.values) '$scope${food.name} - $label',
      ],
      acknowledged: pending.isEmpty,
      onAcknowledge: pending.isEmpty
          ? null
          : () => _acknowledgeFlatFood(index, checks, catalogue),
    );
  }

  Future<void> _acknowledgeFlatFood(
    int index,
    DietPlanChecks checks,
    Map<String, FoodCatalogueItem> catalogue,
  ) async {
    final food = _foods[index];
    final pending = {
      for (final entry in _conflictsFor(food, checks, catalogue).entries)
        if ((food.acknowledgements[entry.key] ?? '').trim().isEmpty)
          entry.key: entry.value,
    };
    if (pending.isEmpty) return;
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
      _foods[index] = food.withAcknowledgements(updated);
    });
  }

  List<Map<String, Object>> _acknowledgementPayload(
    Iterable<DietPlanFood> foods,
  ) {
    final seen = <String>{};
    return [
      for (final food in foods)
        for (final entry in food.acknowledgements.entries)
          if (entry.value.trim().isNotEmpty &&
              seen.add('${food.foodId}\u0000${entry.key}'))
            {
              'food_id': food.foodId,
              'conflict': entry.key,
              'reason': entry.value.trim(),
            },
    ];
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
    final acknowledgements = _acknowledgementPayload(
      dayEditor != null
          ? [
              for (final day in dayEditor.days)
                for (final meal in day.meals) ...meal.foods,
            ]
          : _foods,
    );
    final error = await widget.onSave({
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      if (dayEditor != null)
        'days': dayEditor.days.map((day) => day.toJson()).toList()
      else if (_foods.isNotEmpty || widget.plan?['food_items'] != null)
        'food_items': _foods.map((food) => food.toSelection()).toList(),
      if (acknowledgements.isNotEmpty)
        'food_acknowledgements': acknowledgements,
    });
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveError = error;
    });
    if (error == null) Navigator.of(context).pop(true);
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
    final AsyncValue<ClientIntake>? intake = _canCheckIntake
        ? ref.watch(
            clientIntakeProvider((
              clientId: widget.clientId!,
              viewerId: widget.viewerId!,
            )),
          )
        : null;
    final checks = DietPlanChecks(intake?.asData?.value);
    return PopScope(
      canPop: !_saving,
      child: NutritionFormDialog(
        title: widget.plan == null ? createNewPlanTitle : 'Edit diet plan',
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
              FutureBuilder<Map<String, FoodCatalogueItem>>(
                future: _catalogue,
                builder: (context, snapshot) {
                  final catalogue =
                      snapshot.data ?? const <String, FoodCatalogueItem>{};
                  if (_dayWise) {
                    return DietPlanDaysEditor(
                      key: _daysKey,
                      initialDays: _dayDraft,
                      enabled: !_saving,
                      conflictsFor: _canCheckIntake
                          ? (food) => _conflictsFor(food, checks, catalogue)
                          : null,
                      onInsertSavedMeal: mealLibrary
                          ? (planFoods) =>
                                pickSavedMealForPlan(context, planFoods)
                          : null,
                      onSaveMealToLibrary: mealLibrary
                          ? (meal) => savePlanMealToLibrary(context, ref, meal)
                          : null,
                      // US21: manual swaps from the dietitian's own exchange
                      // lists, only in day-wise plans.
                      onSwapFood: exchangeLists
                          ? (meal, label, planFoods) =>
                                swapFoodFromExchangeList(
                                  context,
                                  meal,
                                  label,
                                  planFoods,
                                )
                          : null,
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      if (_foods.isNotEmpty)
                        DietPlanPortions(
                          foods: _foods,
                          draftCatalogue: catalogue,
                          enabled: !_saving,
                          onEdit: _changeAmount,
                          onRemove: (index) =>
                              setState(() => _foods.removeAt(index)),
                          warningFor: _canCheckIntake
                              ? (index) =>
                                    _flatWarning(index, checks, catalogue)
                              : null,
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
                  );
                },
              ),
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
