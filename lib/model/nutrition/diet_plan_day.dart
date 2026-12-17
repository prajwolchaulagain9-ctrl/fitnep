import '../authorization/diet_plan.dart' show isMealTime;
import 'diet_plan_food.dart' show DietPlanFood;
import 'diet_plan_nutrition.dart';

class DietPlanMeal {
  const DietPlanMeal({
    required this.title,
    this.reminderId,
    this.note,
    this.time,
    this.foods = const [],
  });

  static const maxTitleLength = 60;
  static const maxNoteLength = 200;

  final String title;
  final String? reminderId;
  final String? note;
  final String? time;
  final List<DietPlanFood> foods;

  static List<DietPlanMeal> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan meals.');
    return value
        .map((item) {
          if (item is! Map) throw const FormatException('Invalid plan meal.');
          final rawTitle = item['title'];
          final title = rawTitle is String ? rawTitle.trim() : '';
          if (title.isEmpty || title.length > maxTitleLength) {
            throw const FormatException('Invalid plan meal title.');
          }
          final rawNote = item['note'];
          if (rawNote != null && rawNote is! String) {
            throw const FormatException('Invalid plan meal note.');
          }
          final note = (rawNote as String?)?.trim();
          if (note != null && note.length > maxNoteLength) {
            throw const FormatException('Invalid plan meal note.');
          }
          final time = item['time'];
          if (time != null && (time is! String || !isMealTime(time))) {
            throw const FormatException('Invalid plan meal time.');
          }
          return DietPlanMeal(
            title: title,
            reminderId: item['reminder_id'] as String?,
            note: note == null || note.isEmpty ? null : note,
            time: time as String?,
            foods: List.unmodifiable(DietPlanFood.readList(item['items'])),
          );
        })
        .toList(growable: false);
  }

  Map<String, Object> toJson() => {
    'title': title,
    'reminder_id': ?reminderId,
    'note': ?note,
    'time': ?time,
    'items': foods.map((food) => food.toSelection()).toList(),
  };
}

class DietPlanDay {
  const DietPlanDay({required this.meals});

  final List<DietPlanMeal> meals;

  DietPlanDayNutrition get nutrition => (
    total: NutritionTotal.fromFoods(meals.expand((meal) => meal.foods)),
    meals: List.unmodifiable([
      for (final meal in meals)
        (title: meal.title, total: NutritionTotal.fromFoods(meal.foods)),
    ]),
  );

  static bool isCatalogueDays(Object? value) =>
      value is List &&
      value.whereType<Map>().any((day) {
        final meals = day['meals'];
        return meals is List &&
            meals.whereType<Map>().any(
              (meal) => meal.containsKey('title') || meal.containsKey('items'),
            );
      });

  static List<DietPlanDay> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan days.');
    return value
        .map((item) {
          if (item is! Map || item['meals'] is! List) {
            throw const FormatException('Invalid plan day.');
          }
          return DietPlanDay(
            meals: List.unmodifiable(DietPlanMeal.readList(item['meals'])),
          );
        })
        .toList(growable: false);
  }

  Map<String, Object> toJson() => {
    'meals': meals.map((meal) => meal.toJson()).toList(),
  };
}
