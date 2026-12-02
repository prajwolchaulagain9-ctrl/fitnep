import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_food.dart';
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import 'custom_food_dialog.dart';

class FoodCataloguePicker extends ConsumerStatefulWidget {
  const FoodCataloguePicker({super.key});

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
    final item = await showFoodAmountDialog(
      context,
      DietPlanFood(
        foodId: food.id,
        name: food.name,
        unit: food.standardPortionUnit,
        amount: food.standardPortionSize,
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Food catalogue',
                    style: theme.textTheme.titleLarge,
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
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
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
          ),
          Expanded(
            child: FutureBuilder<List<FoodCatalogueItem>>(
              future: _results,
              builder: (context, snapshot) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.center,
                  children: [
                    for (final child in previous)
                      IgnorePointer(child: ExcludeSemantics(child: child)),
                    ?current,
                  ],
                ),
                child: _resultsView(snapshot),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultsView(AsyncSnapshot<List<FoodCatalogueItem>> snapshot) {
    if (_pendingSearch || snapshot.connectionState == ConnectionState.waiting) {
      return const Center(
        key: ValueKey('catalogue-loading'),
        child: CircularProgressIndicator(semanticsLabel: 'Searching foods'),
      );
    }
    if (snapshot.hasError) {
      return ListView(
        key: const ValueKey('catalogue-error'),
        padding: const EdgeInsets.all(16),
        children: [
          Text(snapshot.error.toString(), textAlign: TextAlign.center),
          Center(
            child: TextButton(
              onPressed: _search,
              child: const Text('Try again'),
            ),
          ),
        ],
      );
    }
    final foods = snapshot.data ?? const <FoodCatalogueItem>[];
    if (foods.isEmpty) {
      return SingleChildScrollView(
        key: const ValueKey('catalogue-empty'),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No foods found. Try another name or spelling.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _createCustom,
              icon: const Icon(Icons.add),
              label: const Text('Add custom food'),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      key: ValueKey(_query.text.trim()),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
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
    String grams(double? amount, String label) => amount == null
        ? '$label unavailable'
        : '${formatFoodNumber(amount)} g $label';

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(food.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (food.isCustom)
              Text(
                'Custom',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            Text('Per $portion ${food.standardPortionUnit}'),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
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
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Allergens: ${food.allergenTags.join(', ')}'),
              ),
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
  DietPlanFood food,
) {
  final form = GlobalKey<FormState>();
  var amount = food.amount;
  return showDialog<DietPlanFood>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(food.name),
      content: Form(
        key: form,
        child: TextFormField(
          initialValue: formatFoodNumber(amount),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
      ),
      actions: [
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
              ),
            );
          },
          child: const Text('Use amount'),
        ),
      ],
    ),
  );
}
