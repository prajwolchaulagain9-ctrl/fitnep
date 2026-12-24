import 'dart:async';

import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_editor.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_nutrition_summary.dart';
import 'package:fitnep/view/nutrition/widgets/food_catalogue_picker.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _name = 'Chiura (Taichin beaten rice)';

class _CatalogueApi extends Fake implements AuthorizationRepository {
  final queries = <String>[];
  Map<String, dynamic>? customFood;

  /// Further catalogue foods, as ID to current allergen tags.
  Map<String, List<String>> tagged = const {};
  bool fail = false;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path == 'food-catalogue/custom') {
      expect(method, 'POST');
      customFood = {'id': 'custom-${'a' * 64}', ...data!, 'is_custom': true};
      return {'food': customFood};
    }
    expect(path, 'food-catalogue');
    final search = query!['search'] as String;
    queries.add(search);
    if (fail) {
      throw const AuthorizationFailure('Could not read the food catalogue.');
    }
    return {
      'foods': [
        for (final MapEntry(key: id, value: tags) in tagged.entries)
          {
            'id': id,
            'name': id,
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'calories_kcal': 100,
            'protein_g': 1,
            'carbohydrates_g': 1,
            'fat_g': 1,
            'allergen_tags': tags,
            'is_custom': id.startsWith('custom-'),
          },
        if (customFood case final food? when food['name'] == search) food,
        if (search == '' || search == 'चिउरा')
          {
            'id': 'chiura-taichin',
            'name': _name,
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'calories_kcal': 360,
            'protein_g': 7.68,
            'carbohydrates_g': 77.9,
            'fat_g': 1.94,
            'allergen_tags': <String>[],
            'is_custom': false,
          },
        if (search == 'cooked rice')
          {
            'id': 'bhat-cooked',
            'name': 'Bhat (cooked rice)',
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'calories_kcal': 129,
            'protein_g': 2.5,
            'carbohydrates_g': 29.4,
            'fat_g': 0.17,
            'allergen_tags': <String>[],
            'is_custom': false,
          },
        if (search == 'legacy soup')
          {
            'id': 'legacy-soup',
            'name': 'Legacy soup',
            'standard_portion_size': 100,
            'standard_portion_unit': 'g',
            'calories_kcal': 129,
            'protein_g': 2.5,
            'carbohydrates_g': 29.4,
            'fat_g': 0.17,
            'allergen_tags': <String>[],
            'is_custom': false,
          },
      ],
    };
  }
}

Future<void> _openEditor(
  WidgetTester tester, {
  required ThemeData theme,
  required Size size,
  required _CatalogueApi api,
  required Future<String?> Function(Map<String, dynamic>) onSave,
  Map<String, dynamic>? plan,
  String? clientId,
  String? viewerId,
  ClientIntake? intake,
  Future<void>? intakeReady,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: 'dietitian',
            role: FitNepRole.dietitian,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
        foodCatalogueRepositoryProvider.overrideWithValue(
          FoodCatalogueRepository(api),
        ),
        if (intake != null)
          clientIntakeProvider.overrideWith((ref, access) async {
            expect(access.clientId, clientId);
            expect(access.viewerId, viewerId);
            await intakeReady;
            return intake;
          }),
      ],
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => DietPlanEditor(
                  plan: plan,
                  onSave: onSave,
                  clientId: clientId,
                  viewerId: viewerId,
                ),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

Future<void> _selectScheduleOption(
  WidgetTester tester,
  String field,
  String option,
) async {
  final dropdown = find.byKey(ValueKey(field));
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  if (field == 'Plan day') {
    final picker = tester.widget<CupertinoPicker>(find.byType(CupertinoPicker));
    picker.scrollController!.jumpToItem(int.parse(option.split(' ').last) - 1);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select day'));
  } else {
    await tester.tap(find.text(option).last);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    "Given a plan with meal and day totals, when totals update, then they update before saving and exclusions are marked",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const incompleteSoup = {
        'food_id': 'legacy-soup',
        'name': 'Legacy soup',
        'unit': 'g',
        'nutrition': {
          'standard_portion_size': 100,
          'calories_kcal': 129,
          'protein_g': 2.5,
          'carbohydrates_g': 29.4,
          'fat_g': null,
        },
      };
      await _openEditor(
        tester,
        theme: AppTheme.dark,
        size: const Size(360, 690),
        api: _CatalogueApi(),
        onSave: (draft) async {
          submissions.add(draft);
          return null;
        },
        plan: {
          'title': 'Test plan',
          'description': 'Breakfast and lunch',
          'food_items': [
            {
              'food_id': 'chiura-taichin',
              'name': _name,
              'unit': 'g',
              'amount': 100,
              'slot': {'day': 1, 'meal': 'breakfast'},
            },
            {
              ...incompleteSoup,
              'amount': 120,
              'slot': {'day': 1, 'meal': 'lunch'},
            },
            {
              ...incompleteSoup,
              'amount': 50,
              'slot': {'day': 2, 'meal': 'lunch'},
            },
          ],
        },
      );

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      void expectTotal(String group, String value) {
        expect(
          find.descendant(
            of: find.widgetWithText(DietPlanNutritionSummary, group),
            matching: find.text(value),
          ),
          findsOneWidget,
        );
      }

      expectTotal('Day 1', '360 kcal');
      expectTotal('Day 1', '7.68 g protein');
      expectTotal('Day 1', '77.9 g carbs');
      expectTotal('Day 1', '1.94 g fat');
      expectTotal('Day 1', '1 portion excluded');
      expect(find.text('Nutrition totals unavailable'), findsNWidgets(3));
      expect(find.text('Nutrition unavailable'), findsNWidgets(2));

      await tap(find.widgetWithText(ListTile, _name));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Assigned amount').last,
        '150',
      );
      await tap(find.text('Use amount'));
      expectTotal('Breakfast', '540 kcal');
      expectTotal('Day 1', '540 kcal');

      await tap(find.widgetWithText(ListTile, _name));
      await tap(find.text('Replace food'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Search foods'),
        'cooked rice',
      );
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(ListTile, 'Bhat (cooked rice)'));
      await tap(find.text('Use amount').last);
      expectTotal('Breakfast', '129 kcal');

      await tap(find.text('Add food'));
      await tap(find.widgetWithText(ListTile, _name));
      await tap(find.byType(DropdownButtonFormField<int>).last);
      await tap(find.text('Day 1').last);
      await tap(find.text('Meal').last);
      await tap(find.text('Dinner').last);
      await tap(find.text('Use amount').last);
      expectTotal('Dinner', '360 kcal');
      expectTotal('Day 1', '489 kcal');

      await tap(find.byTooltip('Remove Bhat (cooked rice)'));
      expect(find.text('Breakfast'), findsNothing);
      expectTotal('Day 1', '360 kcal');

      await tap(find.widgetWithText(ListTile, 'Legacy soup').first);
      await tap(find.text('Replace food'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Search foods'),
        'legacy soup',
      );
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      await tap(
        find.descendant(
          of: find.byType(FoodCataloguePicker),
          matching: find.widgetWithText(ListTile, 'Legacy soup'),
        ),
      );
      await tap(find.text('Use amount').last);
      expectTotal('Lunch', '154.8 kcal');
      expectTotal('Day 1', '514.8 kcal');
      expectTotal('Day 2', '64.5 kcal');
      expectTotal('Day 1', '10.68 g protein');
      expectTotal('Day 1', '113.18 g carbs');
      expectTotal('Day 1', '2.14 g fat');
      expect(find.text('1 portion excluded'), findsNothing);
      expect(find.text('Nutrition unavailable'), findsNothing);
      expect(submissions, isEmpty);

      await tap(find.text('Save plan'));
      expect(submissions.single['food_items'], [
        {
          'food_id': 'legacy-soup',
          'amount': 120,
          'refresh_nutrition': true,
          'slot': {'day': 1, 'meal': 'lunch'},
        },
        {
          'food_id': 'legacy-soup',
          'amount': 50,
          'refresh_nutrition': true,
          'slot': {'day': 2, 'meal': 'lunch'},
        },
        {
          'food_id': 'chiura-taichin',
          'amount': 100,
          'slot': {'day': 1, 'meal': 'dinner'},
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a saved food, when it is added, then the plan reference unit is kept",
    (tester) async {
      final plan = {
        'title': 'Test plan',
        'description': 'Serving-based version',
        'food_items': [
          {
            'food_id': 'chiura-taichin',
            'name': _name,
            'unit': 'serving',
            'amount': 1.5,
            'nutrition': {
              'standard_portion_size': 1,
              'calories_kcal': 100,
              'protein_g': 2,
              'carbohydrates_g': 22,
              'fat_g': 0,
            },
          },
        ],
      };
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(420, 850),
        api: _CatalogueApi(),
        plan: plan,
        onSave: (_) async => null,
      );
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(FoodCataloguePicker),
          matching: find.text(_name),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('serving'), findsOneWidget);
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('1 serving'), findsOneWidget);
    },
  );

  testWidgets(
    "Given portions grouped by day, when a legacy portion joins a meal, then the portion joins the meal",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(420, 850),
        api: _CatalogueApi(),
        plan: {
          'title': 'Test plan',
          'description': 'Food portions across two days',
          'food_items': [
            {
              'food_id': 'dal-cooked',
              'name': 'Dal',
              'unit': 'g',
              'amount': 120,
              'slot': {'day': 2, 'meal': 'dinner'},
            },
            {
              'food_id': 'chiura-taichin',
              'name': _name,
              'unit': 'g',
              'amount': 150,
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      expect(find.text('Unscheduled'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      await tap(find.text(_name));
      await tap(find.byType(DropdownButtonFormField<int>));
      await tap(find.text('Day 1').last);
      await tap(find.text('Use amount'));
      expect(find.text('Choose a meal.'), findsOneWidget);
      await tap(find.text('Meal'));
      await tap(find.text('Lunch').last);
      await tap(find.text('Use amount'));

      expect(find.text('Unscheduled'), findsNothing);
      expect(find.text('Lunch'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Day 1')).dy,
        lessThan(tester.getTopLeft(find.text('Day 2')).dy),
      );
      await tap(find.text('Save plan'));
      expect(submissions.single['food_items'], [
        {
          'food_id': 'dal-cooked',
          'amount': 120.0,
          'slot': {'day': 2, 'meal': 'dinner'},
        },
        {
          'food_id': 'chiura-taichin',
          'amount': 150.0,
          'slot': {'day': 1, 'meal': 'lunch'},
        },
      ]);
    },
  );

  testWidgets(
    "Given a short phone with the keyboard open, when the food picker opens, then it scrolls",
    (tester) async {
      final api = _CatalogueApi();
      await _openEditor(
        tester,
        theme: AppTheme.dark,
        size: const Size(320, 440),
        api: api,
        onSave: (_) async => null,
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add food'));
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();

      final search = find.widgetWithText(TextField, 'Search foods');
      final searchLeft = tester.getTopLeft(search).dx;
      await tester.enterText(search, 'चिउरा');
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(api.queries.last, 'चिउरा');

      final catalogue = find
          .descendant(
            of: find.byType(FoodCataloguePicker),
            matching: find.byType(Scrollable),
          )
          .first;
      final title = find.text(_name);
      await tester.scrollUntilVisible(title, 45, scrollable: catalogue);
      await tester.pumpAndSettle();
      expect(tester.getRect(catalogue).overlaps(tester.getRect(title)), isTrue);
      expect(
        searchLeft,
        tester.getTopLeft(find.widgetWithText(ListTile, _name)).dx,
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.ensureVisible(title);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Assigned amount'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given the no-results state, when the user adds a labelled custom food, then the custom food is added",
    (tester) async {
      final api = _CatalogueApi();
      await _openEditor(
        tester,
        theme: AppTheme.dark,
        size: const Size(360, 690),
        api: api,
        onSave: (_) async => null,
      );
      await tester.ensureVisible(find.text('Add food'));
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search foods'),
        'Berry smoothie',
      );
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add custom food'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Berry smoothie'),
        findsOneWidget,
      );
      final fields = {
        'Standard portion size': '200',
        'Calories (kcal)': '150',
        'Protein (g)': '7',
        'Carbs (g)': '12',
        'Fat (g)': '5',
        'Allergens (comma-separated)': 'milk',
      };
      for (final field in fields.entries) {
        final input = find.widgetWithText(TextFormField, field.key);
        await tester.ensureVisible(input);
        await tester.enterText(input, field.value);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Save custom food'));
      await tester.pumpAndSettle();
      expect(api.customFood, containsPair('standard_portion_size', 200.0));
      expect(api.customFood, containsPair('allergen_tags', ['milk']));
      expect(find.text('Custom'), findsOneWidget);
      expect(find.text('Allergens: milk'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Berry smoothie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('200 g · Custom'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given the food picker on mobile, when the user searches, previews the reference portion, and saves a chosen amount, then the chosen amount is saved",
    (tester) async {
      final api = _CatalogueApi();
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(360, 690),
        api: api,
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      await tester.tap(find.text('Day-wise meals'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Lunch',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Diet plan'),
        'Client lunch plan',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Meal name'),
        'Lunch',
      );
      await tester.ensureVisible(find.text('Add food'));
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();

      final search = find.widgetWithText(TextField, 'Search foods');
      await tester.enterText(search, 'not a food');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.text('No foods found'), findsOneWidget);
      expect(find.text('Try another name or spelling.'), findsOneWidget);
      await tester.enterText(search, 'चिउरा');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(api.queries, ['', 'not a food', 'चिउरा']);
      for (final label in [
        'Per 100 g',
        '360 kcal',
        '7.68 g protein',
        '77.9 g carbs',
        '1.94 g fat',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text(_name));
      await tester.pumpAndSettle();

      final amount = find.widgetWithText(TextFormField, 'Assigned amount');
      await tester.enterText(amount, '0');
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('Enter an amount greater than zero.'), findsOneWidget);
      await tester.enterText(amount, '150.5');
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('150.5 g'), findsOneWidget);
      expect(find.text('541.8 kcal'), findsNWidgets(2));
      expect(find.text('11.56 g protein'), findsNWidgets(2));
      expect(find.text('117.24 g carbs'), findsNWidgets(2));
      expect(find.text('2.92 g fat'), findsNWidgets(2));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(submissions.single, {
        'title': 'Lunch',
        'description': 'Client lunch plan',
        'days': [
          {
            'meals': [
              {
                'title': 'Lunch',
                'reminder_id': startsWith('meal-'),
                'items': [
                  {'food_id': 'chiura-taichin', 'amount': 150.5},
                ],
              },
            ],
          },
        ],
      });
      expect(find.byType(DietPlanEditor), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a day-wise plan, when the user edits it and saves added days and meals, then the added days and meals are saved",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      const reference = {
        'food_id': 'chiura-taichin',
        'name': _name,
        'unit': 'g',
        'nutrition': {
          'standard_portion_size': 100,
          'calories_kcal': 360,
          'protein_g': 7.68,
          'carbohydrates_g': 77.9,
          'fat_g': 1.94,
        },
      };
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(400, 800),
        api: _CatalogueApi(),
        plan: {
          'title': 'Structured plan',
          'description': 'General guidance.',
          'days': [
            {
              'meals': [
                {
                  'title': 'Breakfast',
                  'note': 'Warm water first',
                  'items': [
                    {...reference, 'amount': 50},
                  ],
                },
                {
                  'title': 'Snack',
                  'items': [
                    {...reference, 'amount': 25},
                  ],
                },
              ],
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      expect(find.text('Plan day · Day 1'), findsOneWidget);
      expect(find.text('Warm water first'), findsOneWidget);
      expect(find.text('180 kcal'), findsOneWidget);
      expect(find.text('270 kcal'), findsOneWidget);
      await _selectScheduleOption(tester, 'Meal', 'Snack');
      expect(find.text('180 kcal'), findsNothing);
      expect(find.text('90 kcal'), findsOneWidget);
      expect(find.text('270 kcal'), findsOneWidget);

      final add = find.byTooltip('Add days');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final count = find.widgetWithText(TextFormField, 'Number of days');
      final addDays = find.widgetWithText(FilledButton, 'Add days');
      await tester.enterText(count, '60');
      await tester.tap(addDays);
      await tester.pumpAndSettle();
      expect(find.text('Enter 1 to 59.'), findsOneWidget);
      await tester.enterText(count, '2');
      await tester.tap(addDays);
      await tester.pumpAndSettle();
      expect(find.text('Plan day · Day 2'), findsOneWidget);
      await _selectScheduleOption(tester, 'Plan day', 'Day 3');
      await tester.ensureVisible(find.byTooltip('Remove day 3'));
      await tester.tap(find.byTooltip('Remove day 3'));
      await tester.pumpAndSettle();
      expect(find.text('Plan day · Day 2'), findsOneWidget);
      expect(find.text('270 kcal'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Meal name').last,
        'Lunch',
      );
      await tester.ensureVisible(find.text('Add meal'));
      await tester.tap(find.text('Add meal'));
      await tester.pumpAndSettle();
      await _selectScheduleOption(tester, 'Plan day', 'Day 1');
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a name for meal 2 on day 2.'), findsOneWidget);
      expect(submissions, isEmpty);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Meal name'),
        'Dinner',
      );
      await _selectScheduleOption(tester, 'Meal', 'Lunch');
      expect(find.widgetWithText(TextFormField, 'Lunch'), findsWidgets);
      await _selectScheduleOption(tester, 'Plan day', 'Day 1');
      expect(find.text('Warm water first'), findsOneWidget);
      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();

      expect(submissions.single['days'], [
        {
          'meals': [
            {
              'title': 'Breakfast',
              'reminder_id': 'meal-0',
              'note': 'Warm water first',
              'items': [
                {'food_id': 'chiura-taichin', 'amount': 50.0},
              ],
            },
            {
              'title': 'Snack',
              'reminder_id': 'meal-1',
              'items': [
                {'food_id': 'chiura-taichin', 'amount': 25.0},
              ],
            },
          ],
        },
        {
          'meals': [
            {
              'title': 'Lunch',
              'reminder_id': startsWith('meal-'),
              'items': <Map<String, Object>>[],
            },
            {
              'title': 'Dinner',
              'reminder_id': startsWith('meal-'),
              'items': <Map<String, Object>>[],
            },
          ],
        },
      ]);
      expect(find.byType(DietPlanEditor), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given an exact text quantity, when the user enters and trims it, then it is saved",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(400, 800),
        api: _CatalogueApi(),
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      await tester.tap(find.text('Day-wise meals'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Text quantities',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Diet plan'),
        'Exact serving guidance.',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Meal name'),
        'Snack',
      );
      await tester.ensureVisible(find.text('Add food'));
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_name));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Free text'));
      await tester.pumpAndSettle();
      final quantity = find.widgetWithText(TextFormField, 'Quantity');
      expect(quantity, findsOneWidget);
      await tester.enterText(quantity, '   ');
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a quantity.'), findsOneWidget);

      await tester.enterText(quantity, '  2–3 pcs  ');
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('2–3 pcs'), findsOneWidget);

      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(submissions.single['days'], [
        {
          'meals': [
            {
              'title': 'Snack',
              'reminder_id': startsWith('meal-'),
              'items': [
                {'food_id': 'chiura-taichin', 'amount_text': '2–3 pcs'},
              ],
            },
          ],
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a saved text quantity, when it reopens, then it is preserved untouched",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(400, 800),
        api: _CatalogueApi(),
        plan: {
          'title': 'Structured plan',
          'description': 'General guidance.',
          'days': [
            {
              'meals': [
                {
                  'title': 'Breakfast',
                  'items': [
                    {
                      'food_id': 'chiura-taichin',
                      'name': _name,
                      'unit': 'g',
                      'amount_text': '50–60 gms',
                    },
                  ],
                },
              ],
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      await tester.ensureVisible(find.text('50–60 gms'));
      await tester.tap(find.text('50–60 gms'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '50–60 gms'), findsOneWidget);

      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();

      final items =
          (submissions.single['days'] as List).single['meals'][0]['items'];
      expect(items, [
        {'food_id': 'chiura-taichin', 'amount_text': '50–60 gms'},
      ]);
      expect(items.single, isNot(contains('amount')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a text quantity, when the user switches to an amount, then the amount replaces the text quantity",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(400, 800),
        api: _CatalogueApi(),
        plan: {
          'title': 'Structured plan',
          'description': 'General guidance.',
          'days': [
            {
              'meals': [
                {
                  'title': 'Breakfast',
                  'items': [
                    {
                      'food_id': 'chiura-taichin',
                      'name': _name,
                      'unit': 'g',
                      'amount_text': '50–60 gms',
                    },
                  ],
                },
              ],
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      await tester.ensureVisible(find.text('50–60 gms'));
      await tester.tap(find.text('50–60 gms'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Amount'));
      await tester.pumpAndSettle();
      final amount = find.widgetWithText(TextFormField, 'Assigned amount');
      expect(amount, findsOneWidget);
      await tester.enterText(amount, '120');
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      expect(find.text('120 g'), findsOneWidget);

      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      final items =
          (submissions.single['days'] as List).single['meals'][0]['items'];
      expect(items, [
        {'food_id': 'chiura-taichin', 'amount': 120.0},
      ]);
      expect(items.single, isNot(contains('amount_text')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given plan entries, when the user browses, renames, and reorders them, then each entry changes independently",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(360, 760),
        api: _CatalogueApi(),
        plan: {
          'title': 'Ordered plan',
          'description': 'Order matters.',
          'days': [
            {
              'meals': [
                {
                  'title': 'Breakfast',
                  'items': [
                    {
                      'food_id': 'chiura-taichin',
                      'name': _name,
                      'unit': 'g',
                      'amount': 50,
                    },
                    {
                      'food_id': 'bhat-cooked',
                      'name': 'Bhat (cooked rice)',
                      'unit': 'g',
                      'amount': 150,
                    },
                  ],
                },
                {'title': 'Lunch', 'note': 'Serve warm.', 'items': <Object>[]},
              ],
            },
            {
              'meals': [
                {'title': 'Dinner', 'items': <Object>[]},
              ],
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );

      Future<void> tap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final mealSelector = find.byKey(const ValueKey('Meal'));
      final mealName = find.widgetWithText(TextFormField, 'Meal name');
      void expectMeal(String name) {
        expect(
          find.descendant(of: mealSelector, matching: find.text(name)),
          findsOneWidget,
        );
        expect(tester.widget<TextFormField>(mealName).controller!.text, name);
      }

      expectMeal('Breakfast');
      expect(find.text(_name), findsOneWidget);
      await tap(find.byTooltip('Next meal'));
      expectMeal('Lunch');
      expect(find.text('Serve warm.'), findsOneWidget);
      expect(find.text(_name), findsNothing);
      await tester.ensureVisible(mealName);
      await tester.enterText(mealName, 'Midday meal');
      await tester.pumpAndSettle();
      expectMeal('Midday meal');
      await tap(find.byTooltip('Previous meal'));
      expectMeal('Breakfast');
      expect(find.text(_name), findsOneWidget);
      await tap(find.byTooltip('Next meal'));
      expectMeal('Midday meal');

      await _selectScheduleOption(tester, 'Plan day', 'Day 2');
      expectMeal('Dinner');
      await _selectScheduleOption(tester, 'Plan day', 'Day 1');
      expectMeal('Breakfast');

      await tap(find.text('Add meal'));
      expect(
        find.descendant(of: mealSelector, matching: find.text('Meal 3')),
        findsOneWidget,
      );
      await tester.ensureVisible(mealName);
      await tester.enterText(mealName, 'Snack');
      await tester.pumpAndSettle();
      expectMeal('Snack');

      await _selectScheduleOption(tester, 'Plan day', 'Day 2');
      await tap(find.byTooltip('Reorder day 2'));
      await tap(find.text('Move up'));
      await _selectScheduleOption(tester, 'Plan day', 'Day 2');
      await _selectScheduleOption(tester, 'Meal', 'Midday meal');
      await tap(find.byTooltip('Reorder meal 2 in day 2'));
      await tap(find.text('Move up'));
      await _selectScheduleOption(tester, 'Meal', 'Breakfast');
      await tap(find.byTooltip('Move Bhat (cooked rice) up'));

      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();

      expect(submissions.single['days'], [
        {
          'meals': [
            {
              'title': 'Dinner',
              'reminder_id': 'meal-0',
              'items': <Map<String, Object>>[],
            },
          ],
        },
        {
          'meals': [
            {
              'title': 'Midday meal',
              'reminder_id': 'meal-1',
              'note': 'Serve warm.',
              'items': <Map<String, Object>>[],
            },
            {
              'title': 'Breakfast',
              'reminder_id': 'meal-0',
              'items': [
                {'food_id': 'bhat-cooked', 'amount': 150.0},
                {'food_id': 'chiura-taichin', 'amount': 50.0},
              ],
            },
            {
              'title': 'Snack',
              'reminder_id': startsWith('meal-'),
              'items': <Map<String, Object>>[],
            },
          ],
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given saved amounts, when a save fails and the list is cleared in dark mode, then saved amounts reopen, edits are kept on failure, and the list can be cleared",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.dark,
        size: const Size(900, 660),
        api: _CatalogueApi(),
        plan: {
          'title': 'Lunch',
          'description': 'Client lunch plan',
          'food_items': [
            {
              'food_id': 'chiura-taichin',
              'name': _name,
              'unit': 'g',
              'amount': 150.5,
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return submissions.length == 1 ? 'Try saving again.' : null;
        },
      );
      await tester.tap(find.text(_name));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Assigned amount'),
        '75',
      );
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(find.text('Try saving again.'), findsOneWidget);
      expect(find.text('75 g'), findsOneWidget);
      expect(submissions.single['food_items'], [
        {'food_id': 'chiura-taichin', 'amount': 75.0},
      ]);
      await tester.tap(find.byTooltip('Remove $_name'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(submissions.last['food_items'], isEmpty);
      expect(find.byType(DietPlanEditor), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a day-wise plan with client conflicts, when the user acknowledges them, then warnings show and the reasons are saved",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      const intake = ClientIntake(
        clientId: 'client',
        allergies: ['Dairy'],
        medicalConditions: [],
        sections: [
          ClientIntakeSection(
            title: 'Restrictions',
            fields: [
              ClientIntakeField(label: 'Dietary restrictions', value: 'Vegan'),
            ],
          ),
        ],
        submittedAt: null,
        updatedAt: null,
      );
      const milk = {
        'food_id': 'dudh-cow',
        'name': "Dudh (cow's milk)",
        'unit': 'ml',
        'amount': 150,
        'allergen_tags': ['milk'],
        'nutrition': {
          'standard_portion_size': 100,
          'calories_kcal': 67,
          'protein_g': 3.2,
          'carbohydrates_g': 4.4,
          'fat_g': 4.1,
        },
      };
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(900, 900),
        api: _CatalogueApi(),
        clientId: 'client',
        viewerId: 'dietitian',
        intake: intake,
        plan: {
          'title': 'Daily plan',
          'description': 'Milk at lunch.',
          'days': [
            {
              'meals': [
                {
                  'title': 'Lunch',
                  'time': '12:00',
                  'items': [milk],
                },
              ],
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );

      expect(
        find.text("Day 1, Lunch: Dudh (cow's milk) - Allergy conflict: milk"),
        findsOneWidget,
      );
      expect(
        find.text(
          "Day 1, Lunch: Dudh (cow's milk) - Conflicts with the client's vegan diet",
        ),
        findsOneWidget,
      );
      final acknowledge = find.text('Acknowledge');
      await tester.ensureVisible(acknowledge);
      await tester.tap(acknowledge);
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(
        FilledButton,
        'Confirm acknowledgement',
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Enter a written reason.'), findsOneWidget);
      expect(find.text('Confirm acknowledgement'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Reason for keeping this food (required)',
        ),
        '  Reviewed the allergy with the clinical team.  ',
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Confirm acknowledgement'), findsNothing);
      expect(find.text('Food warning acknowledged.'), findsOneWidget);

      final save = find.text('Save plan');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(submissions.single['food_acknowledgements'], [
        {
          'food_id': 'dudh-cow',
          'conflict': 'allergy:milk',
          'reason': 'Reviewed the allergy with the clinical team.',
        },
        {
          'food_id': 'dudh-cow',
          'conflict': 'restriction:vegan',
          'reason': 'Reviewed the allergy with the clinical team.',
        },
      ]);
      expect(submissions.single['days'], [
        {
          'meals': [
            {
              'title': 'Lunch',
              'reminder_id': startsWith('meal-'),
              'time': '12:00',
              'items': [
                {'food_id': 'dudh-cow', 'amount': 150.0},
              ],
            },
          ],
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a flat plan with client conflicts, when warnings show, then client conflicts warn without leaking metadata into food items",
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      const intake = ClientIntake(
        clientId: 'client',
        allergies: ['Dairy'],
        medicalConditions: [],
        sections: [
          ClientIntakeSection(
            title: 'Restrictions',
            fields: [
              ClientIntakeField(label: 'Dietary restrictions', value: 'Vegan'),
            ],
          ),
        ],
        submittedAt: null,
        updatedAt: null,
      );
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: const Size(900, 800),
        api: _CatalogueApi(),
        clientId: 'client',
        viewerId: 'dietitian',
        intake: intake,
        plan: {
          'title': 'Flat plan',
          'description': 'Milk every day.',
          'food_items': [
            {
              'food_id': 'dudh-cow',
              'name': "Dudh (cow's milk)",
              'unit': 'ml',
              'amount': 150,
              'allergen_tags': ['milk'],
              'nutrition': {
                'standard_portion_size': 100,
                'calories_kcal': 67,
                'protein_g': 3.2,
                'carbohydrates_g': 4.4,
                'fat_g': 4.1,
              },
            },
          ],
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );

      expect(
        find.text("Dudh (cow's milk) - Allergy conflict: milk"),
        findsOneWidget,
      );
      expect(
        find.text("Dudh (cow's milk) - Conflicts with the client's vegan diet"),
        findsOneWidget,
      );
      final acknowledge = find.text('Acknowledge');
      await tester.ensureVisible(acknowledge);
      await tester.tap(acknowledge);
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(
        FilledButton,
        'Confirm acknowledgement',
      );
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Reason for keeping this food (required)',
        ),
        '  Dairy tolerance verified.  ',
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Food warning acknowledged.'), findsOneWidget);

      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(submissions.single['food_items'], [
        {'food_id': 'dudh-cow', 'amount': 150.0},
      ]);
      expect(submissions.single['food_acknowledgements'], [
        {
          'food_id': 'dudh-cow',
          'conflict': 'allergy:milk',
          'reason': 'Dairy tolerance verified.',
        },
        {
          'food_id': 'dudh-cow',
          'conflict': 'restriction:vegan',
          'reason': 'Dairy tolerance verified.',
        },
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  group('catalogue allergen tags', () {
    // The server's order (`planFoodAllergenTags`): current catalogue tags for
    // the exact food ID, then the saved tags. Fictional foods only.
    Map<String, dynamic> food(
      String id,
      String name, {
      List<String>? tags,
      List<Map<String, String>>? acknowledgements,
      (int, String)? slot,
      String? preparation,
    }) => {
      'food_id': id,
      'name': name,
      'unit': 'g',
      'amount': 50,
      'allergen_tags': ?tags,
      'acknowledgements': ?acknowledgements,
      if (slot != null) 'slot': {'day': slot.$1, 'meal': slot.$2},
      'preparation': ?preparation,
      // With nutrition, only the allergen check needs the catalogue.
      'nutrition': {
        'standard_portion_size': 100,
        'calories_kcal': 100,
        'protein_g': 1,
        'carbohydrates_g': 1,
        'fat_g': 1,
      },
    };
    final notice = find.byKey(const Key('plan_editor_tags_unconfirmed'));
    final anyConflict = find.textContaining('Allergy conflict');

    Future<List<Map<String, dynamic>>> open(
      WidgetTester tester,
      _CatalogueApi api,
      List<Map<String, dynamic>> foods, {
      List<String> allergies = const ['Milk'],
      String restrictions = 'None',
      bool dayWise = false,
      Size size = const Size(900, 900),
      Future<void>? intakeReady,
    }) async {
      final submissions = <Map<String, dynamic>>[];
      await _openEditor(
        tester,
        theme: AppTheme.light,
        size: size,
        api: api,
        clientId: 'client',
        viewerId: 'dietitian',
        intakeReady: intakeReady,
        intake: ClientIntake(
          clientId: 'client',
          allergies: allergies,
          medicalConditions: const [],
          sections: [
            ClientIntakeSection(
              title: 'Restrictions',
              fields: [
                ClientIntakeField(
                  label: 'Dietary restrictions',
                  value: restrictions,
                ),
              ],
            ),
          ],
          submittedAt: null,
          updatedAt: null,
        ),
        plan: {
          'title': 'Older plan',
          'description': 'Test plan.',
          if (dayWise)
            'days': [
              {
                'meals': [
                  {'title': 'Lunch', 'items': foods},
                ],
              },
            ]
          else
            'food_items': foods,
        },
        onSave: (data) async {
          submissions.add(data);
          return null;
        },
      );
      return submissions;
    }

    Future<void> save(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Save plan'));
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
    }

    for (final dayWise in [false, true]) {
      final layout = dayWise ? 'day-wise' : 'flat';
      final scope = dayWise ? 'Day 1, Lunch: ' : '';

      testWidgets(
        "Given outdated saved tags ($layout), when conflicts are checked, then current tags replace them",
        (tester) async {
          final api = _CatalogueApi()
            ..tagged = {
              'old-dessert': [],
              'trail-mix': ['peanut'],
            };
          await open(
            tester,
            api,
            [
              food('old-dessert', 'Old dessert', tags: ['milk']),
              food('trail-mix', 'Trail mix', tags: ['soy']),
            ],
            allergies: ['Milk', 'Peanuts', 'Soy'],
            dayWise: dayWise,
          );
          expect(api.queries, ['']);
          expect(anyConflict, findsOneWidget);
          expect(
            find.text('${scope}Trail mix - Allergy conflict: peanut'),
            findsOneWidget,
          );
          expect(notice, findsNothing);
        },
      );
    }

    testWidgets(
      "Given missing saved tags, when conflicts are checked, then the current catalogue tags are used",
      (tester) async {
        final api = _CatalogueApi()
          ..tagged = {
            'paneer-plain': ['milk'],
          };
        // Reported in Nepali: the conflict ID is still allergy:milk.
        await open(
          tester,
          api,
          [food('paneer-plain', 'Paneer')],
          allergies: ['दूध'],
        );
        expect(find.text('Paneer - Allergy conflict: milk'), findsOneWidget);
        expect(notice, findsNothing);
      },
    );

    testWidgets(
      "Given a food no longer listed in the catalogue, when conflicts are checked, then it falls back to its saved tags",
      (tester) async {
        await open(tester, _CatalogueApi(), [
          food('retired-dessert', 'Retired dessert', tags: ['milk']),
        ]);
        expect(
          find.text('Retired dessert - Allergy conflict: milk'),
          findsOneWidget,
        );
        expect(notice, findsNothing);
      },
    );

    testWidgets(
      "Given an unlisted food without tags, when conflicts are checked, then it is flagged, not cleared",
      (tester) async {
        await open(tester, _CatalogueApi(), [
          food('retired-dessert', 'Retired dessert'),
        ]);
        expect(anyConflict, findsNothing);
        expect(
          find.descendant(
            of: notice,
            matching: find.textContaining(
              'may be incomplete for Retired dessert: the FitNep catalogue no '
              'longer lists this food',
            ),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('plan_editor_tags_retry')), findsNothing);
      },
    );

    testWidgets(
      "Given custom and manual foods, when conflicts are checked, then they only use their own tags",
      (tester) async {
        final tagged = 'custom-${'a' * 64}';
        final untagged = 'custom-${'b' * 64}';
        final api = _CatalogueApi()
          ..tagged = {
            tagged: [],
            untagged: ['milk'],
          };
        await open(tester, api, [
          food(tagged, 'House shake', tags: ['milk']),
          food(untagged, 'House mix'),
          food('manual-typedmix1', 'Typed mix', tags: ['milk']),
        ]);
        expect(api.queries, isEmpty);
        expect(anyConflict, findsNWidgets(2));
        expect(
          find.text('House shake - Allergy conflict: milk'),
          findsOneWidget,
        );
        expect(find.text('Typed mix - Allergy conflict: milk'), findsOneWidget);
        expect(notice, findsNothing);
      },
    );

    testWidgets(
      "Given the catalogue is loaded and custom foods exist, when conflicts are checked, then custom foods keep their tags",
      (tester) async {
        final custom = 'custom-${'a' * 64}';
        final api = _CatalogueApi()..tagged = {custom: [], 'plain-rice': []};
        await open(tester, api, [
          food(custom, 'House shake', tags: ['milk']),
          food('plain-rice', 'Plain rice'),
        ]);
        expect(api.queries, ['']);
        expect(anyConflict, findsOneWidget);
        expect(
          find.text('House shake - Allergy conflict: milk'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given the catalogue fails to load, when the error shows, then nothing is invented and retry is offered",
      (tester) async {
        final api = _CatalogueApi()
          ..fail = true
          ..tagged = {
            'old-dessert': [],
            'paneer-plain': ['milk'],
          };
        await open(tester, api, [
          food('old-dessert', 'Old dessert', tags: ['milk']),
          food('paneer-plain', 'Paneer'),
        ], size: const Size(320, 700));
        expect(
          find.textContaining(
            'may be incomplete for Old dessert, Paneer: the food catalogue '
            'could not be loaded, so their current allergens are not known.',
          ),
          findsOneWidget,
        );
        // Saved tags still warn; nothing is claimed for the untagged food.
        expect(anyConflict, findsOneWidget);
        expect(
          find.text('Old dessert - Allergy conflict: milk'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        api.fail = false;
        final retry = find.byKey(const Key('plan_editor_tags_retry'));
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(api.queries, ['', '']);
        expect(notice, findsNothing);
        expect(anyConflict, findsOneWidget);
        expect(find.text('Paneer - Allergy conflict: milk'), findsOneWidget);
      },
    );

    testWidgets(
      "Given only dietary restrictions need a check and the load fails, when the error shows, then the failed load still shows",
      (tester) async {
        await open(
          tester,
          _CatalogueApi()..fail = true,
          [food('old-dessert', 'Old dessert')],
          allergies: const [],
          restrictions: 'Vegan',
        );
        expect(notice, findsOneWidget);
      },
    );

    testWidgets(
      "Given a conflict from current tags, when the user acknowledges it, then the reason is saved",
      (tester) async {
        final api = _CatalogueApi()
          ..tagged = {
            'trail-mix': ['peanut'],
            'paneer-plain': ['milk'],
          };
        final submissions = await open(
          tester,
          api,
          [
            food('trail-mix', 'Trail mix', tags: ['soy']),
            food(
              'paneer-plain',
              'Paneer',
              tags: ['milk'],
              acknowledgements: [
                {'conflict': 'allergy:milk', 'reason': 'Agreed earlier.'},
              ],
            ),
          ],
          allergies: ['Milk', 'Peanuts'],
        );
        // The saved reason still covers the same conflict.
        expect(find.text('Food warning acknowledged.'), findsOneWidget);
        final acknowledge = find.text('Acknowledge');
        await tester.ensureVisible(acknowledge);
        await tester.tap(acknowledge);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Reason for keeping this food (required)',
          ),
          'Confirmed by the doctor.',
        );
        await tester.tap(find.text('Confirm acknowledgement'));
        await tester.pumpAndSettle();
        expect(find.text('Food warning acknowledged.'), findsNWidgets(2));
        await save(tester);
        expect(submissions.single['food_acknowledgements'], [
          {
            'food_id': 'trail-mix',
            'conflict': 'allergy:peanut',
            'reason': 'Confirmed by the doctor.',
          },
          {
            'food_id': 'paneer-plain',
            'conflict': 'allergy:milk',
            'reason': 'Agreed earlier.',
          },
        ]);
        // Tags are never sent: the server resolves them.
        expect(submissions.single['food_items'], [
          {'food_id': 'trail-mix', 'amount': 50.0},
          {'food_id': 'paneer-plain', 'amount': 50.0},
        ]);
      },
    );

    // Fix 7: as on the server, one reason covers every use of the same food
    // ID with the same conflict.
    group('repeated foods', () {
      const reason = 'Confirmed by the doctor.';
      const saved = [
        {'conflict': 'allergy:milk', 'reason': 'Agreed earlier.'},
      ];
      final acknowledged = find.text('Food warning acknowledged.');
      final acknowledgeButton = find.text('Acknowledge');
      final uses = find.byKey(const Key('plan_acknowledgement_uses'));
      _CatalogueApi catalogue() => _CatalogueApi()
        ..tagged = {
          'paneer-plain': ['milk'],
          'paneer-other': ['milk'],
        };
      Map<String, dynamic> paneer({
        (int, String)? slot,
        String? preparation,
        List<Map<String, String>>? acknowledgements,
      }) => food(
        'paneer-plain',
        'Paneer',
        tags: ['milk'],
        slot: slot,
        preparation: preparation,
        acknowledgements: acknowledgements,
      );
      Map<String, String> entry(
        String id, {
        String conflict = 'allergy:milk',
        String text = reason,
      }) => {'food_id': id, 'conflict': conflict, 'reason': text};

      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> acknowledgeFirst(
        WidgetTester tester, {
        int covers = 1,
        String text = reason,
      }) async {
        await tap(tester, acknowledgeButton.first);
        if (covers == 1) {
          expect(uses, findsNothing);
        } else {
          expect(
            tester.widget<Text>(uses).data,
            contains('covers all $covers places'),
          );
        }
        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Reason for keeping this food (required)',
          ),
          text,
        );
        await tap(tester, find.text('Confirm acknowledgement'));
      }

      Future<void> addPaneer(WidgetTester tester) async {
        await tap(tester, find.text('Add food'));
        await tap(tester, find.text('paneer-plain'));
        await tap(tester, find.text('Use amount'));
      }

      testWidgets(
        "Given one reason, when another meal, day, or unscheduled use has the conflict, then the reason covers them",
        (tester) async {
          final submissions = await open(tester, catalogue(), [
            paneer(slot: (1, 'breakfast')),
            paneer(slot: (1, 'dinner')),
            paneer(slot: (3, 'lunch')),
            paneer(),
          ]);
          expect(acknowledgeButton, findsNWidgets(4));
          await acknowledgeFirst(tester, covers: 4);
          expect(acknowledgeButton, findsNothing);
          expect(acknowledged, findsNWidgets(4));
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
          ]);
        },
      );

      testWidgets(
        "Given other food IDs with the same name, when reasons are shared, then they stay separate",
        (tester) async {
          final custom = 'custom-${'a' * 64}';
          final submissions = await open(tester, catalogue(), [
            paneer(),
            food('paneer-other', 'Paneer', tags: ['milk']),
            food(custom, 'Paneer', tags: ['milk']),
            food('manual-paneer01', 'Paneer', tags: ['milk']),
          ]);
          await acknowledgeFirst(tester);
          expect(acknowledged, findsOneWidget);
          expect(acknowledgeButton, findsNWidgets(3));
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
          ]);
        },
      );

      testWidgets(
        "Given another conflict on the same food, when reasons are checked, then it needs its own reason",
        (tester) async {
          final submissions = await open(
            tester,
            catalogue(),
            [paneer(), paneer(preparation: 'Fried in peanut oil')],
            allergies: ['Milk', 'Peanuts'],
          );
          await acknowledgeFirst(tester, covers: 2);
          expect(acknowledged, findsOneWidget);
          expect(find.text('Paneer - Allergy conflict: milk'), findsNothing);
          expect(
            find.text('Paneer - Allergy conflict: peanut'),
            findsOneWidget,
          );
          await acknowledgeFirst(tester, text: 'Oil is peanut-free.');
          expect(acknowledged, findsNWidgets(2));
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
            entry(
              'paneer-plain',
              conflict: 'allergy:peanut',
              text: 'Oil is peanut-free.',
            ),
          ]);
        },
      );

      testWidgets(
        "Given the acknowledged row is removed, when reasons are shared, then the other covered use keeps its coverage",
        (tester) async {
          final submissions = await open(tester, catalogue(), [
            paneer(slot: (1, 'breakfast')),
            paneer(slot: (2, 'dinner')),
          ]);
          await acknowledgeFirst(tester, covers: 2);
          await tap(tester, find.byTooltip('Remove Paneer').first);
          expect(acknowledged, findsOneWidget);
          expect(acknowledgeButton, findsNothing);

          // Added again while a use remains: still covered.
          await addPaneer(tester);
          expect(acknowledged, findsNWidgets(2));
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
          ]);
        },
      );

      testWidgets(
        "Given a food added back after its last use, when it returns, then it needs a new reason",
        (tester) async {
          // Also for a reason saved with the plan, which the picker copies.
          final submissions = await open(tester, catalogue(), [
            paneer(acknowledgements: saved),
          ]);
          expect(acknowledged, findsOneWidget);
          await tap(tester, find.byTooltip('Remove Paneer'));
          await addPaneer(tester);
          expect(acknowledged, findsNothing);
          expect(acknowledgeButton, findsOneWidget);
          await acknowledgeFirst(tester);
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
          ]);
        },
      );

      testWidgets(
        "Given custom and manual foods, when reasons are shared, then they share by their own exact ID",
        (tester) async {
          final custom = 'custom-${'a' * 64}';
          const manual = 'manual-typedmix1';
          final submissions = await open(tester, _CatalogueApi(), [
            food(custom, 'House shake', tags: ['milk']),
            food(custom, 'House shake', tags: ['milk'], slot: (2, 'lunch')),
            food(manual, 'Typed mix', tags: ['milk']),
            food(manual, 'Typed mix', tags: ['milk'], slot: (2, 'lunch')),
          ]);
          expect(acknowledgeButton, findsNWidgets(4));
          await acknowledgeFirst(tester, covers: 2);
          expect(acknowledged, findsNWidgets(2));
          expect(acknowledgeButton, findsNWidgets(2));
          await acknowledgeFirst(tester, covers: 2);
          expect(acknowledged, findsNWidgets(4));
          await save(tester);
          expect(
            submissions.single['food_acknowledgements'],
            unorderedEquals([entry(custom), entry(manual)]),
          );
        },
      );

      testWidgets(
        "Given a saved reason, when the amount changes and the plan saves again, then the reason survives",
        (tester) async {
          final submissions = await open(tester, catalogue(), [
            paneer(acknowledgements: saved, slot: (1, 'lunch')),
            paneer(acknowledgements: saved, slot: (2, 'lunch')),
          ]);
          expect(acknowledged, findsNWidgets(2));
          await tap(tester, find.text('Paneer').first);
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Assigned amount'),
            '75',
          );
          await tap(tester, find.text('Use amount'));
          expect(find.text('75 g'), findsOneWidget);
          expect(acknowledged, findsNWidgets(2));
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain', text: 'Agreed earlier.'),
          ]);
        },
      );

      testWidgets(
        "Given a failed catalogue read, when other uses are checked, then those uses stay to confirm",
        (tester) async {
          final api = catalogue()..fail = true;
          final submissions = await open(tester, api, [
            paneer(slot: (1, 'lunch')),
            paneer(slot: (2, 'lunch')),
          ]);
          await tap(tester, acknowledgeButton.first);
          expect(
            tester.widget<Text>(uses).data,
            allOf(contains('only this place'), contains('1 other place,')),
          );
          await tester.enterText(
            find.widgetWithText(
              TextFormField,
              'Reason for keeping this food (required)',
            ),
            reason,
          );
          await tap(tester, find.text('Confirm acknowledgement'));
          expect(acknowledged, findsOneWidget);
          expect(acknowledgeButton, findsOneWidget);

          api.fail = false;
          await tap(tester, find.byKey(const Key('plan_editor_tags_retry')));
          expect(acknowledged, findsNWidgets(2));
          expect(acknowledgeButton, findsNothing);
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain'),
          ]);
        },
      );

      testWidgets(
        "Given an ended reason in a flat plan, when reasons are shared, then it reaches no other food",
        (tester) async {
          final custom = 'custom-${'a' * 64}';
          final submissions = await open(
            tester,
            catalogue(),
            [
              paneer(
                acknowledgements: [
                  ...saved,
                  {'conflict': 'allergy:peanut', 'reason': 'Old oil.'},
                ],
              ),
              food(custom, 'Peanut mix', tags: ['peanut']),
            ],
            allergies: ['Milk', 'Peanuts'],
          );
          // The ended peanut reason reaches neither this food nor the other ID.
          expect(acknowledged, findsOneWidget);
          expect(acknowledgeButton, findsOneWidget);
          await save(tester);
          expect(submissions.single['food_acknowledgements'], [
            entry('paneer-plain', text: 'Agreed earlier.'),
          ]);
        },
      );

      // The server keeps only the reasons sent with the foods (Fix 8), so a
      // plan sends those it cannot confirm have ended.
      for (final dayWise in [false, true]) {
        testWidgets(
          "Given a plan in ${dayWise ? 'day-wise' : 'flat'} layout, when the intake loads, then the plan keeps its reasons",
          (tester) async {
            final submissions = await open(
              tester,
              catalogue(),
              [paneer(acknowledgements: saved)],
              allergies: const [],
              dayWise: dayWise,
              intakeReady: Completer<void>().future,
            );
            await save(tester);
            expect(submissions.single['food_acknowledgements'], [
              entry('paneer-plain', text: 'Agreed earlier.'),
            ]);
          },
        );

        testWidgets(
          "Given a plan in ${dayWise ? 'day-wise' : 'flat'} layout, when no check finds a saved reason's conflict, then every saved reason is still sent",
          (tester) async {
            final submissions = await open(
              tester,
              catalogue()..fail = true,
              [
                paneer(
                  acknowledgements: [
                    ...saved,
                    {'conflict': 'restriction:vegan', 'reason': reason},
                  ],
                ),
                food(
                  'paneer-other',
                  'Paneer',
                  tags: ['milk'],
                  acknowledgements: saved,
                ),
              ],
              allergies: const [],
              dayWise: dayWise,
            );
            expect(acknowledged, findsNothing);
            await save(tester);
            expect(submissions.single['food_acknowledgements'], [
              entry('paneer-plain', text: 'Agreed earlier.'),
              entry('paneer-plain', conflict: 'restriction:vegan'),
              entry('paneer-other', text: 'Agreed earlier.'),
            ]);
          },
        );

        testWidgets(
          "Given a plan in ${dayWise ? 'day-wise' : 'flat'} layout, when conflicts end, then the plan drops the reasons for ended conflicts",
          (tester) async {
            final submissions = await open(tester, catalogue(), [
              paneer(
                acknowledgements: [
                  ...saved,
                  {'conflict': 'restriction:vegan', 'reason': reason},
                ],
              ),
            ], dayWise: dayWise);
            expect(acknowledged, findsOneWidget);
            await save(tester);
            expect(submissions.single['food_acknowledgements'], [
              entry('paneer-plain', text: 'Agreed earlier.'),
            ]);
          },
        );
      }
    });
  });
}
