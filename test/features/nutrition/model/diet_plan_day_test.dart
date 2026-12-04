import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DietPlanDay', () {
    test(
      'preserves day, meal and food order with flexible titles and notes',
      () {
        final days = DietPlanDay.readList([
          {
            'meals': [
              {
                'title': ' Early morning ',
                'note': '  Warm water first  ',
                'items': [
                  {
                    'food_id': 'chiura-taichin',
                    'name': 'Chiura',
                    'unit': 'g',
                    'amount_text': '50–60 gms',
                  },
                ],
              },
              {
                'title': 'Breakfast',
                'items': [
                  {
                    'food_id': 'bhat-cooked',
                    'name': 'Bhat',
                    'unit': 'g',
                    'amount': 150,
                  },
                ],
              },
            ],
          },
          {
            'meals': [
              {'title': 'Lunch', 'items': <Object?>[]},
            ],
          },
        ]);

        expect(days, hasLength(2));
        expect(days.first.meals.map((meal) => meal.title), [
          'Early morning',
          'Breakfast',
        ]);
        expect(days.first.meals.first.note, 'Warm water first');
        expect(days.first.meals.last.note, isNull);
        expect(days.first.meals.first.foods.single.portionLabel, '50–60 gms');
        expect(days.first.meals.last.foods.single.portionLabel, '150 g');
        expect(days.last.meals.single.title, 'Lunch');
        expect(days.last.meals.single.foods, isEmpty);
      },
    );

    test('serializes the ordered structure with the right quantity fields', () {
      final days = DietPlanDay.readList([
        {
          'meals': [
            {
              'title': 'Breakfast',
              'note': 'Eat before 8 am',
              'items': [
                {
                  'food_id': 'chiura-taichin',
                  'name': 'Chiura',
                  'unit': 'g',
                  'amount_text': '50–60 gms',
                },
                {
                  'food_id': 'bhat-cooked',
                  'name': 'Bhat',
                  'unit': 'g',
                  'amount': 100,
                },
              ],
            },
          ],
        },
        {
          'meals': [
            {'title': 'Dinner', 'items': <Object?>[]},
          ],
        },
      ]);

      expect(days.map((day) => day.toJson()).toList(), [
        {
          'meals': [
            {
              'title': 'Breakfast',
              'note': 'Eat before 8 am',
              'items': [
                {'food_id': 'chiura-taichin', 'amount_text': '50–60 gms'},
                {'food_id': 'bhat-cooked', 'amount': 100.0},
              ],
            },
          ],
        },
        {
          'meals': [
            {'title': 'Dinner', 'items': <Object?>[]},
          ],
        },
      ]);
    });

    test('treats missing days and meals as empty for legacy records', () {
      expect(DietPlanDay.readList(null), isEmpty);
      expect(DietPlanMeal.readList(null), isEmpty);
      expect(DietPlanDay.readList(<Object?>[]), isEmpty);
    });

    test('rejects malformed days, meals, notes and foods', () {
      final invalid = <Object?>[
        'days',
        [null],
        [<String, Object?>{}],
        [
          {'meals': 'Breakfast'},
        ],
        [
          {
            'meals': [null],
          },
        ],
        [
          {
            'meals': [<String, Object?>{}],
          },
        ],
        [
          {
            'meals': [
              {'title': '   '},
            ],
          },
        ],
        [
          {
            'meals': [
              {'title': 'x' * 61},
            ],
          },
        ],
        [
          {
            'meals': [
              {'title': 'Breakfast', 'note': 'x' * 201},
            ],
          },
        ],
        [
          {
            'meals': [
              {'title': 'Breakfast', 'note': 12},
            ],
          },
        ],
        [
          {
            'meals': [
              {'title': 'Breakfast', 'items': 'food'},
            ],
          },
        ],
        [
          {
            'meals': [
              {
                'title': 'Breakfast',
                'items': [
                  {'food_id': 'bhat-cooked', 'name': 'Bhat', 'unit': 'g'},
                ],
              },
            ],
          },
        ],
      ];

      for (final value in invalid) {
        expect(
          () => DietPlanDay.readList(value),
          throwsFormatException,
          reason: '$value',
        );
      }
    });
  });
}
