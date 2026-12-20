import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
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

    test('reads a manually added food and re-saves every detail', () {
      // Stored by the server since Phase 1 (2026-12-18). Only the plan holds
      // a manual food's details, so the app sends them all back (Phase 2).
      final days = DietPlanDay.readList([
        {
          'meals': [
            {
              'title': 'Breakfast',
              'items': [
                {
                  'food_id': 'manual-a1b2c3d4',
                  'source': 'manual',
                  'name': 'Homemade millet porridge',
                  'unit': 'bowl',
                  'amount': 1,
                  'preparation': 'Cooked with water, no added sugar.',
                  'allergen_tags': ['Millet'],
                  'entered_nutrition': {'calories_kcal': 210},
                },
              ],
            },
          ],
        },
      ]);
      final food = days.single.meals.single.foods.single;
      expect(food.name, 'Homemade millet porridge');
      expect(food.unit, 'bowl');
      expect(food.nutrition, isNull);
      expect(food.isManual, isTrue);
      expect(food.preparation, 'Cooked with water, no added sugar.');
      expect(food.allergenTags, ['Millet']);
      expect(food.enteredNutrition?.caloriesKcal, 210);
      expect(food.enteredNutrition?.label, '210 kcal');
      expect(days.single.toJson(), {
        'meals': [
          {
            'title': 'Breakfast',
            'items': [
              {
                'food_id': 'manual-a1b2c3d4',
                'source': 'manual',
                'name': 'Homemade millet porridge',
                'unit': 'bowl',
                'amount': 1.0,
                'preparation': 'Cooked with water, no added sugar.',
                'allergen_tags': ['Millet'],
                'entered_nutrition': {'calories_kcal': 210.0},
              },
            ],
          },
        ],
      });
    });

    test('keeps a catalogue food\'s preparation note and tags on edits', () {
      final food = DietPlanDay.readList([
        {
          'meals': [
            {
              'title': 'Breakfast',
              'items': [
                {
                  'food_id': 'chiura-taichin',
                  'name': 'Chiura',
                  'unit': 'g',
                  'amount_text': '50–60 gms',
                  'preparation': 'Soaked for 10 minutes',
                  'allergen_tags': ['rice'],
                },
              ],
            },
          ],
        },
      ]).single.meals.single.foods.single;
      expect(food.isManual, isFalse);
      expect(food.toSelection(), {
        'food_id': 'chiura-taichin',
        'amount_text': '50–60 gms',
        'preparation': 'Soaked for 10 minutes',
      });
      final edited = food.withPortion(amount: 50, preparation: null);
      expect(edited.allergenTags, ['rice']);
      expect(edited.toSelection(), {
        'food_id': 'chiura-taichin',
        'amount': 50.0,
      });
      final typed = DietPlanFood.manual(name: 'Tea', unit: 'cup', amount: 1);
      expect(typed.isManual, isTrue);
      expect(typed.foodId, matches(RegExp(r'^manual-[a-z0-9]{24}$')));
      expect(typed.enteredNutrition, isNull);
    });
  });
}
