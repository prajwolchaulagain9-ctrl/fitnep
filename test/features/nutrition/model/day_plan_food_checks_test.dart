import 'dart:convert';
import 'dart:io';

import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/nutrition/day_plan_food_checks.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart';
import 'package:flutter_test/flutter_test.dart';

ClientIntake _intake({
  List<String> allergies = const [],
  String restrictions = 'None',
  String preference = 'Non-vegetarian',
}) => ClientIntake(
  clientId: 'client',
  allergies: allergies,
  medicalConditions: const [],
  submittedAt: null,
  updatedAt: null,
  sections: [
    ClientIntakeSection(
      title: 'Food and dietary habits',
      fields: [
        ClientIntakeField(label: 'Food preference', value: preference),
        ClientIntakeField(label: 'Dietary restrictions', value: restrictions),
      ],
    ),
  ],
);

DietPlanFood _typed(
  String name, {
  String? preparation,
  List<String> tags = const [],
}) => DietPlanFood.manual(
  name: name,
  unit: 'serving',
  amount: 1,
  preparation: preparation,
  allergenTags: tags,
);

DietPlanFood _catalogue(
  String name, {
  List<String> tags = const [],
  String? preparation,
}) => DietPlanFood(
  foodId: 'catalogue-food',
  name: name,
  unit: 'g',
  amount: 100,
  allergenTags: tags,
  preparation: preparation,
);

void main() {
  group('DayPlanFoodChecks allergies (mirror the server)', () {
    final checks = DayPlanFoodChecks(
      _intake(allergies: ['Peanuts', 'Strawberry']),
    );

    test("Given typed food names, tags, and preparation notes, when day plan checks run, then checks match typed names, tags, and notes", () {
      expect(checks.allergyConflict(_typed('Peanut butter toast')), isTrue);
      expect(
        checks.allergyConflict(_typed('Toast', tags: ['Groundnut'])),
        isTrue,
      );
      expect(
        checks.allergyConflict(
          _typed('Toast', preparation: 'Spread with peanut butter'),
        ),
        isTrue,
      );
      expect(checks.allergyConflict(_typed('Strawberry smoothie')), isTrue);
      expect(
        checks.allergyConflict(
          _catalogue('Chiura', preparation: 'Fried in groundnut oil'),
        ),
        isTrue,
      );
    });

    test("Given safe foods and catalogue names, when day plan checks run, then they are left alone", () {
      expect(
        checks.allergyConflict(_typed('Plain toast', tags: ['Wheat'])),
        isFalse,
      );
      // A catalogue food is checked by its tags, not its name (as on the server).
      expect(checks.allergyConflict(_catalogue('Peanut chikki')), isFalse);
      expect(
        checks.allergyConflict(_catalogue('Peanut chikki', tags: ['peanut'])),
        isTrue,
      );
      expect(
        DayPlanFoodChecks(_intake(allergies: ['Nuts']))
            .allergyConflict(_typed('Coconut water')),
        isFalse,
      );
      expect(
        DayPlanFoodChecks(null).allergyConflict(_typed('Peanut butter')),
        isFalse,
      );
    });
  });

  group('DayPlanFoodChecks dietary restrictions (advisory)', () {
    test("Given meat in a vegetarian restriction or food preference, when day plan checks run, then a warning shows", () {
      final restricted = DayPlanFoodChecks(_intake(restrictions: 'Vegetarian'));
      expect(
        restricted.restrictionWarnings(_catalogue('Chicken breast (roasted)')),
        ["Conflicts with the client's vegetarian diet"],
      );
      final preferred = DayPlanFoodChecks(_intake(preference: 'Vegetarian'));
      expect(preferred.hasRestrictions, isTrue);
      expect(preferred.restrictionWarnings(_typed('Khasi ko masu')), [
        "Conflicts with the client's vegetarian food preference",
      ]);
      expect(
        preferred.restrictionWarnings(
          _catalogue('Bhainsi ko dudh (buffalo milk)'),
        ),
        isEmpty,
      );
    });

    test("Given animal products in a vegan diet or named avoidances, when day plan checks run, then a warning shows", () {
      final vegan = DayPlanFoodChecks(_intake(restrictions: 'Vegan'));
      expect(vegan.restrictionWarnings(_typed('Paneer curry')), [
        "Conflicts with the client's vegan diet",
      ]);
      final noEgg = DayPlanFoodChecks(_intake(restrictions: 'No egg'));
      expect(noEgg.restrictionWarnings(_typed('Boiled egg')), [
        'Dietary restriction: egg',
      ]);
      final none = DayPlanFoodChecks(_intake());
      expect(none.restrictionWarnings(_typed('Chicken curry')), isEmpty);
    });
  });

  group('DayPlanFoodChecks conflict IDs (shared with the server)', () {
    // The server test (functions/test/diet_plan_days.test.ts) reads the same
    // file, so the app writes acknowledgements the server accepts.
    final fixture = jsonDecode(
      File('functions/test/fixtures/allergy_conflict_ids.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

    test("Given the food check fixture, when it runs, then it covers Nepali, romanised, and English cases", () {
      expect(cases.length, greaterThanOrEqualTo(10));
    });

    for (final entry in cases) {
      test(
        "Given the ${entry['name']} food case, when conflict checks run, then the result matches the shared fixture",
        () {
          final raw = entry['food'] as Map<String, dynamic>;
          final tags = [...?(raw['allergen_tags'] as List?)?.cast<String>()];
          final food = raw['source'] == 'manual'
              ? DietPlanFood.manual(
                  foodId: raw['food_id'] as String,
                  name: raw['name'] as String,
                  unit: raw['unit'] as String,
                  amount: (raw['amount'] as num).toDouble(),
                  preparation: raw['preparation'] as String?,
                  allergenTags: tags,
                )
              : DietPlanFood(
                  foodId: raw['food_id'] as String,
                  name: raw['name'] as String,
                  unit: raw['unit'] as String,
                  amount: (raw['amount'] as num).toDouble(),
                  preparation: raw['preparation'] as String?,
                  allergenTags: tags,
                );
          final checks = DayPlanFoodChecks(
            ClientIntake(
              clientId: 'client',
              allergies: (entry['allergies'] as List).cast<String>(),
              medicalConditions: const [],
              sections: const [],
              submittedAt: null,
              updatedAt: null,
            ),
          );
          expect(
            checks.conflicts(food).keys.toSet(),
            (entry['conflicts'] as List).cast<String>().toSet(),
          );
        },
      );
    }

    test("Given a saved food without tags, when day plan checks run, then catalogue tags stand in", () {
      final checks = DayPlanFoodChecks(_intake(allergies: ['दूध']));
      const saved = DietPlanFood(
        foodId: 'paneer-plain',
        name: 'Paneer',
        unit: 'g',
        amount: 50,
      );
      expect(checks.conflicts(saved), isEmpty);
      expect(checks.conflicts(saved, allergenTags: ['milk']).keys, [
        'allergy:milk',
      ]);
    });

    test("Given an allergy is reported, when day plan checks run, then allergy:reported is only a fallback", () {
      final checks = DayPlanFoodChecks(_intake(allergies: ['milk']));
      // A known allergen name gives its own ID, never the fallback.
      expect(checks.conflicts(_typed('दूध चिया')).keys, ['allergy:दूध']);
      expect(checks.conflicts(_typed('Toast', preparation: 'with दही')).keys, [
        'allergy:दही',
      ]);
    });
  });
}
