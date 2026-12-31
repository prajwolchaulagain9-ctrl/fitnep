import 'dart:convert';
import 'dart:io';

import 'package:fitnep/health_assessment/models/client_intake.dart';
import 'package:fitnep/nutrition/models/day_plan_food_checks.dart';
import 'package:fitnep/nutrition/models/diet_plan_food.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DayPlanFoodChecks conflict IDs (shared with the server)', () {
    // The server test (functions/test/diet_plan_days.test.ts) reads the same
    // file, so the app writes acknowledgements the server accepts.
    final fixture = jsonDecode(
      File('functions/test/fixtures/allergy_conflict_ids.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

    // The server decides, but the editor warns first. Reading one shared list
    // of cases keeps both from drifting apart on an allergy.
    test('Given each food in the fixture shared with the server, when conflict checks run, then they find the same conflicts', () {
      expect(cases.length, greaterThanOrEqualTo(10));
      for (final entry in cases) {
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
          reason: '${entry['name']}',
        );
      }
    });
  });
}
