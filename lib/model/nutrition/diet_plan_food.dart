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
    this.amount,
    this.amountText,
    this.slot,
    this.nutrition,
    this.refreshNutrition = false,
  }) : assert((amount == null) != (amountText == null));

  static const dayCount = 15;

  final String foodId;
  final String name;
  final String unit;
  final double? amount;
  final String? amountText;

  static const maxAmountTextLength = 40;
  static final _customFoodId = RegExp(r'^custom-[a-f0-9]{64}$');
  bool get isCustom => _customFoodId.hasMatch(foodId);
  final DietPlanMealSlot? slot;
  final FoodNutritionReference? nutrition;
  final bool refreshNutrition;

  static List<DietPlanFood> readList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Invalid plan foods.');
    return value.map((item) {
      if (item is! Map) throw const FormatException('Invalid plan food.');
      final id = item['food_id'];
      final name = item['name'];
      final unit = item['unit'];
      final amount = item['amount'];
      final amountText = item['amount_text'];
      if (id is! String || name is! String || unit is! String) {
        throw const FormatException('Invalid plan food.');
      }
      if ((amount == null) == (amountText == null)) {
        throw const FormatException('Invalid plan food quantity.');
      }
      if (amount != null) {
        if (amount is! num || !amount.isFinite || amount <= 0) {
          throw const FormatException('Invalid plan food amount.');
        }
        return DietPlanFood(
          foodId: id,
          name: name,
          unit: unit,
          amount: amount.toDouble(),
          slot: _readSlot(item['slot']),
          nutrition: _readNutrition(item['nutrition']),
        );
      }
      if (amountText is! String) {
        throw const FormatException('Invalid plan food quantity.');
      }
      final text = amountText.trim();
      if (text.isEmpty ||
          text.length > maxAmountTextLength ||
          RegExp(r'[\x00-\x1F\x7F]').hasMatch(text)) {
        throw const FormatException('Invalid plan food quantity.');
      }
      return DietPlanFood(
        foodId: id,
        name: name,
        unit: unit,
        amountText: text,
        slot: _readSlot(item['slot']),
        nutrition: _readNutrition(item['nutrition']),
      );
    }).toList();
  }

  String get portionLabel => amountText ?? '${formatFoodNumber(amount!)} $unit';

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
    'amount': ?amount,
    'amount_text': ?amountText,
    if (refreshNutrition) 'refresh_nutrition': true,
    if (slot case final assigned?)
      'slot': {'day': assigned.day, 'meal': assigned.meal.name},
  };
}

String formatFoodNumber(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
