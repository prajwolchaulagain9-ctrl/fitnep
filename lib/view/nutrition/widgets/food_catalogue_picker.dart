import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import 'custom_food_dialog.dart';
import 'nutrition_form_dialog.dart';
import '../../../repo/shared/friendly_error.dart';

/// The food catalogue in a dialog: search, then choose a food and its amount.
class FoodCataloguePicker extends ConsumerStatefulWidget {
  const FoodCataloguePicker({
    this.savedFoods = const {},
    this.initialSlot,
    this.replacing,
    this.allowScheduling = true,
    this.allowPreparation = false,
    this.hideNutrition = false,
    this.selectFoodOnly = false,
    this.excludedFoodId,
    this.onManageAlternatives,
    this.initialFoods,
    super.key,
  });

  final Map<String, DietPlanFood> savedFoods;
  final DietPlanMealSlot? initialSlot;
  final DietPlanFood? replacing;
  final bool allowScheduling;

  /// Offers an optional preparation note in the amount dialog.
  final bool allowPreparation;

  /// Hides calories, protein, carbohydrates and fat in the search results
  /// (US21 exchange lists, which never show nutrition). Off everywhere else.
  final bool hideNutrition;

  /// Returns a catalogue entry without asking for a diet-plan quantity.
  final bool selectFoodOnly;
  final String? excludedFoodId;
  final ValueChanged<FoodCatalogueItem>? onManageAlternatives;
  final Iterable<FoodCatalogueItem>? initialFoods;

  @override
  ConsumerState<FoodCataloguePicker> createState() =>
      _FoodCataloguePickerState();
}

class _FoodCataloguePickerState extends ConsumerState<FoodCataloguePicker> {
  final _query = TextEditingController();
  Timer? _debounce;
  late Future<List<FoodCatalogueItem>> _results;
  bool _pendingSearch = false;

  @override
  void initState() {
    super.initState();
    _results = _findFoods();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<List<FoodCatalogueItem>> _findFoods() {
    final starting = widget.initialFoods;
    if (_query.text.trim().isEmpty && starting != null) {
      return Future.value(starting.toList());
    }
    return ref.read(foodCatalogueRepositoryProvider).search(_query.text);
  }

  void _search() {
    _debounce?.cancel();
    setState(() {
      _pendingSearch = false;
      _results = _findFoods();
    });
  }

  void _scheduleSearch(String _) {
    _debounce?.cancel();
    setState(() => _pendingSearch = true);
    _debounce = Timer(const Duration(milliseconds: 250), _search);
  }

  Future<void> _choose(FoodCatalogueItem food) async {
    FocusScope.of(context).unfocus();
    if (widget.selectFoodOnly) {
      Navigator.of(context).pop(food);
      return;
    }
    final saved = widget.savedFoods[food.id];
    final unit = saved?.unit ?? food.standardPortionUnit;
    final current = unit == food.standardPortionUnit ? food.nutrition : null;
    final savedNutrition = saved?.nutrition;
    final canRefresh =
        savedNutrition?.isComplete == false && current?.isComplete == true;
    final nutrition = canRefresh ? current : savedNutrition ?? current;
    final replacing = widget.replacing;
    final amountText = replacing?.foodId == food.id
        ? replacing?.amountText
        : null;
    final item = await showFoodAmountDialog(
      context,
      DietPlanFood(
        foodId: food.id,
        name: saved?.name ?? food.name,
        unit: unit,
        amount: amountText == null
            ? (replacing?.foodId == food.id ? replacing?.amount : null) ??
                  nutrition?.standardPortionSize ??
                  saved?.amount ??
                  food.standardPortionSize
            : null,
        amountText: amountText,
        nutrition: nutrition,
        refreshNutrition: canRefresh || saved?.refreshNutrition == true,
        slot: widget.initialSlot,
        allergenTags: food.allergenTags,
        acknowledgements: saved?.acknowledgements ?? const {},
        preparation: replacing?.foodId == food.id
            ? replacing?.preparation
            : null,
      ),
      allowScheduling: widget.allowScheduling,
      allowPreparation: widget.allowPreparation,
    );
    if (item != null && mounted) Navigator.of(context).pop(item);
  }

  Future<void> _createCustom() async {
    FocusScope.of(context).unfocus();
    final food = await showDialog<FoodCatalogueItem>(
      context: context,
      builder: (_) => CustomFoodDialog(initialName: _query.text.trim()),
    );
    if (food == null || !mounted) return;
    _query.text = food.name;
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: NutritionFormDialog.inset,
      constraints: const BoxConstraints(
        maxWidth: NutritionFormDialog.maxWidth,
        maxHeight: 620,
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: NutritionFormDialog.maxWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: NutritionFormDialog.horizontalPadding,
          ),
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.md,
                    bottom: AppSpacing.lg,
                  ),
                  child: Column(
                    spacing: AppSpacing.md,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              header: true,
                              child: Text(
                                'Food catalogue',
                                style: theme.textTheme.titleLarge,
                              ),
                            ),
                          ),
                          if (!widget.selectFoodOnly)
                            IconButton(
                              tooltip: 'Add a custom food',
                              onPressed: _createCustom,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          IconButton(
                            tooltip: 'Close catalogue',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      FitSearchField(
                        label: 'Search foods',
                        hint: 'e.g. chiura, चिउरा, or beaten rice',
                        controller: _query,
                        onChanged: _scheduleSearch,
                        onSubmitted: (_) => _search(),
                        onClear: _search,
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xl),
                sliver: FutureBuilder<List<FoodCatalogueItem>>(
                  future: _results,
                  builder: (_, snapshot) => _resultsView(snapshot),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resultsView(AsyncSnapshot<List<FoodCatalogueItem>> snapshot) {
    if (_pendingSearch || snapshot.connectionState == ConnectionState.waiting) {
      return const SliverToBoxAdapter(
        child: FitLoadingState(label: 'Searching foods…'),
      );
    }
    if (snapshot.hasError) {
      return SliverToBoxAdapter(
        child: FitInlineError(
          message: friendlyErrorMessage(
            snapshot.error,
            action: 'load the food catalogue',
          ),
          onRetry: _search,
        ),
      );
    }
    final foods = (snapshot.data ?? const <FoodCatalogueItem>[])
        .where((food) => food.id != widget.excludedFoodId)
        .toList();
    if (foods.isEmpty) {
      return SliverToBoxAdapter(
        child: FitEmptyState(
          icon: Icons.search_off_rounded,
          title: 'No foods found',
          message: 'Try another name or spelling.',
          action: widget.selectFoodOnly
              ? null
              : OutlinedButton.icon(
                  onPressed: _createCustom,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add custom food'),
                ),
        ),
      );
    }
    return SliverList.separated(
      key: ValueKey(_query.text.trim()),
      itemCount: foods.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, index) => _FoodResult(
        food: foods[index],
        hideNutrition: widget.hideNutrition,
        onTap: () => _choose(foods[index]),
        selectFoodOnly: widget.selectFoodOnly,
        onManage: widget.onManageAlternatives == null
            ? null
            : () {
                FocusScope.of(context).unfocus();
                widget.onManageAlternatives!(foods[index]);
              },
      ),
    );
  }
}

class _FoodResult extends StatelessWidget {
  const _FoodResult({
    required this.food,
    required this.onTap,
    this.hideNutrition = false,
    this.selectFoodOnly = false,
    this.onManage,
  });

  final FoodCatalogueItem food;
  final VoidCallback onTap;
  final bool hideNutrition;
  final bool selectFoodOnly;
  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final portion = formatFoodNumber(food.standardPortionSize);
    String grams(double? amount, String label) => amount == null
        ? '$label unavailable'
        : '${formatFoodNumber(amount)} g $label';

    return FitPanelTile(
      title: food.name,
      details: [
        if (food.isCustom)
          Text(
            'Custom',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        if (hideNutrition)
          Text('Measured in ${food.standardPortionUnit}')
        else ...[
          Text('Per $portion ${food.standardPortionUnit}'),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            children: [
              Text(
                food.caloriesKcal == null
                    ? 'Calories unavailable'
                    : '${formatFoodNumber(food.caloriesKcal!)} kcal',
              ),
              Text(grams(food.proteinGrams, 'protein')),
              Text(grams(food.carbohydrateGrams, 'carbs')),
              Text(grams(food.fatGrams, 'fat')),
            ],
          ),
        ],
        if (food.allergenTags.isNotEmpty)
          Text('Allergens: ${food.allergenTags.join(', ')}'),
      ],
      trailing: onManage != null
          ? PopupMenuButton<String>(
              tooltip: 'Actions for ${food.name}',
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'manage',
                  child: Text('Manage alternatives'),
                ),
              ],
              onSelected: (_) => onManage!(),
            )
          : Icon(
              selectFoodOnly
                  ? Icons.chevron_right_rounded
                  : Icons.add_circle_outline_rounded,
              color: theme.colorScheme.primary,
            ),
      onTap: onTap,
    );
  }
}

/// Collects a food's quantity for a plan, either as a positive number in the
/// catalogue unit or as exact free text such as "50–60 gms", "2–3 pcs" or
/// "to taste". Only the active mode is submitted, so a food never carries both
/// [DietPlanFood.amount] and [DietPlanFood.amountText].
Future<DietPlanFood?> showFoodAmountDialog(
  BuildContext context,
  DietPlanFood food, {
  bool allowScheduling = true,
  bool allowPreparation = false,
  Future<DietPlanFood?> Function(DietPlanMealSlot?)? pickReplacement,
}) => showDialog<DietPlanFood>(
  context: context,
  builder: (_) => _FoodAmountDialog(
    food: food,
    allowScheduling: allowScheduling,
    allowPreparation: allowPreparation,
    pickReplacement: pickReplacement,
  ),
);

class _FoodAmountDialog extends StatefulWidget {
  const _FoodAmountDialog({
    required this.food,
    required this.allowScheduling,
    this.allowPreparation = false,
    this.pickReplacement,
  });

  final DietPlanFood food;
  final bool allowScheduling;

  /// Shows an optional preparation field (day-wise client plans).
  final bool allowPreparation;
  final Future<DietPlanFood?> Function(DietPlanMealSlot?)? pickReplacement;

  @override
  State<_FoodAmountDialog> createState() => _FoodAmountDialogState();
}

class _FoodAmountDialogState extends State<_FoodAmountDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.food.amount == null
        ? ''
        : formatFoodNumber(widget.food.amount!),
  );
  late final _quantity = TextEditingController(
    text: widget.food.amountText ?? '',
  );
  late final _preparation = TextEditingController(
    text: widget.food.preparation ?? '',
  );
  late bool _textMode = widget.food.amountText != null;
  late int _day = widget.food.slot?.day ?? 0;
  late DietPlanMeal? _meal = widget.food.slot?.meal;
  DietPlanMealSlot? get _slot =>
      _day == 0 || _meal == null ? null : (day: _day, meal: _meal!);

  @override
  void dispose() {
    _amount.dispose();
    _quantity.dispose();
    _preparation.dispose();
    super.dispose();
  }

  String? _validateAmount(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      return 'Enter an amount greater than zero.';
    }
    return null;
  }

  String? _validateQuantity(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Enter a quantity.';
    if (text.length > DietPlanFood.maxAmountTextLength) {
      return 'Use up to ${DietPlanFood.maxAmountTextLength} characters.';
    }
    if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(text)) {
      return 'Remove line breaks or control characters.';
    }
    return null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final preparation = _preparation.text.trim();
    final quantity = widget.food.withPortion(
      amount: _textMode ? null : double.parse(_amount.text.trim()),
      amountText: _textMode ? _quantity.text.trim() : null,
      slot: _slot,
      preparation: widget.allowPreparation
          ? (preparation.isEmpty ? null : preparation)
          : widget.food.preparation,
    );
    Navigator.of(context).pop(quantity);
  }

  @override
  Widget build(BuildContext context) {
    return NutritionFormDialog(
      title: widget.food.name,
      content: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                label: 'Quantity mode',
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Amount')),
                    ButtonSegment(value: true, label: Text('Free text')),
                  ],
                  selected: {_textMode},
                  onSelectionChanged: (selection) =>
                      setState(() => _textMode = selection.single),
                ),
              ),
            ),
            if (_textMode)
              TextFormField(
                controller: _quantity,
                maxLength: DietPlanFood.maxAmountTextLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Quantity',
                  hintText: 'e.g. 50–60 gms, 2–3 pcs, to taste',
                ),
                validator: _validateQuantity,
              )
            else
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Assigned amount',
                  suffixText: widget.food.unit,
                ),
                validator: _validateAmount,
              ),
            if (widget.allowPreparation)
              TextFormField(
                key: const Key('food_amount_preparation'),
                controller: _preparation,
                maxLength: DietPlanFood.maxPreparationLength,
                minLines: 1,
                maxLines: 3,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Preparation instructions (optional)',
                  hintText: 'e.g. Soaked for 10 minutes',
                ),
                validator: (value) =>
                    RegExp(r'[\x00-\x1F\x7F]').hasMatch(value ?? '')
                    ? 'Remove line breaks or control characters.'
                    : null,
              ),
            if (widget.allowScheduling)
              DropdownButtonFormField<int>(
                initialValue: _day,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Plan day'),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Unscheduled')),
                  for (
                    var number = 1;
                    number <= DietPlanFood.dayCount;
                    number++
                  )
                    DropdownMenuItem(value: number, child: Text('Day $number')),
                ],
                onChanged: (value) => setState(() => _day = value!),
              ),
            if (widget.allowScheduling && _day != 0)
              DropdownButtonFormField<DietPlanMeal>(
                initialValue: _meal,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Meal'),
                items: [
                  for (final option in DietPlanMeal.values)
                    DropdownMenuItem(value: option, child: Text(option.label)),
                ],
                onChanged: (value) => setState(() => _meal = value),
                validator: (value) => value == null ? 'Choose a meal.' : null,
              ),
          ],
        ),
      ),
      actions: [
        if (widget.pickReplacement case final pickReplacement?)
          TextButton(
            onPressed: () async {
              final replacement = await pickReplacement(_slot);
              if (context.mounted && replacement != null) {
                Navigator.of(context).pop(replacement);
              }
            },
            child: const Text('Replace food'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Use amount')),
      ],
    );
  }
}

Future<FoodCatalogueItem?> pickAlternativeCatalogueFood(
  BuildContext context, {
  String? excludedFoodId,
  Iterable<FoodCatalogueItem>? initialFoods,
}) => showDialog<FoodCatalogueItem>(
  context: context,
  builder: (_) => FoodCataloguePicker(
    selectFoodOnly: true,
    excludedFoodId: excludedFoodId,
    initialFoods: initialFoods,
  ),
);
