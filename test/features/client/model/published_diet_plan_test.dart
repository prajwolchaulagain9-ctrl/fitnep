import 'package:fitnep/model/authorization/diet_plan.dart';
import 'package:fitnep/model/client/published_diet_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    "Given catalogue meals with the same name, when they are grouped by day, then they stay separate and portions are totaled by day",
    () {
      final plan = _plan({
        'days': [
          {
            'meals': [
              _meal('Snack', [
                _portion(amount: 50),
                _portion(hasNutrition: false),
              ]),
              _meal('Snack', [_portion(amount: 150)]),
            ],
          },
          {
            'meals': [
              _meal('Breakfast', [_portion()]),
            ],
          },
        ],
      });

      final day = plan.nutritionForDay(1);
      expect(day.meals.map((meal) => meal.title), ['Snack', 'Snack']);
      expect(day.meals.first.total.values?.caloriesKcal, 60);
      expect(day.meals.first.total.excludedPortions, 1);
      expect(day.meals.last.total.values?.caloriesKcal, 180);
      expect(day.total.values, (
        caloriesKcal: 240.0,
        proteinGrams: 8.0,
        carbohydrateGrams: 36.0,
        fatGrams: 4.0,
      ));
      expect(day.total.excludedPortions, 1);
      expect(plan.nutritionForDay(2).total.values?.caloriesKcal, 120);
    },
  );

  test(
    "Given older scheduled portions, when they are grouped, then zero stays distinct from missing",
    () {
      final plan = _plan({
        'food_items': [
          _portion(day: 1, meal: 'dinner', hasNutrition: false),
          _portion(),
          _portion(day: 1, meal: 'breakfast', zeroNutrition: true),
          _portion(day: 2, meal: 'breakfast'),
        ],
      });

      final day = plan.nutritionForDay(1);
      expect(day.meals.map((meal) => meal.title), ['Breakfast', 'Dinner']);
      expect(day.meals.first.total.values?.caloriesKcal, 0);
      expect(day.meals.last.total.values, isNull);
      expect(day.total.values?.caloriesKcal, 0);
      expect(day.total.excludedPortions, 1);
      expect(plan.nutritionForDay(2).total.values?.caloriesKcal, 120);
      expect(plan.nutritionForDay(3).total.values, isNull);
    },
  );

  test("Given older text-only plans, when nutrition is read, then it stays unavailable", () {
    final structured = _plan({
      'days': [
        const DietPlanDay(1, [
          DietPlanMeal(
            type: DietMealType.lunch,
            foods: [DietPlanFood(name: 'Dal', portion: '1 bowl')],
            notes: '',
          ),
        ]).toJson(),
      ],
    });
    expect(structured.nutritionForDay(1).meals.single.title, 'Lunch');
    expect(structured.nutritionForDay(1).meals.single.total.values, isNull);
    expect(structured.nutritionForDay(1).total.values, isNull);

    final legacy = _plan({
      'meal_days': [
        {
          'meals': [
            {
              'food_ids': ['dal'],
            },
          ],
        },
      ],
    });
    expect(legacy.scheduleDays, [1]);
    expect(legacy.nutritionForDay(1).total.values, isNull);
  });
}

PublishedDietPlan _plan(Map<String, dynamic> fields) =>
    PublishedDietPlan.fromJson({'id': 'published-plan', ...fields})!;

Map<String, Object> _meal(String title, List<Map<String, Object>> items) => {
  'title': title,
  'items': items,
};

Map<String, Object> _portion({
  int amount = 100,
  int? day,
  String? meal,
  bool hasNutrition = true,
  bool zeroNutrition = false,
}) => {
  'food_id': 'food',
  'name': 'Food',
  'amount': amount,
  'unit': 'g',
  if (day != null && meal != null) 'slot': {'day': day, 'meal': meal},
  if (hasNutrition)
    'nutrition': {
      'standard_portion_size': 100,
      'calories_kcal': zeroNutrition ? 0 : 120,
      'protein_g': zeroNutrition ? 0 : 4,
      'carbohydrates_g': zeroNutrition ? 0 : 18,
      'fat_g': zeroNutrition ? 0 : 2,
    },
};
