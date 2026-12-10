import 'package:flutter/material.dart';

import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_nutrition.dart';
import 'diet_plan_nutrition_summary.dart';
import 'diet_plan_portions.dart';

/// Read-only, ordered presentation of a structured diet plan.
///
/// Day numbers come from list order, meal headings are free text and every
/// meal uses the existing [DietPlanPortions] food renderer.
class DietPlanDaysView extends StatelessWidget {
  const DietPlanDaysView({required this.days, super.key});

  final List<DietPlanDay> days;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (index, day) in days.indexed)
          DietPlanDayView(day: day, number: index + 1),
      ],
    );
  }
}

class DietPlanDayView extends StatelessWidget {
  const DietPlanDayView({required this.day, this.number, super.key});

  final DietPlanDay day;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
              total: NutritionTotal.fromFoods(
                day.meals.expand((meal) => meal.foods),
              ),
              isDaily: true,
            ),
          for (final meal in day.meals) _MealSection(meal: meal),
        ],
      ),
    );
  }
}

class _MealSection extends StatelessWidget {
  const _MealSection({required this.meal});

  final DietPlanMeal meal;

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
        if (meal.note case final note?)
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        if (meal.foods.isNotEmpty) ...[
          DietPlanNutritionSummary(
            title: 'Meal nutrition',
            total: NutritionTotal.fromFoods(meal.foods),
          ),
          DietPlanPortions(foods: meal.foods, showHeader: false),
        ],
      ],
    );
  }
}
