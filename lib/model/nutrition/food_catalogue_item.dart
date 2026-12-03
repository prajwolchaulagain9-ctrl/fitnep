import 'food_nutrition_reference.dart';

/// A catalogue food with nutrition values for one standard portion.
class FoodCatalogueItem {
  const FoodCatalogueItem._({
    required this.id,
    required this.name,
    required this.standardPortionUnit,
    required this.nutrition,
    required this.allergenTags,
    required this.isCustom,
  });

  final String id;
  final String name;
  final String standardPortionUnit;
  final FoodNutritionReference nutrition;
  final List<String> allergenTags;
  final bool isCustom;

  double get standardPortionSize => nutrition.standardPortionSize;
  double? get caloriesKcal => nutrition.caloriesKcal;
  double? get proteinGrams => nutrition.proteinGrams;
  double? get carbohydrateGrams => nutrition.carbohydrateGrams;
  double? get fatGrams => nutrition.fatGrams;

  factory FoodCatalogueItem.fromJson(Map<String, dynamic> json) {
    final tags = json['allergen_tags'];
    if (tags is! List) {
      throw const FormatException('Allergen tags must be a list.');
    }
    final isCustom = json['is_custom'];
    if (isCustom is! bool) {
      throw const FormatException('Food must specify whether it is custom.');
    }

    return FoodCatalogueItem._(
      id: _requiredText(json['id'], 'Food ID'),
      name: _requiredText(json['name'], 'Food name'),
      nutrition: FoodNutritionReference.fromJson(json),
      standardPortionUnit: _requiredText(
        json['standard_portion_unit'],
        'Standard portion unit',
      ),
      allergenTags: List.unmodifiable(
        tags.map((tag) => _requiredText(tag, 'Allergen tag')),
      ),
      isCustom: isCustom,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'standard_portion_unit': standardPortionUnit,
    ...nutrition.toJson(),
    'allergen_tags': allergenTags,
    'is_custom': isCustom,
  };

  static String _requiredText(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('$field must be nonempty text.');
    }
    return value.trim();
  }
}
