/// Nutrition values measured for a standard amount in the food's unit.
class FoodNutritionReference {
  const FoodNutritionReference._({
    required this.standardPortionSize,
    required this.caloriesKcal,
    required this.proteinGrams,
    required this.carbohydrateGrams,
    required this.fatGrams,
  });

  final double standardPortionSize;
  final double? caloriesKcal;
  final double? proteinGrams;
  final double? carbohydrateGrams;
  final double? fatGrams;

  bool get isComplete =>
      caloriesKcal != null &&
      proteinGrams != null &&
      carbohydrateGrams != null &&
      fatGrams != null;

  factory FoodNutritionReference.fromJson(Map<String, dynamic> json) {
    final size = json['standard_portion_size'];
    if (size is! num || !size.isFinite || size <= 0) {
      throw const FormatException('Standard portion size must be positive.');
    }
    return FoodNutritionReference._(
      standardPortionSize: size.toDouble(),
      caloriesKcal: _nutritionValue(json['calories_kcal'], 'Calories'),
      proteinGrams: _nutritionValue(json['protein_g'], 'Protein'),
      carbohydrateGrams: _nutritionValue(json['carbohydrates_g'], 'Carbs'),
      fatGrams: _nutritionValue(json['fat_g'], 'Fat'),
    );
  }

  Map<String, dynamic> toJson() => {
    'standard_portion_size': standardPortionSize,
    'calories_kcal': caloriesKcal,
    'protein_g': proteinGrams,
    'carbohydrates_g': carbohydrateGrams,
    'fat_g': fatGrams,
  };

  static double? _nutritionValue(Object? value, String field) {
    if (value == null) return null;
    if (value is! num || !value.isFinite || value < 0) {
      throw FormatException('$field must be a finite, nonnegative number.');
    }
    return value.toDouble();
  }
}
