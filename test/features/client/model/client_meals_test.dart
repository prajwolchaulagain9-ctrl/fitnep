import 'package:fitnep/model/authorization/diet_plan.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('selects the latest published plan and advances at Nepal midnight', () {
    final plans = [
      {
        'status': 'published',
        'created_at': '2026-11-20T00:00:00Z',
        'published_at': '2026-12-01T19:00:00Z',
        'days': [
          DietPlanDay(1, [_breakfast('Oats')]).toJson(),
          DietPlanDay(2, [_breakfast('Chiura')]).toJson(),
          const DietPlanDay(3).toJson(),
        ],
      },
      {
        'status': 'published',
        'created_at': '2026-11-25T00:00:00Z',
        'published_at': '2026-12-01T00:00:00Z',
        'days': [
          DietPlanDay(3, [_breakfast('Old plan')]).toJson(),
        ],
      },
      {'status': 'draft', 'created_at': '2026-12-02T00:00:00Z'},
    ];

    final beforeMidnight = clientMealsForDate(
      plans,
      DateTime.utc(2026, 12, 2, 18, 14),
    );
    final afterMidnight = clientMealsForDate(
      plans,
      DateTime.utc(2026, 12, 2, 18, 15),
    );
    expect(beforeMidnight.single.foods.single.name, 'Oats');
    expect(afterMidnight.single.foods.single.name, 'Chiura');
    expect(clientMealsForDate(plans, DateTime.utc(2026, 12, 4)), isEmpty);
    expect(clientMealsForDate(plans, DateTime.utc(2026, 12, 20)), isEmpty);
  });

  test('keeps catalogue quantities without inventing a scheduled time', () {
    final plan = {
      'status': 'published',
      'created_at': '2026-12-01T00:00:00Z',
      'days': [
        {
          'meals': [
            {
              'title': 'Lunch',
              'items': [
                {'food_id': 'rice', 'name': 'Rice', 'unit': 'g', 'amount': 150},
                {
                  'food_id': 'dal',
                  'name': 'Dal',
                  'unit': 'g',
                  'amount_text': '1 bowl',
                },
              ],
            },
          ],
        },
      ],
    };

    final meal = clientMealsForDate([plan], DateTime.utc(2026, 12, 1)).single;
    expect(meal.name, 'Lunch');
    expect(meal.time, isNull);
    expect(meal.foods, [
      (name: 'Rice', portion: '150 g'),
      (name: 'Dal', portion: '1 bowl'),
    ]);
  });

  test('only uses legacy foods assigned to the selected day', () {
    final plan = {
      'status': 'published',
      'created_at': '2026-12-01T00:00:00Z',
      'food_items': [
        {
          'food_id': 'milk',
          'name': 'Milk',
          'unit': 'ml',
          'amount': 200,
          'slot': {'day': 2, 'meal': 'snack'},
        },
        {'food_id': 'dal', 'name': 'Dal', 'unit': 'g', 'amount': 100},
      ],
      'foods': [
        {'id': 'rice', 'name': 'Rice'},
      ],
      'meal_days': [
        {
          'meals': [
            {
              'food_ids': ['rice'],
            },
          ],
        },
      ],
    };

    final firstDay = clientMealsForDate([plan], DateTime.utc(2026, 12, 1));
    expect(firstDay.single.foods.single, (name: 'Rice', portion: null));
    final secondDay = clientMealsForDate([plan], DateTime.utc(2026, 12, 2));
    expect(secondDay.single.name, 'Snack');
    expect(secondDay.single.foods.single, (name: 'Milk', portion: '200 ml'));
  });
}

DietPlanMeal _breakfast(String name) => DietPlanMeal(
  type: DietMealType.breakfast,
  time: '07:30',
  foods: [DietPlanFood(name: name, portion: '1 bowl')],
  notes: '',
);
