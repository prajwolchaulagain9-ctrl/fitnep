/// A catalogue food with nutrition values for one standard portion.
class FoodCatalogueItem {
  const FoodCatalogueItem._({
    required this.id,
    required this.name,
    required this.standardPortionSize,
    required this.standardPortionUnit,
    required this.caloriesKcal,
    required this.proteinGrams,
    required this.carbohydrateGrams,
    required this.fatGrams,
    required this.allergenTags,
    required this.isCustom,
  });

  final String id;
  final String name;
  final double standardPortionSize;
  final String standardPortionUnit;
  final double? caloriesKcal;
  final double? proteinGrams;
  final double? carbohydrateGrams;
  final double? fatGrams;
  final List<String> allergenTags;
  final bool isCustom;

  factory FoodCatalogueItem.fromJson(Map<String, dynamic> json) {
    final portionSize = json['standard_portion_size'];
    if (portionSize is! num || !portionSize.isFinite || portionSize <= 0) {
      throw const FormatException('Standard portion size must be positive.');
    }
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
      standardPortionSize: portionSize.toDouble(),
      standardPortionUnit: _requiredText(
        json['standard_portion_unit'],
        'Standard portion unit',
      ),
      caloriesKcal: _nutritionValue(json['calories_kcal'], 'Calories'),
      proteinGrams: _nutritionValue(json['protein_g'], 'Protein'),
      carbohydrateGrams: _nutritionValue(json['carbohydrates_g'], 'Carbs'),
      fatGrams: _nutritionValue(json['fat_g'], 'Fat'),
      allergenTags: List.unmodifiable(
        tags.map((tag) => _requiredText(tag, 'Allergen tag')),
      ),
      isCustom: isCustom,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'standard_portion_size': standardPortionSize,
    'standard_portion_unit': standardPortionUnit,
    'calories_kcal': caloriesKcal,
    'protein_g': proteinGrams,
    'carbohydrates_g': carbohydrateGrams,
    'fat_g': fatGrams,
    'allergen_tags': allergenTags,
    'is_custom': isCustom,
  };

  static String _requiredText(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('$field must be nonempty text.');
    }
    return value.trim();
  }

  static double? _nutritionValue(Object? value, String field) {
    if (value == null) return null;
    if (value is! num || !value.isFinite || value < 0) {
      throw FormatException('$field must be a finite, nonnegative number.');
    }
    return value.toDouble();
  }
}
