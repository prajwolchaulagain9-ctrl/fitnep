import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/day_plan_food_checks.dart';
import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../model/nutrition/plan_food_reasons.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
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

  /// The food catalogue by exact food ID: current allergen tags for the
  /// client's food checks, and nutrition for older foods saved without it.
  /// Loaded once, when the plan needs either.
  Map<String, FoodCatalogueItem>? _catalogue;
  bool _catalogueLoading = false;
  bool _catalogueFailed = false;

  bool _saving = false;
  String? _saveError;

  /// Food checks against the client's intake, or null until it has loaded.
  DayPlanFoodChecks? _checks;

  bool get _canCheckIntake =>
      widget.clientId != null && widget.viewerId != null;

  @override
  void initState() {
    super.initState();
    _dayWise =
        widget.plan == null ||
        DietPlanDay.isCatalogueDays(widget.plan?['days']);
    _dayDraft = DietPlanDay.readList(widget.plan?['days']);
    if (_savedFoods.any((food) => food.nutrition == null) ||
        (_canCheckIntake && _planFoods.any(_usesCatalogueTags))) {
      _catalogueLoading = true;
      _fetchCatalogue();
    }
    if (_canCheckIntake) {
      // The build watches the same provider, so it needs no setState here.
      ref.listenManual(clientIntakeProvider(_intakeKey), (_, intake) {
        _checks = switch (intake.asData) {
          AsyncData(:final value) => DayPlanFoodChecks(value),
          null => null,
        };
        _shareAcknowledgements();
      }, fireImmediately: true);
    }
  }

  ({String clientId, String viewerId}) get _intakeKey =>
      (clientId: widget.clientId!, viewerId: widget.viewerId!);

  List<DietPlanFood> get _planFoods => _dayWise
      ? [
          for (final day in _daysKey.currentState?.days ?? _dayDraft)
            for (final meal in day.meals) ...meal.foods,
        ]
      : _foods;

  /// Manual and custom foods never use catalogue tags: the server keeps
  /// their own stored tags.
  static bool _usesCatalogueTags(DietPlanFood food) =>
      !food.isManual && !food.isCustom;

  void _loadCatalogue() {
    if (_catalogueLoading) return;
    setState(() {
      _catalogueLoading = true;
      _catalogueFailed = false;
    });
    _fetchCatalogue();
  }

  Future<void> _fetchCatalogue() async {
    try {
      final foods = await ref.read(foodCatalogueRepositoryProvider).search('');
      if (!mounted) return;
      setState(() {
        _catalogue = {for (final food in foods) food.id: food};
        _catalogueLoading = false;
        _shareAcknowledgements();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _catalogueFailed = true;
        _catalogueLoading = false;
      });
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
        _foods.add(_reasons.entered(food));
      } else {
        _foods[index] = _reasons.entered(food, previous: _foods[index]);
      }
      if (food.refreshNutrition) _refreshPortions(food);
      _shareAcknowledgements();
    });
  }

  /// Gives every other use of [food] its refreshed catalogue details.
  void _refreshPortions(DietPlanFood food) {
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
  }

  /// The server's conflict IDs for this food (English, Nepali and romanised
  /// allergy names). As on the server (`planFoodAllergenTags`), the
  /// catalogue's current tags come first. The saved tags are used for a food
  /// the catalogue no longer lists, and until the catalogue has loaded.
  Map<String, String> _conflictsFor(
    DietPlanFood food,
    DayPlanFoodChecks checks,
  ) {
    if (!_usesCatalogueTags(food)) return checks.conflicts(food);
    if (_catalogue == null && !_catalogueLoading && !_catalogueFailed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadCatalogue();
      });
    }
    return checks.conflicts(
      food,
      allergenTags: _catalogue?[food.foodId]?.allergenTags,
    );
  }

  /// Whether the tags [_conflictsFor] uses for this food are known: the current
  /// catalogue lists it, or has loaded without it and the food has saved tags.
  bool _tagsConfirmed(DietPlanFood food) {
    if (!_usesCatalogueTags(food)) return true;
    final catalogue = _catalogue;
    return catalogue != null &&
        (catalogue.containsKey(food.foodId) || food.allergenTags.isNotEmpty);
  }

  /// Catalogue foods whose allergen tags could not be confirmed: the
  /// catalogue is still loading or failed, or it no longer lists a food that
  /// has no saved tags to fall back on.
  List<String> get _unconfirmedFoodNames {
    final catalogue = _catalogue;
    return {
      for (final food in _planFoods.where(_usesCatalogueTags))
        if (catalogue == null ||
            food.allergenTags.isEmpty && !catalogue.containsKey(food.foodId))
          food.name,
    }.toList();
  }

  PlanFoodReasons get _reasons {
    final checks = _checks;
    return PlanFoodReasons(
      conflictsFor: checks == null
          ? null
          : (food) => _conflictsFor(food, checks),
      confirmed: _conflictsConfirmed,
    );
  }

  bool _conflictsConfirmed(DietPlanFood food) =>
      _checks != null && _tagsConfirmed(food);

  /// Updates a flat plan's written reasons by the rules in [PlanFoodReasons].
  /// Runs after every change to the foods or their conflicts, never while
  /// building.
  void _shareAcknowledgements() =>
      _foods.setAll(0, _reasons.share([..._foods]));

  DietPlanPortionWarning? _flatWarning(int index, DayPlanFoodChecks checks) {
    final food = _foods[index];
    final conflicts = _conflictsFor(food, checks);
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
          : () => _acknowledgeFlatFood(index, checks),
    );
  }

  Future<void> _acknowledgeFlatFood(int index, DayPlanFoodChecks checks) async {
    final food = _foods[index];
    final pending = {
      for (final entry in _conflictsFor(food, checks).entries)
        if ((food.acknowledgements[entry.key] ?? '').trim().isEmpty)
          entry.key: entry.value,
    };
    if (pending.isEmpty) return;
    final uses = _reasons.uses(food, pending, [
      for (final (row, other) in _foods.indexed)
        if (row != index) other,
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
      final current = _foods[index];
      _foods[index] = current.withAcknowledgements({
        ...current.acknowledgements,
        for (final key in pending.keys) key: reason,
      });
      _shareAcknowledgements();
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
    if (_canCheckIntake) ref.watch(clientIntakeProvider(_intakeKey));
    final checks = _checks ?? DayPlanFoodChecks(null);
    final unconfirmed = checks.hasAllergies || checks.hasRestrictions
        ? _unconfirmedFoodNames
        : const <String>[];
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
              if (unconfirmed.isNotEmpty)
                _UnconfirmedTagsNotice(
                  names: unconfirmed,
                  loading: _catalogueLoading,
                  failed: _catalogueFailed,
                  onRetry: _loadCatalogue,
                ),
              Builder(
                builder: (context) {
                  if (_dayWise) {
                    return DietPlanDaysEditor(
                      key: _daysKey,
                      initialDays: _dayDraft,
                      enabled: !_saving,
                      conflictsFor: _canCheckIntake
                          ? (food) => _conflictsFor(food, checks)
                          : null,
                      conflictsConfirmed: _conflictsConfirmed,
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
                          draftCatalogue: _catalogue ?? const {},
                          enabled: !_saving,
                          onEdit: _changeAmount,
                          onRemove: (index) =>
                              setState(() => _foods.removeAt(index)),
                          warningFor: _canCheckIntake
                              ? (index) => _flatWarning(index, checks)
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

/// Says that warnings may be incomplete because the current catalogue tags of
/// [names] are not known.
class _UnconfirmedTagsNotice extends StatelessWidget {
  const _UnconfirmedTagsNotice({
    required this.names,
    required this.loading,
    required this.failed,
    required this.onRetry,
  });

  final List<String> names;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final one = names.length == 1;
    final listed = names.length <= 3
        ? names.join(', ')
        : '${names.take(3).join(', ')} and ${names.length - 3} more';
    final reason = failed
        ? 'the food catalogue could not be loaded, so '
              '${one ? 'its' : 'their'} current allergens are not known'
        : 'the FitNep catalogue no longer lists '
              '${one ? 'this food' : 'these foods'}, so '
              '${one ? 'its' : 'their'} allergens are not known';
    return FitCard(
      key: const Key('plan_editor_tags_unconfirmed'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          const IconBadge(
            icon: Icons.warning_amber_rounded,
            tone: FitTone.info,
            size: 36,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  loading
                      ? 'Checking the FitNep catalogue for the current '
                            'allergens of these foods…'
                      : 'Allergy and dietary warnings may be incomplete for '
                            '$listed: $reason. Check ${one ? 'it' : 'them'} '
                            'against the client’s intake. The server checks '
                            'again when the plan is submitted.',
                ),
                if (failed)
                  TextButton(
                    key: const Key('plan_editor_tags_retry'),
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
