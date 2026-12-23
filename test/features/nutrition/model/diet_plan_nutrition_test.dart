import 'package:fitnep/model/nutrition/diet_plan_food.dart';
import 'package:fitnep/model/nutrition/diet_plan_nutrition.dart';
import 'package:fitnep/model/nutrition/food_catalogue_item.dart';
import 'package:flutter_test/flutter_test.dart';

const _breakfast = (day: 1, meal: DietPlanMeal.breakfast);
const _lunch = (day: 1, meal: DietPlanMeal.lunch);
const _nextDay = (day: 2, meal: DietPlanMeal.breakfast);

void main() {
  test(
    "Given fractional portions, when nutrition is calculated, then portions scale and meals and days total independently",
    () {
      final rice = _reference('rice');
      final soup = _reference(
        'custom-soup',
        size: 200,
        unit: 'ml',
        values: [160, 10, 30, 4],
      );
      final nutrition = DietPlanNutrition.calculate(
        [
          _portion('rice', 75.5, slot: _breakfast),
          _portion('custom-soup', 50, unit: 'ml', slot: _breakfast),
          _portion('rice', 25, slot: _lunch),
          _portion('rice', 100, slot: _nextDay),
          _portion('rice', 300),
        ],
        {rice.id: rice, soup.id: soup},
      );

      expect(
        nutrition.byMeal.keys,
        unorderedEquals([_breakfast, _lunch, _nextDay]),
      );
      expect(nutrition.byDay.keys, unorderedEquals([1, 2]));
      _expectValues(nutrition.byMeal[_breakfast]?.values, [
        115.5,
        5.52,
        22.6,
        2.51,
      ]);
      _expectValues(nutrition.byMeal[_lunch]?.values, [25, 1, 5, 0.5]);
      _expectValues(nutrition.byDay[1]?.values, [140.5, 6.52, 27.6, 3.01]);
      _expectValues(nutrition.byDay[2]?.values, [100, 4, 20, 2]);
      expect(nutrition.foodsMissingNutrition, isEmpty);
    },
  );

  test("Given incomplete or unmatched portions, when nutrition is calculated, then they are excluded and a true zero is preserved", () {
    final complete = _reference('water', values: [0, 0, 0, 0], unit: 'ml');
    final incomplete = _reference('incomplete', values: [80, null, 10, 2]);
    final missingNutrient = _portion('incomplete', 100, slot: _breakfast);
    final unknownFood = _portion('unknown', 100, slot: _lunch);
    final wrongUnit = _portion('water', 100, slot: _lunch);
    final nutrition = DietPlanNutrition.calculate(
      [
        _portion('water', 100, unit: 'ml', slot: _breakfast),
        missingNutrient,
        unknownFood,
        wrongUnit,
      ],
      {complete.id: complete, incomplete.id: incomplete},
    );

    _expectValues(nutrition.byMeal[_breakfast]?.values, [0, 0, 0, 0]);
    expect(nutrition.byMeal[_breakfast]?.excludedPortions, 1);
    expect(nutrition.byMeal[_lunch]?.values, isNull);
    expect(nutrition.byMeal[_lunch]?.excludedPortions, 2);
    _expectValues(nutrition.byDay[1]?.values, [0, 0, 0, 0]);
    expect(nutrition.byDay[1]?.excludedPortions, 3);
    expect(nutrition.foodsMissingNutrition, [
      missingNutrient,
      unknownFood,
      wrongUnit,
    ]);
  });

  test("Given fractional nutrition values, when totals are calculated, then precision is kept until totals are ready for display", () {
    final oil = _reference('oil', size: 1, values: [9, 0, 0, 1]);
    final nutrition = DietPlanNutrition.calculate(
      List.generate(4, (_) => _portion('oil', 0.004, slot: _breakfast)),
      {oil.id: oil},
    );

    _expectValues(nutrition.byDay[1]?.values, [0.144, 0, 0, 0.016]);
  });

  test("Given a plan reopened without the catalogue, when nutrition is calculated, then each saved reference is used", () {
    final portions = DietPlanFood.readList([
      {
        'food_id': 'rice',
        'name': 'Rice',
        'amount': 150,
        'unit': 'g',
        'slot': {'day': 1, 'meal': 'breakfast'},
        'nutrition': {
          'standard_portion_size': 100,
          'calories_kcal': 129,
          'protein_g': 2.5,
          'carbohydrates_g': 29.4,
          'fat_g': 0.17,
        },
      },
      {
        'food_id': 'rice',
        'name': 'Rice',
        'amount': 50,
        'unit': 'g',
        'slot': {'day': 1, 'meal': 'lunch'},
        'nutrition': {
          'standard_portion_size': 100,
          'calories_kcal': 129,
          'protein_g': null,
          'carbohydrates_g': 29.4,
          'fat_g': 0.17,
        },
      },
      {
        'food_id': 'legacy',
        'name': 'Legacy food',
        'amount': 25,
        'unit': 'g',
        'slot': {'day': 1, 'meal': 'lunch'},
      },
    ]);

    final newer = _reference('rice', size: 50, values: [400, 20, 30, 8]);
    for (final catalogue in [
      <String, FoodCatalogueItem>{},
      {newer.id: newer},
    ]) {
      final nutrition = DietPlanNutrition.calculate(portions, catalogue);
      _expectValues(nutrition.byDay[1]?.values, [193.5, 3.75, 44.1, 0.255]);
      expect(nutrition.foodsMissingNutrition, [portions[1], portions[2]]);
    }
    expect(portions.first.toSelection(), {
      'food_id': 'rice',
      'amount': 150,
      'slot': {'day': 1, 'meal': 'breakfast'},
    });
  });

  test("Given non-finite nutrition values, when nutrition is calculated, then they are kept out of calculated values", () {
    final food = _reference('food');
    final invalidAmount = _portion('food', double.infinity);
    final enormousAmount = _portion('food', double.maxFinite, slot: _breakfast);

    expect(DietPlanNutrition.forPortion(invalidAmount, food), isNull);
    expect(
      DietPlanNutrition.forPortion(enormousAmount, food)?.caloriesKcal.isFinite,
      isTrue,
    );

    final nutrition = DietPlanNutrition.calculate(
      [enormousAmount, enormousAmount],
      {food.id: food},
    );
    expect(nutrition.byDay[1]?.values, isNull);
  });
}

FoodCatalogueItem _reference(
  String id, {
  double size = 100,
  String unit = 'g',
  List<double?> values = const [100, 4, 20, 2],
}) => FoodCatalogueItem.fromJson({
  'id': id,
  'name': id,
  'standard_portion_size': size,
  'standard_portion_unit': unit,
  'calories_kcal': values[0],
  'protein_g': values[1],
  'carbohydrates_g': values[2],
  'fat_g': values[3],
  'allergen_tags': [],
  'is_custom': id.startsWith('custom-'),
});

DietPlanFood _portion(
  String id,
  double amount, {
  String unit = 'g',
  DietPlanMealSlot? slot,
}) =>
    DietPlanFood(foodId: id, name: id, unit: unit, amount: amount, slot: slot);

void _expectValues(NutritionValues? actual, List<double> expected) {
  expect(actual, isNotNull);
  expect(actual!.caloriesKcal, closeTo(expected[0], 0.000001));
  expect(actual.proteinGrams, closeTo(expected[1], 0.000001));
  expect(actual.carbohydrateGrams, closeTo(expected[2], 0.000001));
  expect(actual.fatGrams, closeTo(expected[3], 0.000001));
}
