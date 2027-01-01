import '../../nutrition/models/diet_plan.dart' as timed;
import 'client_meal_record.dart';
import '../../nutrition/models/diet_plan_meals.dart';
import '../../nutrition/models/diet_plan_day.dart' as named;
import '../../nutrition/models/diet_plan_food.dart' as catalogue;
import '../../shared/nepal_time.dart';

enum ClientMealStatus {
  pending('Pending'),
  logged('Logged'),
  skipped('Skipped');

  const ClientMealStatus(this.label);
  final String label;

  static ClientMealStatus readSaved(Object? value) => switch (value) {
    'logged' || 'followed' || 'partly_followed' || 'replaced' => logged,
    'skipped' => skipped,
    _ => throw const FormatException('Invalid saved meal status.'),
  };
}

typedef ClientMeal = ({
  String key,
  String? reminderKey,
  String name,
  String? time,
  List<({String name, String? portion, String? foodId})> foods,
});

typedef ClientMealDay = ({
  String planId,
  int version,
  String date,
  List<ClientMeal> meals,
  Map<String, ClientMealStatus> statuses,
  Map<String, ClientMealRecord> records,

  /// Meals recorded earlier the same day, before this plan version replaced
  /// the one they were recorded in.
  Set<String> recordedBefore,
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

typedef MealReminder = ({
  String id,
  String name,
  String planId,
  int planVersion,
  String date,
  String mealKey,
  DateTime mealAt,
  DateTime notifyAt,
});

List<MealReminder> upcomingMealReminders(
  Map<String, dynamic> json, {
  required DateTime now,
  required int minutesBefore,
}) {
  if (json['scope'] != 'plan' || !json.containsKey('plan')) {
    throw const FormatException('Missing assigned meal plan.');
  }
  final plan = json['plan'] as Map<String, dynamic>?;
  final days = plan?['days'];
  if (plan == null || days == null) return [];

  final planId = plan['id'] as String;
  final planVersion = plan['version'] as int;
  final period = json['plan_period'] as Map<String, dynamic>;
  final start = DateTime.parse('${_readMealDate(period['start'])}T00:00:00Z');
  final end = DateTime.parse('${_readMealDate(period['end'])}T00:00:00Z');
  if (end.isBefore(start)) {
    throw const FormatException('Invalid meal plan period.');
  }
  final loggedDate = json['scheduled_date'];
  final statuses = json['statuses'] as Map<String, dynamic>?;
  final carried = json['carried_statuses'] as Map<String, dynamic>?;
  final today = json['today'] == null ? null : _readMealDate(json['today']);

  return [
    for (final (number: dayNumber, :meals) in _structuredMealDays(days))
      if (start.add(Duration(days: dayNumber - 1)) case final date
          when dayNumber > 0 && !date.isAfter(end))
        for (final meal in meals)
          if (_mealReminder(planId, planVersion, date, meal, minutesBefore)
              case final reminder?
              when reminder.mealAt.isAfter(now) &&
                  (today == null || reminder.date.compareTo(today) >= 0) &&
                  (reminder.date != loggedDate ||
                      (statuses?[meal.key] != 'logged' &&
                          carried?[meal.key] != 'logged')))
            reminder,
  ];
}

MealReminder? _mealReminder(
  String planId,
  int planVersion,
  DateTime date,
  ClientMeal meal,
  int minutesBefore,
) {
  final time = meal.time;
  if (time == null) return null;
  final day = date.toIso8601String().split('T').first;
  final mealAt = clientMealTimeUtc(day, time);
  return (
    id: '$planId:$day:${meal.reminderKey ?? meal.key}',
    name: meal.name,
    planId: planId,
    planVersion: planVersion,
    date: day,
    mealKey: meal.key,
    mealAt: mealAt,
    notifyAt: mealAt.subtract(Duration(minutes: minutesBefore)),
  );
}

DateTime clientMealTimeUtc(String date, String time) =>
    nepalWallClockToUtc(DateTime.parse('${date}T$time:00Z'));

ClientMealSchedule savedClientMealSchedule({
  required Map<String, dynamic> plan,
  required DateTime? publishedAt,
  required int dayCount,
  required DateTime now,
  String? selectedDate,
}) {
  String dateKey(DateTime time) =>
      nepalWallClock(time).toIso8601String().substring(0, 10);
  final today = dateKey(now);
  final date = selectedDate ?? today;
  final start = publishedAt == null ? null : dateKey(publishedAt);
  if (start == null || dayCount == 0) {
    return clientMealScheduleFromJson({
      'plan': null,
      'today': today,
      'scheduled_date': date,
      'plan_start_unavailable': start == null,
    });
  }
  final first = DateTime.parse('${start}T00:00:00Z');
  final end = first
      .add(Duration(days: dayCount - 1))
      .toIso8601String()
      .substring(0, 10);
  final day = DateTime.parse('${date}T00:00:00Z').difference(first).inDays + 1;
  return clientMealScheduleFromJson({
    'plan': day >= 1 && day <= dayCount ? plan : null,
    'today': today,
    'scheduled_date': date,
    'plan_period': {'start': start, 'end': end},
    if (day >= 1 && day <= dayCount) 'day': day,
    'statuses': <String, dynamic>{},
  });
}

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
  final rawRecords = json['records'] as Map<String, dynamic>?;
  // Apply only to the date-specific view. The published snapshot is also
  // used for offline storage and must stay unchanged.
  final meals = _mealsForDay(plan, json['day'] as int);
  for (final swap in json['food_swaps'] as List? ?? const []) {
    final meal = meals.singleWhere((meal) => meal.key == swap['meal_key']);
    final food = catalogue.DietPlanFood.readList([swap['replacement']]).single;
    meal.foods[swap['index'] as int] = (
      name: food.name,
      portion: food.portionLabel,
      foodId: food.foodId,
    );
  }
  return (
    planId: plan['id'] as String,
    version: plan['version'] as int,
    date: json['scheduled_date'] as String,
    meals: meals,
    statuses: {
      for (final entry in (json['statuses'] as Map<String, dynamic>).entries)
        entry.key: ClientMealStatus.readSaved(entry.value),
    },
    records: {
      if (rawRecords != null)
        for (final entry in rawRecords.entries)
          entry.key: ClientMealRecord.fromJson(entry.value),
    },
    recordedBefore: {
      ...?(json['carried_statuses'] as Map<String, dynamic>?)?.keys,
    },
  );
}

/// Reads detailed meal records from a daily meal response. Older responses
/// only contain `statuses`, so they are converted to legacy records.
Map<String, ClientMealRecord> clientMealRecordsFromJson(
  Map<String, dynamic> json, {
  required String clientId,
  required ClientMealDay day,
}) {
  final rawRecords = json['records'] as Map<String, dynamic>? ?? const {};
  final statuses = json['statuses'] as Map<String, dynamic>? ?? const {};
  final records = <String, ClientMealRecord>{};
  for (final meal in day.meals) {
    if (rawRecords[meal.key] case final raw?) {
      final record = ClientMealRecord.fromJson(raw);
      if (record.clientId != clientId ||
          record.planId != day.planId ||
          record.planVersion != day.version ||
          record.mealId != meal.key ||
          record.localDate != day.date) {
        throw const FormatException('Meal record does not match the schedule.');
      }
      records[meal.key] = record;
    } else if (statuses[meal.key] case final status?) {
      records[meal.key] = ClientMealRecord.fromLegacyStatus(
        clientId: clientId,
        planId: day.planId,
        planVersion: day.version,
        mealId: meal.key,
        mealName: meal.name,
        status: status as String,
        localDate: day.date,
      );
    }
  }
  return records;
}

List<ClientMeal> _mealsForDay(Map<String, dynamic> plan, int dayNumber) {
  final days = plan['days'];
  if (days == null) return _legacyMeals(plan, dayNumber - 1);
  return _structuredMealDays(days)
          .where((entry) => entry.number == dayNumber)
          .firstOrNull
          ?.meals ??
      [];
}

Iterable<({int number, List<ClientMeal> meals})> _structuredMealDays(
  Object days,
) sync* {
  if (named.DietPlanDay.isCatalogueDays(days)) {
    for (final (dayIndex, day) in named.DietPlanDay.readList(days).indexed) {
      yield (
        number: dayIndex + 1,
        meals: [
          for (final (index, meal) in day.meals.indexed)
            _catalogueMeal(
              'meal-$index',
              meal.title,
              meal.foods,
              reminderKey: meal.reminderId,
              time: meal.time,
            ),
        ],
      );
    }
  } else {
    for (final day in timed.DietPlanDay.fromJson(days)) {
      yield (number: day.number, meals: _timedMeals(day));
    }
  }
}

List<ClientMeal> _timedMeals(timed.DietPlanDay day) {
  final meals = day.meals.indexed.toList()
    ..sort((left, right) => left.$2.time.compareTo(right.$2.time));
  if (meals.any(
    (entry) => entry.$2.time.isNotEmpty && !timed.isMealTime(entry.$2.time),
  )) {
    throw const FormatException('Invalid meal time.');
  }
  return [
    for (final (index, meal) in meals)
      (
        key: 'meal-$index',
        reminderKey: null,
        name: meal.type.label,
        time: meal.time.isEmpty ? null : meal.time,
        foods: [
          for (final food in meal.foods)
            (name: food.name, portion: food.portion, foodId: null),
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
        reminderKey: null,
        name: 'Meal ${index + 1}',
        time: null,
        // These IDs refer to the legacy food_catalog, not the nutrition catalogue.
        foods: [
          for (final id in ids)
            (name: names[id] ?? id, portion: null, foodId: null),
        ],
      ),
  ];
}

ClientMeal _catalogueMeal(
  String key,
  String name,
  Iterable<catalogue.DietPlanFood> foods, {
  String? reminderKey,
  String? time,
}) => (
  key: key,
  reminderKey: reminderKey,
  name: name,
  time: time,
  foods: [
    for (final food in foods)
      (name: food.name, portion: food.portionLabel, foodId: food.foodId),
  ],
);
