import 'dart:math' as math;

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

/// Nutrition values a dietitian typed for a manually added food. Each value
/// is optional; nothing is estimated or calculated from them.
class EnteredNutrition {
  const EnteredNutrition({
    this.caloriesKcal,
    this.proteinGrams,
    this.carbohydrateGrams,
    this.fatGrams,
  });

  /// Server limits (`enteredNutrientLimits` in diet_plan_days.ts).
  static const maxCalories = 10000.0;
  static const maxGrams = 1000.0;

  final double? caloriesKcal;
  final double? proteinGrams;
  final double? carbohydrateGrams;
  final double? fatGrams;

  bool get isEmpty =>
      caloriesKcal == null &&
      proteinGrams == null &&
      carbohydrateGrams == null &&
      fatGrams == null;

  static EnteredNutrition? read(Object? value) {
    if (value == null) return null;
    if (value is! Map) {
      throw const FormatException('Invalid entered nutrition.');
    }
    double? number(String key) {
      final item = value[key];
      if (item == null) return null;
      if (item is! num || !item.isFinite || item < 0) {
        throw const FormatException('Invalid entered nutrition.');
      }
      return item.toDouble();
    }

    final entered = EnteredNutrition(
      caloriesKcal: number('calories_kcal'),
      proteinGrams: number('protein_g'),
      carbohydrateGrams: number('carbohydrates_g'),
      fatGrams: number('fat_g'),
    );
    return entered.isEmpty ? null : entered;
  }

  Map<String, double> toJson() => {
    'calories_kcal': ?caloriesKcal,
    'protein_g': ?proteinGrams,
    'carbohydrates_g': ?carbohydrateGrams,
    'fat_g': ?fatGrams,
  };

  /// For example "210 kcal · 6 g protein".
  String get label => [
    if (caloriesKcal case final value?) '${formatFoodNumber(value)} kcal',
    if (proteinGrams case final value?) '${formatFoodNumber(value)} g protein',
    if (carbohydrateGrams case final value?)
      '${formatFoodNumber(value)} g carbs',
    if (fatGrams case final value?) '${formatFoodNumber(value)} g fat',
  ].join(' · ');
}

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
    this.preparation,
    this.enteredNutrition,
  }) : assert((amount == null) != (amountText == null));

  /// A food the dietitian typed in rather than chose from the catalogue.
  /// Its details are stored in the client's plan only, never in the
  /// catalogue or a shared template.
  factory DietPlanFood.manual({
    required String name,
    required String unit,
    double? amount,
    String? amountText,
    String? preparation,
    List<String> allergenTags = const [],
    EnteredNutrition? enteredNutrition,
    String? foodId,
  }) => DietPlanFood(
    foodId: foodId ?? newManualFoodId(),
    name: name,
    unit: unit,
    amount: amount,
    amountText: amountText,
    preparation: preparation,
    allergenTags: List.unmodifiable(allergenTags),
    enteredNutrition: enteredNutrition == null || enteredNutrition.isEmpty
        ? null
        : enteredNutrition,
  );

  /// A new ID for a manually added food (`manual-` and 24 random characters).
  static String newManualFoodId() {
    const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final random = math.Random.secure();
    return 'manual-${List.generate(24, (_) => alphabet[random.nextInt(alphabet.length)]).join()}';
  }

  static const dayCount = 15;

  final String foodId;
  final String name;
  final String unit;
  final double? amount;
  final String? amountText;

  static const maxAmountTextLength = 40;
  static const maxNameLength = 80;
  static const maxUnitLength = 30;
  static const maxPreparationLength = 200;
  static const maxAllergenTags = 12;
  static const maxAllergenTagLength = 40;
  static final _customFoodId = RegExp(r'^custom-[a-f0-9]{64}$');
  static final _manualFoodId = RegExp(r'^manual-[a-z0-9]{8,64}$');
  bool get isCustom => _customFoodId.hasMatch(foodId);
  bool get isManual => _manualFoodId.hasMatch(foodId);
  final DietPlanMealSlot? slot;
  final FoodNutritionReference? nutrition;
  final bool refreshNutrition;

  /// Written reasons for accepted food warnings, by conflict key.
  final Map<String, String> acknowledgements;

  /// How to prepare or serve this food, for example "Soaked for 10 minutes".
  final String? preparation;

  /// Ingredient and allergen tags: the catalogue's tags, or the ones a
  /// dietitian entered for a manually added food.
  final List<String> allergenTags;

  /// Values typed for a manually added food; never calculated.
  final EnteredNutrition? enteredNutrition;

  /// A copy with a new quantity, slot or preparation note; everything else
  /// (name, tags, nutrition) is kept.
  DietPlanFood withPortion({
    double? amount,
    String? amountText,
    DietPlanMealSlot? slot,
    String? preparation,
  }) => DietPlanFood(
    foodId: foodId,
    name: name,
    unit: unit,
    amount: amount,
    amountText: amountText,
    slot: slot,
    nutrition: nutrition,
    refreshNutrition: refreshNutrition,
    preparation: preparation,
    allergenTags: allergenTags,
    enteredNutrition: enteredNutrition,
    acknowledgements: acknowledgements,
  );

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
          preparation: _readPreparation(item['preparation']),
          allergenTags: _readAllergenTags(item['allergen_tags']),
          enteredNutrition: EnteredNutrition.read(item['entered_nutrition']),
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
        preparation: _readPreparation(item['preparation']),
        allergenTags: _readAllergenTags(item['allergen_tags']),
        enteredNutrition: EnteredNutrition.read(item['entered_nutrition']),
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
        preparation: preparation,
        enteredNutrition: enteredNutrition,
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
    preparation: preparation,
    enteredNutrition: enteredNutrition,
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

  static String? _readPreparation(Object? value) {
    if (value == null) return null;
    if (value is! String) throw const FormatException('Invalid preparation.');
    final text = value.trim();
    return text.isEmpty ? null : text;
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

  /// What a plan sends for this food. Catalogue and custom foods send their
  /// ID and quantity (the server resolves the rest); a manually added food
  /// sends every detail it holds, because only the plan stores them.
  Map<String, Object> toSelection() => isManual
      ? {
          'food_id': foodId,
          'source': 'manual',
          'name': name,
          'unit': unit,
          'amount': ?amount,
          'amount_text': ?amountText,
          'preparation': ?preparation,
          if (allergenTags.isNotEmpty) 'allergen_tags': allergenTags,
          if (enteredNutrition case final entered? when !entered.isEmpty)
            'entered_nutrition': entered.toJson(),
        }
      : {
          'food_id': foodId,
          'amount': ?amount,
          'amount_text': ?amountText,
          if (refreshNutrition) 'refresh_nutrition': true,
          if (slot case final assigned?)
            'slot': {'day': assigned.day, 'meal': assigned.meal.name},
          'preparation': ?preparation,
        };
}

String formatFoodNumber(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');
