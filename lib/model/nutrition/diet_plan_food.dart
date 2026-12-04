import 'food_nutrition_reference.dart';

enum DietPlanMeal {
  breakfast('Breakfast'),
  lunch('Lunch'),
  dinner('Dinner'),
  snack('Snack');

  const DietPlanMeal(this.label);
  final String label;
}

typedef DietPlanMealSlot = ({int day, DietPlanMeal meal});

class DietPlanFood {
  const DietPlanFood({
    required this.foodId,
    required this.name,
    required this.unit,
    required this.amount,
    this.slot,
    this.nutrition,
    this.refreshNutrition = false,
  });

  static const dayCount = 15;

  final String foodId;
  final String name;
  final String unit;
  final double amount;
  final DietPlanMealSlot? slot;
  final FoodNutritionReference? nutrition;
  final bool refreshNutrition;

  static List<DietPlanFood> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan foods.');
    return value.map((item) {
      if (item
          case {
            'food_id': final String id,
            'name': final String name,
            'unit': final String unit,
            'amount': final num amount,
          }
          when amount.isFinite && amount > 0) {
        return DietPlanFood(
          foodId: id,
          name: name,
          unit: unit,
          amount: amount.toDouble(),
          slot: _readSlot(item['slot']),
          nutrition: _readNutrition(item['nutrition']),
        );
      }
      throw const FormatException('Invalid plan food.');
    }).toList();
  }

  String get portionLabel => '${formatFoodNumber(amount)} $unit';
  bool get isCustom => foodId.startsWith('custom-');

  static FoodNutritionReference? _readNutrition(Object? value) {
    if (value == null) return null;
    if (value is Map<String, dynamic>) {
      return FoodNutritionReference.fromJson(value);
    }
    throw const FormatException('Invalid plan nutrition reference.');
  }

  static DietPlanMealSlot? _readSlot(Object? value) {
    if (value == null) return null;
    if (value case {'day': final int day, 'meal': final String meal}
        when day >= 1 && day <= dayCount) {
      for (final option in DietPlanMeal.values) {
        if (option.name == meal) return (day: day, meal: option);
      }
    }
    throw const FormatException('Invalid meal or day.');
  }

  Map<String, Object> toSelection() => {
    'food_id': foodId,
    'amount': amount,
    if (refreshNutrition) 'refresh_nutrition': true,
    if (slot case final assigned?)
      'slot': {'day': assigned.day, 'meal': assigned.meal.name},
  };
}

String formatFoodNumber(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
