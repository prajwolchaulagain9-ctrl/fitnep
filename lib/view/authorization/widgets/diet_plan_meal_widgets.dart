import 'package:flutter/material.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_conflicts.dart';

/// Reads a saved meal clock time, when one was set.
TimeOfDay? dietMealTime(String value) {
  final match = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$').firstMatch(value);
  if (match == null) return null;
  return TimeOfDay(hour: int.parse(match[1]!), minute: int.parse(match[2]!));
}

class DietPlanSchedule extends StatelessWidget {
  const DietPlanSchedule({
    required this.days,
    this.showAcknowledgements = false,
    super.key,
  });

  final List<DietPlanDay> days;
  final bool showAcknowledgements;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final day in days)
        if (day.meals.isNotEmpty)
          ExpansionTile(
            key: ValueKey(day.number),
            tilePadding: const EdgeInsets.symmetric(horizontal: 8),
            title: Text('Day ${day.number}'),
            subtitle: Text(
              '${day.meals.length} ${day.meals.length == 1 ? 'meal' : 'meals'}',
            ),
            children: [
              for (final meal in day.meals)
                ListTile(
                  title: Text(meal.type.label),
                  subtitle: DietPlanMealDetails(
                    meal: meal,
                    showAcknowledgements: showAcknowledgements,
                  ),
                ),
            ],
          ),
    ],
  );
}

class DietPlanMealDetails extends StatelessWidget {
  const DietPlanMealDetails({
    required this.meal,
    this.foodAction,
    this.hasFoodWarnings = false,
    this.showAcknowledgements = false,
    super.key,
  });

  final DietPlanMeal meal;
  final bool hasFoodWarnings;
  final Widget Function(String, String?)? foodAction;
  final bool showAcknowledgements;

  @override
  Widget build(BuildContext context) {
    final time = dietMealTime(meal.time)?.format(context);
    if (foodAction case final action?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (time != null) Text(time),
          for (final food in meal.foods) ...[
            Text('${food.name} · ${food.portion}'),
            action(food.name, food.portion),
          ],
          if (meal.notes.isNotEmpty) Text(meal.notes),
        ],
      );
    }
    final details = [
      ?time,
      for (final food in meal.foods) ...[
        '${food.name} · ${food.portion}',
        if (showAcknowledgements)
          for (final entry in food.acknowledgements.entries)
            '${dietPlanConflictLabel(entry.key)} acknowledged. ${entry.value}',
      ],
      if (hasFoodWarnings) 'Unacknowledged food warnings',
      if (meal.notes.isNotEmpty) meal.notes,
    ];
    return Text(details.join('\n'));
  }
}
