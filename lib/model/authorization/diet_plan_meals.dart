const dietPlanDayCount = 15;

List<List<Set<String>>> dietPlanMeals(Object? value) =>
    List.generate(dietPlanDayCount, (index) {
      final day = value is List && index < value.length ? value[index] : null;
      final meals = day is Map ? day['meals'] : null;
      return [
        if (meals is List)
          for (final meal in meals.whereType<Map>())
            if (meal['food_ids'] case final List ids)
              ids.whereType<String>().toSet(),
      ];
    });

Map<int, String> dietPlanDaySummaries(Map plan) {
  final names = <String, String>{
    if (plan['foods'] case final List foods)
      for (final food in foods.whereType<Map>())
        if (food case {'id': final String id, 'name': final String name})
          id: name,
  };
  final days = dietPlanMeals(plan['meal_days']);
  return {
    for (final (index, meals) in days.indexed)
      if (meals.isNotEmpty)
        index + 1: meals.indexed
            .map((entry) {
              final (mealIndex, ingredients) = entry;
              return 'Meal ${mealIndex + 1}: '
                  '${ingredients.map((id) => names[id] ?? id).join(', ')}';
            })
            .join('\n'),
  };
}
