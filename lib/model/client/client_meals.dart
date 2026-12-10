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

typedef ScheduledMealIdentity = ({
  String planId,
  int planVersion,
  String scheduledDate,
  String mealKey,
});

ScheduledMealIdentity scheduledMealIdentityFromJson(Map<String, dynamic> json) {
  if (json
      case {
        'plan_id': final String planId,
        'plan_version': final int version,
        'scheduled_date': final String date,
        'meal_key': final String mealKey,
      }
      when planId.isNotEmpty && version > 0 && mealKey.isNotEmpty) {
    return (
      planId: planId,
      planVersion: version,
      scheduledDate: _readMealDate(date),
      mealKey: mealKey,
    );
  }
  throw const FormatException('Invalid scheduled meal details.');
}

extension ScheduledMealIdentityJson on ScheduledMealIdentity {
  Map<String, Object> toJson() => {
    'plan_id': planId,
    'plan_version': planVersion,
    'scheduled_date': scheduledDate,
    'meal_key': mealKey,
  };
}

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
  if (!json.containsKey('plan')) {
    throw const FormatException('Missing meal plan field.');
  }
  final date = switch (json['scheduled_date']) {
    null when json['plan'] == null => null,
    final value => _readMealDate(value),
  };
  final today = json['today'];
  final rawPeriod = json['plan_period'] as Map<String, dynamic>?;
  final period = rawPeriod == null
      ? null
      : (
          start: _readMealDate(rawPeriod['start']),
          end: _readMealDate(rawPeriod['end']),
        );
  final planDay = json['day'] as int?;
  if ((period != null && period.start.compareTo(period.end) > 0) ||
      (planDay != null && planDay < 1)) {
    throw const FormatException('Invalid meal plan period or day.');
  }
  return (
    date: date,
    today: today == null ? date : _readMealDate(today),
    period: period,
    planDay: planDay,
    startUnavailable: json['plan_start_unavailable'] == true,
    planNotStarted: json['plan_not_started'] == true,
    day: clientMealDayFromJson(json),
  );
}

String _readMealDate(Object? value) {
  if (value is String &&
      value.length == 10 &&
      DateTime.tryParse('${value}T00:00:00Z')
              ?.toIso8601String()
              .split('T')
              .first ==
          value) {
    return value;
  }
  throw const FormatException('Invalid meal schedule date.');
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
