import 'diet_plan_food.dart';
import 'food_catalogue_item.dart';

typedef NutritionValues = ({
  double caloriesKcal,
  double proteinGrams,
  double carbohydrateGrams,
  double fatGrams,
});

typedef DietPlanMealNutrition = ({String title, NutritionTotal total});

typedef DietPlanDayNutrition = ({
  NutritionTotal total,
  List<DietPlanMealNutrition> meals,
});

class NutritionTotal {
  const NutritionTotal._(
    this.values,
    this.excludedPortions, [
    this.manualPortions = 0,
  ]);

  const NutritionTotal.unavailable() : this._(null, 0);

  /// Null when the group has no usable total.
  final NutritionValues? values;
  final int excludedPortions;

  /// Manually added foods: never part of the calculated totals. Values a
  /// dietitian entered for them are shown on each food, labelled as entered.
  final int manualPortions;

  factory NutritionTotal.fromFoods(Iterable<DietPlanFood> foods) {
    final calculated = NutritionTotal._sum([
      for (final food in foods)
        if (!food.isManual) DietPlanNutrition.forPortion(food, null),
    ]);
    return NutritionTotal._(
      calculated.values,
      calculated.excludedPortions,
      foods.where((food) => food.isManual).length,
    );
  }

  factory NutritionTotal._sum(List<NutritionValues?> portions) {
    var calories = 0.0;
    var protein = 0.0;
    var carbs = 0.0;
    var fat = 0.0;
    var excluded = 0;
    for (final portion in portions) {
      if (portion == null) {
        excluded++;
        continue;
      }
      calories += portion.caloriesKcal;
      protein += portion.proteinGrams;
      carbs += portion.carbohydrateGrams;
      fat += portion.fatGrams;
    }
    return NutritionTotal._(
      excluded == portions.length
          ? null
          : _finiteValues(calories, protein, carbs, fat),
      excluded,
    );
  }
}

class DietPlanNutrition {
  const DietPlanNutrition._(
    this.byMeal,
    this.byDay,
    this.foodsMissingNutrition,
  );

  final Map<DietPlanMealSlot, NutritionTotal> byMeal;
  final Map<int, NutritionTotal> byDay;
  final List<DietPlanFood> foodsMissingNutrition;

  factory DietPlanNutrition.calculate(
    Iterable<DietPlanFood> foods, [
    Map<String, FoodCatalogueItem> catalogue = const {},
  ]) {
    final meals = <DietPlanMealSlot, List<NutritionValues?>>{};
    final days = <int, List<NutritionValues?>>{};
    final missing = <DietPlanFood>[];
    for (final food in foods) {
      final nutrients = forPortion(food, catalogue[food.foodId]);
      if (nutrients == null) missing.add(food);
      final slot = food.slot;
      if (slot == null) continue;
      (meals[slot] ??= []).add(nutrients);
      (days[slot.day] ??= []).add(nutrients);
    }
    return DietPlanNutrition._(
      Map.unmodifiable({
        for (final meal in meals.entries)
          meal.key: NutritionTotal._sum(meal.value),
      }),
      Map.unmodifiable({
        for (final day in days.entries) day.key: NutritionTotal._sum(day.value),
      }),
      List.unmodifiable(missing),
    );
  }

  static NutritionValues? forPortion(
    DietPlanFood food,
    FoodCatalogueItem? catalogueFood,
  ) {
    final amount = food.amount;
    if (amount == null || !amount.isFinite || amount <= 0) return null;
    final reference =
        food.nutrition ??
        (catalogueFood?.id == food.foodId &&
                catalogueFood?.standardPortionUnit == food.unit
            ? catalogueFood?.nutrition
            : null);
    if (reference == null) return null;
    final calories = reference.caloriesKcal;
    final protein = reference.proteinGrams;
    final carbs = reference.carbohydrateGrams;
    final fat = reference.fatGrams;
    if (calories == null || protein == null || carbs == null || fat == null) {
      return null;
    }

    final scale = amount / reference.standardPortionSize;
    return _finiteValues(
      calories * scale,
      protein * scale,
      carbs * scale,
      fat * scale,
    );
  }
}

NutritionValues? _finiteValues(
  double calories,
  double protein,
  double carbs,
  double fat,
) {
  if (!calories.isFinite ||
      !protein.isFinite ||
      !carbs.isFinite ||
      !fat.isFinite) {
    return null;
  }
  return (
    caloriesKcal: calories,
    proteinGrams: protein,
    carbohydrateGrams: carbs,
    fatGrams: fat,
  );
}
