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
    this.allergenTags = const [],
    this.acknowledgements = const {},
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
  final List<String> allergenTags;
  final Map<String, String> acknowledgements;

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
          allergenTags: _readAllergenTags(item['allergen_tags']),
          acknowledgements: _readAcknowledgements(item['acknowledgements']),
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
        allergenTags: _readAllergenTags(item['allergen_tags']),
        acknowledgements: _readAcknowledgements(item['acknowledgements']),
      );
    }).toList();
  }

  String get portionLabel => amountText ?? '${formatFoodNumber(amount!)} $unit';

  DietPlanFood withAcknowledgements(Map<String, String> updated) =>
      DietPlanFood(
        foodId: foodId,
        name: name,
        unit: unit,
        amount: amount,
        amountText: amountText,
        slot: slot,
        nutrition: nutrition,
        refreshNutrition: refreshNutrition,
        allergenTags: allergenTags,
        acknowledgements: Map.unmodifiable(updated),
      );

  DietPlanFood withAllergenTags(List<String> tags) => DietPlanFood(
    foodId: foodId,
    name: name,
    unit: unit,
    amount: amount,
    amountText: amountText,
    slot: slot,
    nutrition: nutrition,
    refreshNutrition: refreshNutrition,
    allergenTags: List.unmodifiable(tags),
    acknowledgements: acknowledgements,
  );

  static List<String> _readAllergenTags(Object? value) {
    if (value == null) return const [];
    if (value is! List) {
      throw const FormatException('Invalid plan food allergens.');
    }
    return List.unmodifiable(
      value.map((tag) {
        if (tag is! String || tag.trim().isEmpty) {
          throw const FormatException('Invalid plan food allergens.');
        }
        return tag.trim();
      }),
    );
  }

  static Map<String, String> _readAcknowledgements(Object? value) {
    if (value == null) return const {};
    if (value is! List) {
      throw const FormatException('Invalid plan food acknowledgements.');
    }
    final acknowledgements = <String, String>{};
    for (final entry in value) {
      if (entry is! Map) {
        throw const FormatException('Invalid plan food acknowledgements.');
      }
      final conflict = entry['conflict'];
      final reason = entry['reason'];
      if (conflict is! String ||
          conflict.trim().isEmpty ||
          reason is! String ||
          reason.trim().isEmpty) {
        throw const FormatException('Invalid plan food acknowledgements.');
      }
      acknowledgements[conflict.trim()] = reason.trim();
    }
    return Map.unmodifiable(acknowledgements);
  }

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
