import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/exchange_list.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/nutrition/exchange_lists.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../pages/exchange_list_details_page.dart'
    show ExchangeFoodRow, exchangeListDisclaimer;
import 'diet_plan_days_editor.dart' show PlanFoodSwap;
import 'food_catalogue_picker.dart' show showFoodAmountDialog;
import 'nutrition_form_dialog.dart';

/// The dietitian's choice in [ExchangeSwapDialog]: which food in the meal to
/// replace and which alternative from which list.
typedef ExchangeSwapChoice = ({
  int index,
  ExchangeList list,
  ExchangeAlternative alternative,
});

/// Lets the dietitian replace one food in [meal] with an alternative they
/// chose for an exchange list (US21). Nothing is calculated or suggested:
/// they pick the food, the list alternative and its portion, review the
/// change and confirm it. Returns null when they cancel at any step. The
/// exchange list is only read.
Future<PlanFoodSwap?> swapFoodFromExchangeList(
  BuildContext context,
  DietPlanMeal meal,
  String mealLabel,
  Map<String, DietPlanFood> planFoods,
) async {
  final choice = await showDialog<ExchangeSwapChoice>(
    context: context,
    builder: (_) => ExchangeSwapDialog(meal: meal),
  );
  if (choice == null || !context.mounted) return null;
  final DietPlanFood offered;
  try {
    offered = choice.alternative.toPlanFood(planFoods: planFoods);
  } on ExchangeUnitConflict catch (conflict) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('plan_exchange_conflict'),
        title: const Text('Cannot use this alternative'),
        content: Text(
          '“${conflict.foodName}” is measured in ${conflict.planUnit} in this '
          'plan but in ${conflict.listUnit} in “${choice.list.name}”. Add that '
          'food with Add food instead.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return null;
  }
  // The list's portion is a starting point; the dietitian can change it.
  if (!context.mounted) return null;
  final replacement = await showFoodAmountDialog(
    context,
    offered,
    allowScheduling: false,
  );
  if (replacement == null || !context.mounted) return null;
  final original = meal.foods[choice.index];
  final alreadyInMeal = meal.foods.indexed.any(
    (entry) =>
        entry.$1 != choice.index && entry.$2.foodId == replacement.foodId,
  );
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => _SwapReviewDialog(
      original: original,
      replacement: replacement,
      listName: choice.list.name,
      allergenTags: choice.alternative.allergenTags,
      mealLabel: mealLabel,
      alreadyInMeal: alreadyInMeal,
    ),
  );
  if (confirmed != true) return null;
  return (index: choice.index, food: replacement);
}

/// Steps 1 and 2: choose the food to replace, then an alternative from an
/// active list that contains it.
class ExchangeSwapDialog extends ConsumerStatefulWidget {
  const ExchangeSwapDialog({required this.meal, super.key});

  final DietPlanMeal meal;

  @override
  ConsumerState<ExchangeSwapDialog> createState() => _ExchangeSwapDialogState();
}

class _ExchangeSwapDialogState extends ConsumerState<ExchangeSwapDialog> {
  static const _filter = (status: ExchangeListStatus.active, group: null);
  final _search = TextEditingController();
  int? _foodIndex;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(exchangeListsProvider(_filter));
    final index = _foodIndex;
    return NutritionFormDialog(
      title: index == null ? 'Swap a food' : 'Choose an alternative',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          ...state.when(
            loading: () => [
              const FitLoadingState(label: 'Loading your exchange lists…'),
            ],
            error: (error, _) => [
              FitErrorState(
                key: const Key('plan_exchange_error'),
                title: 'Exchange lists unavailable',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your exchange lists',
                ),
                onRetry: () => ref.invalidate(exchangeListsProvider(_filter)),
              ),
            ],
            data: (collection) => index == null
                ? _foodStep(collection.lists)
                : _alternativeStep(collection.lists, index),
          ),
        ],
      ),
      actions: [
        if (index != null)
          TextButton(
            key: const Key('plan_exchange_back'),
            onPressed: () => setState(() {
              _foodIndex = null;
              _search.clear();
            }),
            child: const Text('Choose another food'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  List<Widget> _foodStep(List<ExchangeList> lists) {
    final theme = Theme.of(context);
    return [
      Text(
        'Choose the food to replace. Only foods in your active exchange lists '
        'can be swapped.',
        style: theme.textTheme.bodyMedium,
      ),
      for (final (index, food) in widget.meal.foods.indexed)
        Builder(
          builder: (context) {
            final count = lists.where((list) => list.containsFood(food.foodId));
            final available = count.isNotEmpty;
            return ExchangeFoodRow(
              key: Key('plan_exchange_food_$index'),
              food: food,
              onTap: available
                  ? () => setState(() => _foodIndex = index)
                  : null,
              note: !available
                  ? 'Not in any exchange list'
                  : count.length == 1
                  ? 'In 1 list'
                  : 'In ${count.length} lists',
            );
          },
        ),
    ];
  }

  List<Widget> _alternativeStep(List<ExchangeList> lists, int index) {
    final theme = Theme.of(context);
    final food = widget.meal.foods[index];
    final query = _search.text.trim().toLowerCase();
    bool matches(ExchangeList list) =>
        query.isEmpty ||
        list.name.toLowerCase().contains(query) ||
        list.alternatives.any(
          (alternative) => alternative.food.name.toLowerCase().contains(query),
        );
    final containing = [
      for (final list in lists)
        if (list.alternativesFor(food.foodId).isNotEmpty && matches(list)) list,
    ];
    return [
      Text(
        'Replacing ${food.name} · ${food.portionLabel}. Choose a different '
        'food from one of your lists. You can change its portion next.',
        style: theme.textTheme.bodyMedium,
      ),
      Text(exchangeListDisclaimer, style: theme.textTheme.bodySmall),
      TextField(
        key: const Key('plan_exchange_search'),
        controller: _search,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          labelText: 'Search lists',
          hintText: 'List or food name',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (_) => setState(() {}),
      ),
      if (containing.isEmpty)
        const FitEmptyState(
          key: Key('plan_exchange_empty'),
          icon: Icons.swap_horiz,
          title: 'No matching lists',
          message: 'Try another list or food name.',
        ),
      for (final list in containing) ...[
        Semantics(
          header: true,
          child: Text(list.name, style: theme.textTheme.titleSmall),
        ),
        Text(list.description, style: theme.textTheme.bodySmall),
        for (final alternative in list.alternativesFor(food.foodId))
          Semantics(
            onTapHint: 'use this alternative',
            child: ExchangeFoodRow(
              key: Key(
                'plan_exchange_alternative_${list.id}_'
                '${alternative.food.foodId}',
              ),
              food: alternative.food,
              allergenTags: alternative.allergenTags,
              onTap: () => Navigator.of(context).pop<ExchangeSwapChoice>((
                index: index,
                list: list,
                alternative: alternative,
              )),
            ),
          ),
      ],
    ];
  }
}

/// Step 4: the dietitian reviews the exact change and confirms it.
class _SwapReviewDialog extends StatelessWidget {
  const _SwapReviewDialog({
    required this.original,
    required this.replacement,
    required this.listName,
    required this.allergenTags,
    required this.mealLabel,
    required this.alreadyInMeal,
  });

  final DietPlanFood original;
  final DietPlanFood replacement;
  final String listName;
  final List<String> allergenTags;
  final String mealLabel;
  final bool alreadyInMeal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('plan_exchange_review'),
      title: const Text('Replace food?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text('Replace: ${original.name} · ${original.portionLabel}'),
            Text('With: ${replacement.name} · ${replacement.portionLabel}'),
            Text('From: $listName', style: theme.textTheme.bodySmall),
            Text('In: $mealLabel', style: theme.textTheme.bodySmall),
            if (allergenTags.isNotEmpty)
              Text('Contains: ${allergenTags.join(', ')}'),
            if (alreadyInMeal)
              Text(
                '${replacement.name} is already in this meal.',
                key: const Key('plan_exchange_already_in_meal'),
              ),
            Text(
              'You chose this alternative. Check the plan’s allergy warnings '
              'when you save.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('plan_exchange_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Replace'),
        ),
      ],
    );
  }
}
