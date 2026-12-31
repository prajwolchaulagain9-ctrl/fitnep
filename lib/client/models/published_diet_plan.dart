import '../../nutrition/models/diet_plan.dart' as structured;
import '../../nutrition/models/diet_plan_meals.dart';
import '../../nutrition/models/diet_plan_day.dart' as catalogue;
import '../../nutrition/models/diet_plan_food.dart';
import '../../nutrition/models/diet_plan_nutrition.dart';

class PublishedDietPlan {
  const PublishedDietPlan._({
    required this.id,
    required this.title,
    required this.description,
    required this.version,
    required this.publishedAt,
    required this.createdAt,
    required this.catalogueDays,
    required this.structuredDays,
    required this.portions,
    required this.foodNames,
    required this.legacyDays,
    required this.legacyDayCount,
  });

  static PublishedDietPlan? fromJson(Map<String, dynamic> json) {
    final status = json['status'] ?? 'published';
    if (status != 'published' || json['publication_locked'] == true) {
      return null;
    }
    final id = json['id'];
    final version = json['version'] ?? 1;
    if (id is! String || id.trim().isEmpty || version is! int || version < 1) {
      throw const FormatException('Invalid published diet plan.');
    }
    final days = json['days'];
    final legacySchedule = json['meal_days'];
    final hasCatalogueDays = catalogue.DietPlanDay.isCatalogueDays(days);
    return PublishedDietPlan._(
      id: id,
      title: json['title'] as String? ?? 'Diet plan',
      description: json['description'] as String? ?? '',
      version: version,
      publishedAt: _readDate(json['published_at']),
      createdAt: _readDate(json['created_at']),
      catalogueDays: hasCatalogueDays
          ? List.unmodifiable(catalogue.DietPlanDay.readList(days))
          : const [],
      structuredDays: days != null && !hasCatalogueDays
          ? List.unmodifiable(structured.DietPlanDay.fromJson(days))
          : const [],
      portions: List.unmodifiable(DietPlanFood.readList(json['food_items'])),
      foodNames: List.unmodifiable([
        if (json['foods'] case final List foods)
          for (final food in foods)
            if (food case {'name': final String name}) name,
      ]),
      legacyDays: Map.unmodifiable(dietPlanDaySummaries(json)),
      legacyDayCount: legacySchedule is List
          ? legacySchedule.length.clamp(0, dietPlanDayCount)
          : 0,
    );
  }

  final String id;
  final String title;
  final String description;
  final int version;
  final DateTime? publishedAt;
  final DateTime? createdAt;
  final List<catalogue.DietPlanDay> catalogueDays;
  final List<structured.DietPlanDay> structuredDays;
  final List<DietPlanFood> portions;
  final List<String> foodNames;
  final Map<int, String> legacyDays;
  final int legacyDayCount;

  List<int> get scheduleDays => {
    for (var day = 1; day <= catalogueDays.length; day++) day,
    for (final day in structuredDays) day.number,
    for (var day = 1; day <= legacyDayCount; day++) day,
    for (final food in portions)
      if (food.slot case final slot?) slot.day,
  }.toList()..sort();

  /// Totals use portions and nutrition saved with this published version.
  DietPlanDayNutrition nutritionForDay(int day) {
    if (day > 0 && day <= catalogueDays.length) {
      return catalogueDays[day - 1].nutrition;
    }

    final plannedMeals = structuredDays
        .where((entry) => entry.number == day)
        .firstOrNull;
    if (plannedMeals != null) {
      return (
        total: const NutritionTotal.unavailable(),
        meals: List.unmodifiable([
          for (final meal in plannedMeals.meals)
            (title: meal.type.label, total: const NutritionTotal.unavailable()),
        ]),
      );
    }

    final nutrition = DietPlanNutrition.calculate(
      portions.where((food) => food.slot?.day == day),
    );
    return (
      total: nutrition.byDay[day] ?? const NutritionTotal.unavailable(),
      meals: List.unmodifiable([
        for (final meal in DietPlanMeal.values)
          if (nutrition.byMeal[(day: day, meal: meal)] case final total?)
            (title: meal.label, total: total),
      ]),
    );
  }

  static DateTime? _readDate(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}
