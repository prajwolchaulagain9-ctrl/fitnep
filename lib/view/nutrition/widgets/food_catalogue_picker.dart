import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import 'custom_food_dialog.dart';
import 'nutrition_form_dialog.dart';

class FoodCataloguePicker extends ConsumerStatefulWidget {
  const FoodCataloguePicker({
    this.savedFoods = const {},
    this.initialSlot,
    this.replacing,
    super.key,
  });

  final Map<String, DietPlanFood> savedFoods;
  final DietPlanMealSlot? initialSlot;
  final DietPlanFood? replacing;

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
    _results = ref.read(foodCatalogueRepositoryProvider).search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _search() {
    _debounce?.cancel();
    setState(() {
      _pendingSearch = false;
      _results = ref.read(foodCatalogueRepositoryProvider).search(_query.text);
    });
  }

  void _scheduleSearch(String _) {
    _debounce?.cancel();
    setState(() => _pendingSearch = true);
    _debounce = Timer(const Duration(milliseconds: 250), _search);
  }

  Future<void> _choose(FoodCatalogueItem food) async {
    FocusScope.of(context).unfocus();
    final saved = widget.savedFoods[food.id];
    final unit = saved?.unit ?? food.standardPortionUnit;
    final current = unit == food.standardPortionUnit ? food.nutrition : null;
    final savedNutrition = saved?.nutrition;
    final canRefresh =
        savedNutrition?.isComplete == false && current?.isComplete == true;
    final nutrition = canRefresh ? current : savedNutrition ?? current;
    final replacing = widget.replacing;
    final item = await showFoodAmountDialog(
      context,
      DietPlanFood(
        foodId: food.id,
        name: saved?.name ?? food.name,
        unit: unit,
        amount: replacing?.foodId == food.id
            ? replacing!.amount
            : nutrition?.standardPortionSize ??
                  saved?.amount ??
                  food.standardPortionSize,
        nutrition: nutrition,
        refreshNutrition: canRefresh || saved?.refreshNutrition == true,
        slot: widget.initialSlot,
      ),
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
                  padding: const EdgeInsets.only(top: 12, bottom: 16),
                  child: Column(
                    spacing: 12,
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
                          IconButton(
                            tooltip: 'Add a custom food',
                            onPressed: _createCustom,
                            icon: const Icon(Icons.add),
                          ),
                          IconButton(
                            tooltip: 'Close catalogue',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      TextField(
                        controller: _query,
                        maxLength: 120,
                        textInputAction: TextInputAction.search,
                        onChanged: _scheduleSearch,
                        onSubmitted: (_) => _search(),
                        decoration: InputDecoration(
                          labelText: 'Search foods',
                          hintText: 'e.g. chiura, चिउरा, or beaten rice',
                          counterText: '',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _query.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    _query.clear();
                                    _search();
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 20),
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
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: CircularProgressIndicator(semanticsLabel: 'Searching foods'),
          ),
        ),
      );
    }
    if (snapshot.hasError) {
      return SliverToBoxAdapter(
        child: Column(
          spacing: 12,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                snapshot.error.toString(),
                textAlign: TextAlign.center,
              ),
            ),
            TextButton(onPressed: _search, child: const Text('Try again')),
          ],
        ),
      );
    }
    final foods = snapshot.data ?? const <FoodCatalogueItem>[];
    if (foods.isEmpty) {
      return SliverToBoxAdapter(
        child: Column(
          spacing: 12,
          children: [
            const Text(
              'No foods found. Try another name or spelling.',
              textAlign: TextAlign.center,
            ),
            FilledButton.tonalIcon(
              onPressed: _createCustom,
              icon: const Icon(Icons.add),
              label: const Text('Add custom food'),
            ),
          ],
        ),
      );
    }
    return SliverList.separated(
      key: ValueKey(_query.text.trim()),
      itemCount: foods.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, index) =>
          _FoodResult(food: foods[index], onTap: () => _choose(foods[index])),
    );
  }
}

class _FoodResult extends StatelessWidget {
  const _FoodResult({required this.food, required this.onTap});

  final FoodCatalogueItem food;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final portion = formatFoodNumber(food.standardPortionSize);
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    );
    String grams(double? amount, String label) => amount == null
        ? '$label unavailable'
        : '${formatFoodNumber(amount)} g $label';

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: shape,
      child: ListTile(
        shape: shape,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        title: Text(food.name, style: theme.textTheme.titleSmall),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            if (food.isCustom)
              Text(
                'Custom',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            Text('Per $portion ${food.standardPortionUnit}'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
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
            if (food.allergenTags.isNotEmpty)
              Text('Allergens: ${food.allergenTags.join(', ')}'),
          ],
        ),
        trailing: Icon(
          Icons.add_circle_outline,
          color: theme.colorScheme.primary,
        ),
        onTap: onTap,
      ),
    );
  }
}

Future<DietPlanFood?> showFoodAmountDialog(
  BuildContext context,
  DietPlanFood food, {
  Future<DietPlanFood?> Function(DietPlanMealSlot?)? pickReplacement,
}) {
  final form = GlobalKey<FormState>();
  var amount = food.amount;
  var day = food.slot?.day ?? 0;
  var meal = food.slot?.meal;
  return showDialog<DietPlanFood>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => NutritionFormDialog(
        title: food.name,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              TextFormField(
                initialValue: formatFoodNumber(amount),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Assigned amount',
                  suffixText: food.unit,
                ),
                validator: (value) {
                  final parsed = double.tryParse(value?.trim() ?? '');
                  if (parsed == null || !parsed.isFinite || parsed <= 0) {
                    return 'Enter an amount greater than zero.';
                  }
                  return null;
                },
                onSaved: (value) => amount = double.parse(value!.trim()),
              ),
              DropdownButtonFormField<int>(
                initialValue: day,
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
                onChanged: (value) => setState(() => day = value!),
              ),
              if (day != 0)
                DropdownButtonFormField<DietPlanMeal>(
                  initialValue: meal,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Meal'),
                  items: [
                    for (final option in DietPlanMeal.values)
                      DropdownMenuItem(
                        value: option,
                        child: Text(option.label),
                      ),
                  ],
                  onChanged: (value) => setState(() => meal = value),
                  validator: (value) => value == null ? 'Choose a meal.' : null,
                ),
            ],
          ),
        ),
        actions: [
          if (pickReplacement != null)
            TextButton(
              onPressed: () async {
                final replacement = await pickReplacement(
                  day == 0 || meal == null ? null : (day: day, meal: meal!),
                );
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
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.of(context).pop(
                DietPlanFood(
                  foodId: food.foodId,
                  name: food.name,
                  unit: food.unit,
                  amount: amount,
                  nutrition: food.nutrition,
                  refreshNutrition: food.refreshNutrition,
                  slot: day == 0 ? null : (day: day, meal: meal!),
                ),
              );
            },
            child: const Text('Use amount'),
          ),
        ],
      ),
    ),
  );
}
