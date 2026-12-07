import '../authorization/diet_plan.dart' as timed;
import '../authorization/diet_plan_meals.dart';
import '../nutrition/diet_plan_day.dart' as named;
import '../nutrition/diet_plan_food.dart' as catalogue;
import '../shared/nepal_time.dart';

typedef ClientMeal = ({
  String name,
  String? time,
  List<({String name, String? portion})> foods,
});

final _mealTime = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');

List<ClientMeal> clientMealsForDate(
  List<Map<String, dynamic>> plans,
  DateTime date,
) {
  Map<String, dynamic>? activePlan;
  DateTime? latestStart;
  for (final plan in plans) {
    if (plan['status'] != 'published') continue;
    final start =
        DateTime.tryParse(plan['published_at'] as String? ?? '') ??
        DateTime.tryParse(plan['created_at'] as String? ?? '');
    if (start == null ||
        start.isAfter(date) ||
        (latestStart != null && !start.isAfter(latestStart))) {
      continue;
    }
    activePlan = plan;
    latestStart = start;
  }
  if (activePlan == null || latestStart == null) return [];

  final dayIndex = _nepalDate(date).difference(_nepalDate(latestStart)).inDays;
  final days = activePlan['days'];
  if (named.DietPlanDay.isCatalogueDays(days)) {
    final schedule = named.DietPlanDay.readList(days);
    if (dayIndex >= schedule.length) return [];
    return [
      for (final meal in schedule[dayIndex].meals)
        _catalogueMeal(meal.title, meal.foods),
    ];
  }
  if (days == null) return _legacyMeals(activePlan, dayIndex);

  final day = timed.DietPlanDay.fromJson(days)
      .where((day) => day.number == dayIndex + 1)
      .firstOrNull;
  final meals = [...?day?.meals]
    ..sort((left, right) => left.time.compareTo(right.time));
  if (meals.any((meal) => !_mealTime.hasMatch(meal.time))) {
    throw const FormatException('Invalid meal time.');
  }
  return [
    for (final meal in meals)
      (
        name: meal.type.label,
        time: meal.time,
        foods: [
          for (final food in meal.foods)
            (name: food.name, portion: food.portion),
        ],
      ),
  ];
}

List<ClientMeal> _legacyMeals(Map<String, dynamic> plan, int dayIndex) {
  final scheduledFoods = catalogue.DietPlanFood.readList(plan['food_items'])
      .where((food) => food.slot?.day == dayIndex + 1);
  if (scheduledFoods.isNotEmpty) {
    return [
      for (final meal in catalogue.DietPlanMeal.values)
        if (scheduledFoods.where((food) => food.slot?.meal == meal)
            case final foods when foods.isNotEmpty)
          _catalogueMeal(meal.label, foods),
    ];
  }
  final days = dietPlanMeals(plan['meal_days']);
  if (dayIndex >= days.length || days[dayIndex].isEmpty) return [];
  final names = <String, String>{
    if (plan['foods'] case final List foods)
      for (final food in foods.whereType<Map>())
        if (food case {'id': final String id, 'name': final String name})
          id: name,
  };
  return [
    for (final (index, ids) in days[dayIndex].indexed)
      (
        name: 'Meal ${index + 1}',
        time: null,
        foods: [for (final id in ids) (name: names[id] ?? id, portion: null)],
      ),
  ];
}

ClientMeal _catalogueMeal(
  String name,
  Iterable<catalogue.DietPlanFood> foods,
) => (
  name: name,
  time: null,
  foods: [
    for (final food in foods) (name: food.name, portion: food.portionLabel),
  ],
);

DateTime _nepalDate(DateTime instant) {
  final date = nepalWallClock(instant);
  return DateTime.utc(date.year, date.month, date.day);
}
