import '../authorization/diet_plan.dart' as timed;
import '../authorization/diet_plan_meals.dart';
import '../nutrition/diet_plan_day.dart' as named;
import '../nutrition/diet_plan_food.dart' as catalogue;

enum ClientMealStatus {
  pending('Pending'),
  logged('Logged'),
  skipped('Skipped');

  const ClientMealStatus(this.label);
  final String label;

  static ClientMealStatus readSaved(Object? value) => switch (value) {
    'logged' => logged,
    'skipped' => skipped,
    _ => throw const FormatException('Invalid saved meal status.'),
  };
}

typedef ClientMeal = ({
  String key,
  String name,
  String? time,
  List<({String name, String? portion})> foods,
});

typedef ClientMealDay = ({
  String planId,
  int version,
  String date,
  List<ClientMeal> meals,
  Map<String, ClientMealStatus> statuses,
});

typedef ClientMealSchedule = ({
  String? date,
  String? today,
  ({String start, String end})? period,
  int? planDay,
  bool startUnavailable,
  bool planNotStarted,
  ClientMealDay? day,
});

ClientMealSchedule clientMealScheduleFromJson(Map<String, dynamic> json) {
  final date = json['scheduled_date'] as String?;
  final period = json['plan_period'] as Map<String, dynamic>?;
  return (
    date: date,
    today: json['today'] as String? ?? date,
    period: period == null
        ? null
        : (start: period['start'] as String, end: period['end'] as String),
    planDay: json['day'] as int?,
    startUnavailable: json['plan_start_unavailable'] == true,
    planNotStarted: json['plan_not_started'] == true,
    day: clientMealDayFromJson(json),
  );
}

ClientMealDay? clientMealDayFromJson(Map<String, dynamic> json) {
  final plan = json['plan'] as Map<String, dynamic>?;
  if (plan == null) return null;
  return (
    planId: plan['id'] as String,
    version: plan['version'] as int,
    date: json['scheduled_date'] as String,
    meals: _mealsForDay(plan, json['day'] as int),
    statuses: {
      for (final entry in (json['statuses'] as Map<String, dynamic>).entries)
        entry.key: ClientMealStatus.readSaved(entry.value),
    },
  );
}

final _mealTime = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');

List<ClientMeal> _mealsForDay(Map<String, dynamic> plan, int dayNumber) {
  final dayIndex = dayNumber - 1;
  final days = plan['days'];
  if (named.DietPlanDay.isCatalogueDays(days)) {
    final schedule = named.DietPlanDay.readList(days);
    if (dayIndex >= schedule.length) return [];
    return [
      for (final (index, meal) in schedule[dayIndex].meals.indexed)
        _catalogueMeal('meal-$index', meal.title, meal.foods),
    ];
  }
  if (days == null) return _legacyMeals(plan, dayIndex);

  final day = timed.DietPlanDay.fromJson(days)
      .where((day) => day.number == dayNumber)
      .firstOrNull;
  final meals = [...?day?.meals.indexed]
    ..sort((left, right) => left.$2.time.compareTo(right.$2.time));
  if (meals.any((entry) => !_mealTime.hasMatch(entry.$2.time))) {
    throw const FormatException('Invalid meal time.');
  }
  return [
    for (final (index, meal) in meals)
      (
        key: 'meal-$index',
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
          _catalogueMeal('slot-${meal.name}', meal.label, foods),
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
        key: 'meal-$index',
        name: 'Meal ${index + 1}',
        time: null,
        foods: [for (final id in ids) (name: names[id] ?? id, portion: null)],
      ),
  ];
}

ClientMeal _catalogueMeal(
  String key,
  String name,
  Iterable<catalogue.DietPlanFood> foods,
) => (
  key: key,
  name: name,
  time: null,
  foods: [
    for (final food in foods) (name: food.name, portion: food.portionLabel),
  ],
);
