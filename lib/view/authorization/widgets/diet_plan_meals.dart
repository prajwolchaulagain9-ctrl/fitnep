import 'package:flutter/material.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_conflicts.dart';

TimeOfDay dietMealTime(String value) => TimeOfDay(
  hour: int.parse(value.substring(0, 2)),
  minute: int.parse(value.substring(3)),
);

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
    this.hasFoodWarnings = false,
    this.showAcknowledgements = false,
    super.key,
  });

  final DietPlanMeal meal;
  final bool hasFoodWarnings;
  final bool showAcknowledgements;

  @override
  Widget build(BuildContext context) {
    final time = dietMealTime(meal.time).format(context);
    final details = [
      time,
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
