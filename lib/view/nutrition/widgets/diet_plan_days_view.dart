import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_nutrition.dart';
import 'diet_plan_nutrition_summary.dart';
import '../../authorization/widgets/diet_plan_meal_widgets.dart'
    show dietMealTime;
import 'diet_plan_portions.dart';

/// Read-only, ordered presentation of a structured diet plan.
///
/// Day numbers come from list order, meal headings are free text and every
/// meal uses the existing [DietPlanPortions] food renderer.
class DietPlanDaysView extends StatelessWidget {
  const DietPlanDaysView({
    required this.days,
    this.showFoodSource = false,
    super.key,
  });

  final List<DietPlanDay> days;

  /// For dietitians and staff: labels manually added foods and where each
  /// food's nutrition comes from. Clients see foods and preparation only.
  final bool showFoodSource;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (index, day) in days.indexed)
          DietPlanDayView(
            day: day,
            number: index + 1,
            showFoodSource: showFoodSource,
          ),
      ],
    );
  }
}

class DietPlanDayView extends StatelessWidget {
  const DietPlanDayView({
    required this.day,
    this.number,
    this.showFoodSource = false,
    super.key,
  });

  final DietPlanDay day;
  final int? number;
  final bool showFoodSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nutrition = day.nutrition;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          if (number case final dayNumber?)
            Semantics(
              header: true,
              child: Text(
                'Day $dayNumber',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (day.meals.any((meal) => meal.foods.isNotEmpty))
            DietPlanNutritionSummary(
              title: 'Daily nutrition',
              total: nutrition.total,
              isDaily: true,
            ),
          for (final (index, meal) in day.meals.indexed)
            DietPlanMealView(
              meal: meal,
              nutrition: meal.foods.isEmpty
                  ? null
                  : nutrition.meals[index].total,
              showFoodSource: showFoodSource,
            ),
        ],
      ),
    );
  }
}

class DietPlanMealView extends StatelessWidget {
  const DietPlanMealView({
    required this.meal,
    this.nutrition,
    this.showFoodSource = false,
    super.key,
  });

  final DietPlanMeal meal;
  final NutritionTotal? nutrition;

  /// For dietitians and staff: where each food's nutrition comes from.
  final bool showFoodSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          header: true,
          child: Text(
            meal.title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (dietMealTime(meal.time ?? '')?.format(context) case final time?)
          Row(
            spacing: 6,
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              Text('$time (Nepal time)', style: theme.textTheme.bodySmall),
            ],
          ),
        if (meal.note case final note?)
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        if (nutrition case final total?)
          DietPlanNutritionSummary(title: 'Meal nutrition', total: total),
        if (meal.foods.isNotEmpty)
          DietPlanPortions(
            foods: meal.foods,
            showHeader: false,
            showFoodSource: showFoodSource,
          ),
      ],
    );
  }
}
