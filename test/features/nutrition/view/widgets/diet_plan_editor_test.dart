import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_editor.dart';
import 'package:fitnep/view/nutrition/widgets/food_catalogue_picker.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _name = 'Chiura (Taichin beaten rice)';

class _CatalogueApi extends Fake implements AuthorizationRepository {
  final queries = <String>[];
  Map<String, dynamic>? customFood;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    if (path == 'food-catalogue/custom') {
      expect(method, 'POST');
      customFood = {'id': 'custom-${'a' * 64}', ...data!, 'is_custom': true};
      return {'food': customFood};
    }
    expect(path, 'food-catalogue');
    final search = query!['search'] as String;
    queries.add(search);
    return {
      'foods': [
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
          ),
        ),
        foodCatalogueRepositoryProvider.overrideWithValue(
          FoodCatalogueRepository(api),
        ),
      ],
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => DietPlanEditor(plan: plan, onSave: onSave),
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

void main() {
  testWidgets(
    'the food picker scrolls on a short phone with the keyboard open',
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

  testWidgets('adds a labelled custom food from the no-results state', (
    tester,
  ) async {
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
  });

  testWidgets(
    'searches, previews the reference portion and saves a chosen amount on mobile',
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
      expect(
        find.text('No foods found. Try another name or spelling.'),
        findsOneWidget,
      );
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

  testWidgets('edits a day-wise plan and saves added days and meals', (
    tester,
  ) async {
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
                'note': 'Warm water first',
                'items': [
                  {
                    'food_id': 'chiura-taichin',
                    'name': _name,
                    'unit': 'g',
                    'amount': 50,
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
    expect(find.text('Day 1'), findsOneWidget);
    expect(find.text('Warm water first'), findsOneWidget);

    await tester.ensureVisible(find.text('Add day'));
    await tester.tap(find.text('Add day'));
    await tester.pumpAndSettle();
    expect(find.text('Day 2'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Meal name').last,
      'Lunch',
    );
    await tester.ensureVisible(find.text('Save plan'));
    await tester.tap(find.text('Save plan'));
    await tester.pumpAndSettle();

    expect(submissions.single['days'], [
      {
        'meals': [
          {
            'title': 'Breakfast',
            'note': 'Warm water first',
            'items': [
              {'food_id': 'chiura-taichin', 'amount': 50.0},
            ],
          },
        ],
      },
      {
        'meals': [
          {'title': 'Lunch', 'items': <Map<String, Object>>[]},
        ],
      },
    ]);
    expect(find.byType(DietPlanEditor), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('enters, trims and saves an exact text quantity', (tester) async {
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
            'items': [
              {'food_id': 'chiura-taichin', 'amount_text': '2–3 pcs'},
            ],
          },
        ],
      },
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopens a text quantity and preserves it untouched', (
    tester,
  ) async {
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
  });

  testWidgets('switching to an amount replaces the text quantity', (
    tester,
  ) async {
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
  });

  testWidgets('reorders days, meals and foods and saves the new order', (
    tester,
  ) async {
    final submissions = <Map<String, dynamic>>[];
    await _openEditor(
      tester,
      theme: AppTheme.light,
      size: const Size(500, 900),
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
              {'title': 'Lunch', 'items': <Object>[]},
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

    Future<void> move(String tooltip) async {
      final button = find.byTooltip(tooltip);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await move('Move day 2 up');
    await move('Move meal 2 in day 2 up');
    await move('Move Bhat (cooked rice) up');

    await tester.ensureVisible(find.text('Save plan'));
    await tester.tap(find.text('Save plan'));
    await tester.pumpAndSettle();

    expect(submissions.single['days'], [
      {
        'meals': [
          {'title': 'Dinner', 'items': <Map<String, Object>>[]},
        ],
      },
      {
        'meals': [
          {'title': 'Lunch', 'items': <Map<String, Object>>[]},
          {
            'title': 'Breakfast',
            'items': [
              {'food_id': 'bhat-cooked', 'amount': 150.0},
              {'food_id': 'chiura-taichin', 'amount': 50.0},
            ],
          },
        ],
      },
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reopens saved amounts, keeps edits on failure and can clear the list in dark mode',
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
}
