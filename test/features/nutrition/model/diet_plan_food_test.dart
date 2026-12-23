import 'package:fitnep/model/nutrition/diet_plan_food.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DietPlanFood', () {
    test("Given exact numeric amounts, when a plan food is built, then the amounts stay unchanged", () {
      final food = DietPlanFood.readList([
        {
          'food_id': 'bhat-cooked',
          'name': 'Bhat (cooked rice)',
          'unit': 'g',
          'amount': 150.5,
        },
      ]).single;

      expect(food.amount, 150.5);
      expect(food.amountText, isNull);
      expect(food.portionLabel, '150.5 g');
      expect(food.toSelection(), {'food_id': 'bhat-cooked', 'amount': 150.5});
      expect(food.isCustom, isFalse);
    });

    test("Given text and range quantities, when a plan food is built, then they are stored verbatim without estimating", () {
      final foods = DietPlanFood.readList([
        {
          'food_id': 'chiura-taichin',
          'name': 'Chiura',
          'unit': 'g',
          'amount_text': '  50–60 gms  ',
        },
        {
          'food_id': 'egg-hard-boiled',
          'name': 'Egg',
          'unit': 'pcs',
          'amount_text': '2–3 pcs',
        },
      ]);

      expect(foods.map((food) => food.amountText), ['50–60 gms', '2–3 pcs']);
      expect(foods.map((food) => food.amount), [null, null]);
      expect(foods.first.portionLabel, '50–60 gms');
      expect(foods.first.toSelection(), {
        'food_id': 'chiura-taichin',
        'amount_text': '50–60 gms',
      });
      expect(foods.first.toSelection(), isNot(contains('amount')));
    });

    test("Given custom foods in either quantity mode, when they are checked, then custom foods are recognised in both modes", () {
      final foods = DietPlanFood.readList([
        {
          'food_id': 'custom-${'a' * 64}',
          'name': 'Custom smoothie',
          'unit': 'ml',
          'amount': 175,
        },
      ]);

      expect(foods.single.isCustom, isTrue);
      expect(foods.single.portionLabel, '175 ml');
    });

    test("Given allergen tags and acknowledgment reasons, when a plan food is read, then both are preserved", () {
      final food = DietPlanFood.readList([
        {
          'food_id': 'dudh-cow',
          'name': "Dudh (cow's milk)",
          'unit': 'ml',
          'amount': 150,
          'allergen_tags': [' milk '],
          'acknowledgements': [
            {
              'conflict': 'allergy:milk',
              'reason': ' Client tolerates small amounts. ',
            },
          ],
        },
      ]).single;

      expect(food.allergenTags, ['milk']);
      expect(food.acknowledgements, {
        'allergy:milk': 'Client tolerates small amounts.',
      });
      final updated = food.withAcknowledgements({
        'allergy:milk': 'Updated clinical reason',
        'restriction:vegan': 'Temporary exception',
      });
      expect(updated.allergenTags, ['milk']);
      expect(updated.acknowledgements, {
        'allergy:milk': 'Updated clinical reason',
        'restriction:vegan': 'Temporary exception',
      });
      expect(updated.toSelection(), {'food_id': 'dudh-cow', 'amount': 150});
      expect(food.toSelection(), isNot(contains('allergen_tags')));
      expect(food.toSelection(), isNot(contains('acknowledgements')));
    });

    test("Given malformed allergen or acknowledgment metadata, when a plan food is parsed, then it is rejected", () {
      final invalid = <Map<String, Object>>[
        {
          'food_id': 'dudh-cow',
          'name': 'Milk',
          'unit': 'ml',
          'amount': 150,
          'allergen_tags': 'milk',
        },
        {
          'food_id': 'dudh-cow',
          'name': 'Milk',
          'unit': 'ml',
          'amount': 150,
          'allergen_tags': ['  '],
        },
        {
          'food_id': 'dudh-cow',
          'name': 'Milk',
          'unit': 'ml',
          'amount': 150,
          'acknowledgements': [
            {'conflict': '', 'reason': 'Reason'},
          ],
        },
        {
          'food_id': 'dudh-cow',
          'name': 'Milk',
          'unit': 'ml',
          'amount': 150,
          'acknowledgements': [
            {'conflict': 'allergy:milk', 'reason': '  '},
          ],
        },
      ];
      for (final food in invalid) {
        expect(
          () => DietPlanFood.readList([food]),
          throwsFormatException,
          reason: '$food',
        );
      }
    });

    test("Given custom-food IDs, when they are checked, then the backend custom-food ID rule matches exactly", () {
      DietPlanFood food(String id) =>
          DietPlanFood(foodId: id, name: 'Food', unit: 'g', amount: 100);

      expect(food('custom-${'a' * 64}').isCustom, isTrue);
      expect(food('custom-smoothie').isCustom, isFalse);
      expect(food('custom-${'A' * 64}').isCustom, isFalse);
      expect(food('bhat-cooked').isCustom, isFalse);
    });

    test(
      "Given missing, duplicate, empty, overlong, or malformed quantities, when a plan food is parsed, then they are rejected",
      () {
        final invalid = <Object?>[
          'foods',
          [null],
          [
            {'food_id': 'bhat-cooked', 'name': 'Bhat', 'unit': 'g'},
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount': 150,
              'amount_text': '150 g',
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount_text': '   ',
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount_text': 'x' * 41,
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount_text': '50\n60 gms',
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount': '150',
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount': 0,
            },
          ],
          [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount': double.infinity,
            },
          ],
        ];

        for (final value in invalid) {
          expect(
            () => DietPlanFood.readList(value),
            throwsFormatException,
            reason: '$value',
          );
        }
        expect(DietPlanFood.readList(null), isEmpty);
      },
    );

    test("Given a plan food constructor call, when it runs, then it requires exactly one quantity", () {
      expect(
        () => DietPlanFood(
          foodId: 'bhat-cooked',
          name: 'Bhat',
          unit: 'g',
          amount: 150,
          amountText: '150 g',
        ),
        throwsAssertionError,
      );
    });
  });
}
