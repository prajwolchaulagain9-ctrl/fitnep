import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/view/nutrition/widgets/food_catalogue_picker.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// US21 Phase 5: the shared US20 food picker's optional hideNutrition
// setting. Fictional foods only.

class _CatalogueApi extends Fake implements AuthorizationRepository {
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async => {
    'foods': [
      {
        'id': 'peanuts-roasted',
        'name': 'Test roasted peanuts',
        'standard_portion_size': 100,
        'standard_portion_unit': 'g',
        'calories_kcal': 570,
        'protein_g': 26.2,
        'carbohydrates_g': 26.7,
        'fat_g': 39.8,
        'allergen_tags': ['peanut'],
        'is_custom': false,
      },
      {
        'id': 'custom-${'a' * 64}',
        'name': 'Test millet flakes',
        'standard_portion_size': 30,
        'standard_portion_unit': 'g',
        'calories_kcal': 110,
        'protein_g': 3,
        'carbohydrates_g': 22,
        'fat_g': 1,
        'allergen_tags': <String>[],
        'is_custom': true,
      },
    ],
  };
}

Future<void> _openPicker(WidgetTester tester, {bool? hideNutrition}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        foodCatalogueRepositoryProvider.overrideWithValue(
          FoodCatalogueRepository(_CatalogueApi()),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => hideNutrition == null
                    ? const FoodCataloguePicker()
                    : FoodCataloguePicker(hideNutrition: hideNutrition),
              ),
              child: const Text('Open picker'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open picker'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    "Given the food catalogue picker, when it opens, then catalogue nutrition shows by default, as before",
    (tester) async {
      await _openPicker(tester);
      expect(find.text('Test roasted peanuts'), findsOneWidget);
      expect(find.text('Per 100 g'), findsOneWidget);
      expect(find.text('570 kcal'), findsOneWidget);
      expect(find.text('26.2 g protein'), findsOneWidget);
      expect(find.text('26.7 g carbs'), findsOneWidget);
      expect(find.text('39.8 g fat'), findsOneWidget);
      expect(find.text('Per 30 g'), findsOneWidget);
      expect(find.text('110 kcal'), findsOneWidget);
      expect(find.text('Custom'), findsOneWidget);
      expect(find.text('Allergens: peanut'), findsOneWidget);
      expect(find.textContaining('Measured in'), findsNothing);
    },
  );

  testWidgets(
    "Given an explicit false value, when the picker opens, then it matches the default",
    (tester) async {
      await _openPicker(tester, hideNutrition: false);
      expect(find.text('570 kcal'), findsOneWidget);
      expect(find.text('Per 100 g'), findsOneWidget);
    },
  );

  testWidgets(
    "Given hideNutrition is on, when the picker shows, then calories and macros are hidden but name, unit, Custom, and allergens stay",
    (tester) async {
      await _openPicker(tester, hideNutrition: true);
      expect(find.text('Test roasted peanuts'), findsOneWidget);
      expect(find.text('Test millet flakes'), findsOneWidget);
      expect(find.text('Measured in g'), findsNWidgets(2));
      expect(find.text('Custom'), findsOneWidget);
      expect(find.text('Allergens: peanut'), findsOneWidget);
      for (final hidden in [
        'kcal',
        'protein',
        'carbs',
        ' fat',
        'Calories',
        'Per ',
      ]) {
        expect(find.textContaining(hidden), findsNothing, reason: hidden);
      }
      // The custom-food entry stays available.
      expect(find.byTooltip('Add a custom food'), findsOneWidget);
    },
  );
}
