import '../authorization/diet_plan.dart' as structured;
import '../authorization/diet_plan_meals.dart';
import '../nutrition/diet_plan_day.dart' as catalogue;
import '../nutrition/diet_plan_food.dart';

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

  int get dayCount {
    if (catalogueDays.isNotEmpty) return catalogueDays.length;
    if (structuredDays.isNotEmpty) return structuredDays.length;
    return legacyDays.length;
  }

  static DateTime? _readDate(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}
