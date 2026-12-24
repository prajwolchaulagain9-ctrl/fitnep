import 'package:fitnep/model/authorization/diet_plan_conflicts.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:flutter_test/flutter_test.dart';

ClientIntake _intake({
  List<String> allergies = const [],
  String restrictions = '',
}) => ClientIntake(
  clientId: 'client',
  allergies: allergies,
  medicalConditions: const [],
  sections: [
    if (restrictions.isNotEmpty)
      ClientIntakeSection(
        title: 'Restrictions',
        fields: [
          ClientIntakeField(label: 'Dietary restrictions', value: restrictions),
        ],
      ),
  ],
  submittedAt: null,
  updatedAt: null,
);

void main() {
  group('DietPlanChecks', () {
    test("Given allergies and vegetarian or vegan restrictions, when plan conflicts are checked, then the conflicts are detected", () {
      final checks = DietPlanChecks(
        _intake(allergies: ['Dairy'], restrictions: 'Vegetarian; Vegan'),
      );

      final dairy = checks.structuredConflicts(
        foodId: 'dudh-cow',
        name: "Dudh (cow's milk)",
        allergenTags: ['milk'],
      );
      expect(dairy.keys, containsAll(['allergy:milk', 'restriction:vegan']));
      expect(dairy, isNot(contains('restriction:vegetarian')));

      final fish = checks.structuredConflicts(
        foodId: 'rohu-raw',
        name: 'Rahu machha (raw rohu)',
        allergenTags: ['fish'],
      );
      expect(fish, contains('restriction:vegan'));
      expect(fish, isNot(contains('allergy:fish')));
    });

    test("Given tree nut and peanut allergies, when plan conflicts are checked, then tree nut allergies are treated separately from peanut allergies", () {
      final treeNut = DietPlanChecks(_intake(allergies: ['Tree nuts']));
      expect(
        treeNut.structuredConflicts(
          foodId: 'peanut-butter',
          name: 'Peanut butter',
          allergenTags: ['peanut'],
        ),
        isEmpty,
      );
      expect(
        treeNut
            .structuredConflicts(
              foodId: 'almond',
              name: 'Almond',
              allergenTags: ['almond'],
            )
            .keys,
        contains('allergy:tree nut'),
      );

      final genericNuts = DietPlanChecks(_intake(allergies: ['Nuts']));
      expect(
        genericNuts
            .structuredConflicts(
              foodId: 'peanut-butter',
              name: 'Peanut butter',
              allergenTags: ['peanut'],
            )
            .keys,
        contains('allergy:peanut'),
      );
    });

    test("Given catalogue food tags, when vegetarian and vegan checks run, then catalogue tags are used", () {
      final vegetarian = DietPlanChecks(_intake(restrictions: 'Vegetarian'));
      expect(
        vegetarian
            .structuredConflicts(
              foodId: 'chicken-breast-roasted',
              name: 'Chicken breast (roasted, skinless)',
              allergenTags: const [],
            )
            .keys,
        contains('restriction:vegetarian'),
      );
      expect(
        vegetarian.structuredConflicts(
          foodId: 'dudh-cow',
          name: "Dudh (cow's milk)",
          allergenTags: ['milk'],
        ),
        isEmpty,
      );

      final vegan = DietPlanChecks(_intake(restrictions: 'Vegan'));
      expect(
        vegan
            .structuredConflicts(
              foodId: 'dudh-cow',
              name: "Dudh (cow's milk)",
              allergenTags: ['milk'],
            )
            .keys,
        contains('restriction:vegan'),
      );
    });

    test("Given a conflict key has a blank reason, when reasons are checked, then every conflict key requires a nonblank written reason", () {
      const conflicts = {
        'allergy:milk': 'Allergy conflict: milk',
        'restriction:vegan': "Conflicts with the client's vegan diet",
      };
      expect(
        hasUnacknowledgedDietPlanConflicts(conflicts, {
          'allergy:milk': 'Reviewed',
        }),
        isTrue,
      );
      expect(
        hasUnacknowledgedDietPlanConflicts(conflicts, {
          'allergy:milk': 'Reviewed',
          'restriction:vegan': '   ',
        }),
        isTrue,
      );
      expect(
        hasUnacknowledgedDietPlanConflicts(conflicts, {
          'allergy:milk': 'Reviewed',
          'restriction:vegan': 'Approved',
        }),
        isFalse,
      );
    });
  });
}
