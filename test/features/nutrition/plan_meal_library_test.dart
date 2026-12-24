import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/diet_plan_food.dart'
    as slots
    show DietPlanMeal;
import 'package:fitnep/model/nutrition/food_nutrition_reference.dart';
import 'package:fitnep/model/nutrition/library_meal.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/repo/nutrition/meal_library_repository.dart';
import 'package:fitnep/view/nutrition/pages/library_meal_form_page.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_editor.dart';
import 'package:fitnep/view/nutrition/widgets/saved_meal_picker.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// US21 Phase 3: saved meals in the day-wise plan editor. Fictional meals,
// foods and plans only.

const _chiura = 'Chiura (Taichin beaten rice)';

Map<String, dynamic> _nutrition([num calories = 360]) => {
  'standard_portion_size': 100,
  'calories_kcal': calories,
  'protein_g': 7.68,
  'carbohydrates_g': 77.9,
  'fat_g': 1.94,
};

Map<String, dynamic> _chiuraItem([num amount = 100]) => {
  'food_id': 'chiura-taichin',
  'name': _chiura,
  'unit': 'g',
  'amount': amount,
  'nutrition': _nutrition(),
};

Map<String, dynamic> _milkItem() => {
  'food_id': 'dudh-cow',
  'name': 'Cow milk',
  'unit': 'ml',
  'amount_text': '1 cup / 250 ml',
};

Map<String, dynamic> _mealJson(
  String id, {
  String title = 'Test oats breakfast',
  String type = 'breakfast',
  String? note = 'Soak overnight',
  List<Map<String, dynamic>>? items,
}) => {
  'id': id,
  'title': title,
  'note': note,
  'meal_type': type,
  'status': 'active',
  'revision': 1,
  'items': items ?? [_chiuraItem(), _milkItem()],
  'created_at': '2026-12-08T00:00:00.000Z',
  'updated_at': '2026-12-08T00:00:00.000Z',
  'archived_at': null,
};

/// A fictional day-wise plan with one meal on one day.
Map<String, dynamic> _dayWisePlan() => {
  'title': 'Test weekly plan',
  'description': 'Test description',
  'days': [
    {
      'meals': [
        {
          'title': 'Breakfast',
          'note': 'Eat slowly',
          'items': [_chiuraItem(80)],
        },
      ],
    },
  ],
};

typedef _Call = ({String method, String path, Map<String, dynamic>? data});

class _Api extends Fake implements AuthorizationRepository {
  _Api({List<Map<String, dynamic>>? meals, this.activeMax = 200})
    : meals = meals ?? [];

  final List<Map<String, dynamic>> meals;
  final int activeMax;
  final calls = <_Call>[];
  Object? listFailure;

  Iterable<_Call> library(String method) => calls.where(
    (call) => call.path.startsWith('meal-library') && call.method == method,
  );

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add((method: method, path: path, data: data));
    if (path == 'food-catalogue') return {'foods': const []};
    if (method == 'GET') {
      if (listFailure case final failure?) throw failure;
      final type = query?['meal_type'];
      final active = meals.where((meal) => meal['status'] == 'active');
      return {
        'meals': [
          for (final meal in active)
            if (type == null || meal['meal_type'] == type) meal,
        ],
        'counts': {'active': active.length, 'archived': 0},
        'limits': {'active_max': activeMax, 'archived_max': 200},
      };
    }
    expect(method, 'POST');
    expect(path, 'meal-library');
    final meal = {
      ..._mealJson('meal-new'),
      'title': data!['title'],
      'note': data['note'],
      'meal_type': data['meal_type'],
      'items': [
        for (final item in data['items'] as List)
          if ((item as Map)['food_id'] == 'chiura-taichin')
            {..._chiuraItem(), ...item}
          else
            {..._milkItem(), ...item},
      ],
    };
    meals.add(meal);
    return {'meal': meal};
  }
}

Future<List<Map<String, dynamic>>> _openEditor(
  WidgetTester tester,
  _Api api, {
  Map<String, dynamic>? plan,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size size = const Size(800, 1000),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final saved = <Map<String, dynamic>>[];
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: 'dietitian-1',
            role: FitNepRole.dietitian,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
        foodCatalogueRepositoryProvider.overrideWithValue(
          FoodCatalogueRepository(api),
        ),
        mealLibraryRepositoryProvider.overrideWithValue(
          MealLibraryRepository(api),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => DietPlanEditor(
                  plan: plan,
                  onSave: (submission) async {
                    saved.add(submission);
                    return null;
                  },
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
  return saved;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _insert(WidgetTester tester, String mealId) async {
  await _tap(tester, find.byKey(const Key('plan_insert_saved_meal')));
  expect(find.byType(SavedMealPicker), findsOneWidget);
  await _tap(tester, find.byKey(Key('library_meal_$mealId')));
}

List<Map<String, dynamic>> _meals(Map<String, dynamic> submission) {
  final day = (submission['days'] as List).first as Map;
  return [
    for (final meal in day['meals'] as List)
      Map<String, dynamic>.from(meal as Map),
  ];
}

void main() {
  group('plan copies of saved meals', () {
    final meal = LibraryMeal.fromJson(_mealJson('m1'));

    test("Given a plan meal, when it is copied, then name, note, foods, quantities, units, and nutrition are kept", () {
      final copy = meal.toPlanMeal();
      expect(copy.title, 'Test oats breakfast');
      expect(copy.note, 'Soak overnight');
      expect(copy.foods.map((food) => food.portionLabel), [
        '100 g',
        '1 cup / 250 ml',
      ]);
      expect(copy.foods.first.nutrition?.caloriesKcal, 360);
      expect(copy.foods.map((food) => food.toSelection()), [
        {'food_id': 'chiura-taichin', 'amount': 100.0},
        {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
      ]);
      // A separate, unmodifiable list: the plan copy cannot change the meal.
      expect(identical(copy.foods, meal.foods), isFalse);
      expect(() => copy.foods.clear(), throwsUnsupportedError);
      expect(meal.foods, hasLength(2));
    });

    test("Given a plan meal, when it is copied, then the copy uses the food details the plan already holds", () {
      final planFood = DietPlanFood(
        foodId: 'chiura-taichin',
        name: 'Chiura (plan snapshot)',
        unit: 'g',
        amount: 50,
        nutrition: FoodNutritionReference.fromJson(_nutrition(350)),
      );
      final copy = meal.toPlanMeal(planFoods: {'chiura-taichin': planFood});
      expect(copy.foods.first.name, 'Chiura (plan snapshot)');
      expect(copy.foods.first.nutrition?.caloriesKcal, 350);
      expect(copy.foods.first.amount, 100);
    });

    test("Given a food measured in another unit in the plan, when it is copied, then the copy is refused", () {
      const planFood = DietPlanFood(
        foodId: 'chiura-taichin',
        name: _chiura,
        unit: 'cup',
        amount: 1,
      );
      expect(
        () => meal.toPlanMeal(planFoods: {'chiura-taichin': planFood}),
        throwsA(
          isA<LibraryMealUnitConflict>()
              .having((conflict) => conflict.planUnit, 'planUnit', 'cup')
              .having((conflict) => conflict.mealUnit, 'mealUnit', 'g'),
        ),
      );
    });

    test("Given a plan meal, when a library draft is made from it, then the draft holds meal content only", () {
      final planMeal = DietPlanMeal(
        title: 'Lunch',
        note: 'Warm water first',
        foods: [
          DietPlanFood(
            foodId: 'chiura-taichin',
            name: _chiura,
            unit: 'g',
            amount: 60,
            slot: (day: 2, meal: slots.DietPlanMeal.lunch),
            nutrition: FoodNutritionReference.fromJson(_nutrition()),
            refreshNutrition: true,
          ),
        ],
      );
      final draft = LibraryMealDraft.fromPlanMeal(planMeal);
      expect(draft.mealType, LibraryMealType.lunch);
      expect(draft.toJson(), {
        'title': 'Lunch',
        'note': 'Warm water first',
        'meal_type': 'lunch',
        'items': [
          {'food_id': 'chiura-taichin', 'amount': 60.0},
        ],
      });
      expect(
        LibraryMealType.fromMealName('Early morning drink'),
        LibraryMealType.earlyMorning,
      );
      expect(LibraryMealType.fromMealName('Meal 3'), LibraryMealType.other);
    });

    test("Given the same meal content with different case, when content is compared, then case is ignored but foods and quantities are not", () {
      final draft = LibraryMealDraft(
        title: ' test OATS breakfast ',
        mealType: LibraryMealType.other,
        foods: meal.foods,
      );
      expect(meal.hasSameContent(draft), isTrue);
      expect(
        meal.hasSameContent(
          LibraryMealDraft(
            title: meal.title,
            mealType: meal.mealType,
            foods: meal.foods.take(1).toList(),
          ),
        ),
        isFalse,
      );
    });
  });

  testWidgets(
    "Given a selected day, when a saved meal copy is inserted, then the copy is inserted into the selected day",
    (tester) async {
      final api = _Api(
        meals: [
          _mealJson('m1'),
          _mealJson(
            'm2',
            title: 'Test dal lunch',
            type: 'lunch',
            note: null,
            items: [_chiuraItem(150)],
          ),
        ],
      );
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());

      await _tap(tester, find.byKey(const Key('plan_insert_saved_meal')));
      expect(find.text('Insert saved meal'), findsWidgets);
      expect(find.byKey(const Key('library_meal_m1')), findsOneWidget);
      expect(find.byKey(const Key('library_meal_m2')), findsOneWidget);

      // Search by meal or food name, and filter by type.
      await tester.enterText(find.byKey(const Key('saved_meal_search')), 'dal');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_meal_m1')), findsNothing);
      expect(find.byKey(const Key('library_meal_m2')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('saved_meal_search')),
        'milk',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_meal_m1')), findsOneWidget);
      expect(find.byKey(const Key('library_meal_m2')), findsNothing);
      await tester.enterText(find.byKey(const Key('saved_meal_search')), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No matching meals'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('saved_meal_search')), '');
      await _tap(tester, find.byKey(const Key('saved_meal_type_lunch')));
      expect(api.library('GET').last.path, 'meal-library');
      expect(find.byKey(const Key('library_meal_m1')), findsNothing);
      await _tap(tester, find.byKey(const Key('saved_meal_type_all')));

      await _tap(tester, find.byKey(const Key('library_meal_m1')));
      expect(find.byType(SavedMealPicker), findsNothing);
      expect(
        find.text('Inserted “Test oats breakfast” into day 1.'),
        findsOneWidget,
      );
      // The copy is the selected meal, after the existing one.
      expect(
        find.widgetWithText(TextFormField, 'Test oats breakfast'),
        findsOne,
      );
      expect(find.widgetWithText(TextFormField, 'Soak overnight'), findsOne);

      await _tap(tester, find.text('Save plan'));
      expect(saved, hasLength(1));
      final meals = _meals(saved.single);
      expect(meals, hasLength(2));
      expect(meals.first['title'], 'Breakfast');
      expect(meals.first['reminder_id'], 'meal-0');
      expect(meals.last, {
        'title': 'Test oats breakfast',
        'reminder_id': allOf(startsWith('meal-'), isNot('meal-0')),
        'note': 'Soak overnight',
        'items': [
          {'food_id': 'chiura-taichin', 'amount': 100.0},
          {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
        ],
      });
      // Inserting only reads the library.
      expect(api.library('POST'), isEmpty);
      expect(api.library('PATCH'), isEmpty);
    },
  );

  testWidgets(
    "Given an inserted meal copy, when it is edited, then the saved meal stays unchanged",
    (tester) async {
      final original = _mealJson('m1');
      final api = _Api(meals: [original]);
      final before = LibraryMeal.fromJson(original);
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());
      await _insert(tester, 'm1');

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Test oats breakfast'),
        'Changed breakfast',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Soak overnight'),
        'Changed note',
      );
      await _tap(tester, find.byTooltip('Remove $_chiura').last);
      await _tap(tester, find.text('Save plan'));

      expect(_meals(saved.single).last, {
        'title': 'Changed breakfast',
        'reminder_id': startsWith('meal-'),
        'note': 'Changed note',
        'items': [
          {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
        ],
      });
      final after = LibraryMeal.fromJson(api.meals.single);
      expect(after.title, before.title);
      expect(after.note, before.note);
      expect(after.revision, before.revision);
      expect(
        after.foods.map((food) => food.toSelection()),
        before.foods.map((food) => food.toSelection()),
      );
      expect(api.library('POST'), isEmpty);
      expect(api.library('PATCH'), isEmpty);
    },
  );

  testWidgets(
    "Given an empty new plan meal, when a saved meal is inserted, then the inserted meal replaces the empty one",
    (tester) async {
      final api = _Api(meals: [_mealJson('m1')]);
      final saved = await _openEditor(tester, api);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Test plan',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Diet plan'),
        'Test description',
      );
      await _insert(tester, 'm1');
      await _tap(tester, find.text('Save plan'));
      expect(_meals(saved.single).map((meal) => meal['title']), [
        'Test oats breakfast',
      ]);
    },
  );

  testWidgets(
    "Given a plan meal, when it is saved to the library, then it saves with meal content only",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());
      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));

      expect(find.byType(LibraryMealFormPage), findsOneWidget);
      expect(find.text('Save meal to library'), findsWidgets);
      expect(
        find.textContaining('remove anything about this client'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextFormField, 'Breakfast'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Eat slowly'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('library_meal_save')));

      final post = api.library('POST').single;
      expect(post.data!.keys.toSet(), {
        'title',
        'note',
        'meal_type',
        'items',
        'request_id',
      });
      expect(post.data!['title'], 'Breakfast');
      expect(post.data!['meal_type'], 'breakfast');
      expect(post.data!['items'], [
        {'food_id': 'chiura-taichin', 'amount': 80.0},
      ]);
      expect(find.byType(LibraryMealFormPage), findsNothing);
      expect(
        find.text('Saved “Breakfast” to your meal library.'),
        findsOneWidget,
      );

      // The plan itself is unchanged and still saves through its own flow.
      await _tap(tester, find.text('Save plan'));
      expect(_meals(saved.single), [
        {
          'title': 'Breakfast',
          'reminder_id': 'meal-0',
          'note': 'Eat slowly',
          'items': [
            {'food_id': 'chiura-taichin', 'amount': 80.0},
          ],
        },
      ]);
    },
  );

  testWidgets(
    "Given a meal already in the library, when the user saves it, then a warning shows before saving",
    (tester) async {
      final api = _Api(
        meals: [
          _mealJson(
            'm1',
            title: 'breakfast',
            note: null,
            items: [_chiuraItem(80)],
          ),
        ],
      );
      await _openEditor(tester, api, plan: _dayWisePlan());

      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
      expect(
        find.byKey(const Key('plan_library_duplicate_dialog')),
        findsOneWidget,
      );
      await _tap(tester, find.text('Cancel').last);
      expect(find.byType(LibraryMealFormPage), findsNothing);
      expect(api.library('POST'), isEmpty);
      expect(find.byKey(const Key('plan_library_feedback')), findsNothing);

      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
      await _tap(
        tester,
        find.byKey(const Key('plan_library_duplicate_confirm')),
      );
      await _tap(tester, find.byKey(const Key('library_meal_save')));
      expect(api.library('POST'), hasLength(1));

      // A second save of the same meal warns again.
      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
      expect(
        find.byKey(const Key('plan_library_duplicate_dialog')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given a full library or a failed check, when the user saves a meal, then the problem is reported and the meal is not saved",
    (tester) async {
      final api = _Api(meals: [_mealJson('m1')], activeMax: 1);
      await _openEditor(tester, api, plan: _dayWisePlan());
      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
      expect(
        find.text('Your meal library is full. Archive a saved meal first.'),
        findsOneWidget,
      );
      expect(find.byType(LibraryMealFormPage), findsNothing);

      api.listFailure = AuthorizationRequestFailure(
        'Connection failed',
        host: 'api.example.test',
        type: DioExceptionType.connectionError,
      );
      await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
      expect(find.byKey(const Key('plan_library_feedback')), findsOneWidget);
      expect(find.byType(LibraryMealFormPage), findsNothing);
      expect(api.library('POST'), isEmpty);

      await _tap(tester, find.byKey(const Key('plan_insert_saved_meal')));
      expect(find.byKey(const Key('saved_meal_error')), findsOneWidget);
    },
  );

  testWidgets(
    "Given an empty meal library, when it shows, then it explains how to add meals",
    (tester) async {
      await _openEditor(tester, _Api(), plan: _dayWisePlan());
      await _tap(tester, find.byKey(const Key('plan_insert_saved_meal')));
      expect(find.text('No saved meals yet'), findsOneWidget);
      await _tap(tester, find.text('Cancel').last);
      expect(find.byType(SavedMealPicker), findsNothing);
    },
  );

  testWidgets(
    "Given a legacy flat-format plan, when it opens, then no saved-meal actions show",
    (tester) async {
      final api = _Api(meals: [_mealJson('m1')]);
      await _openEditor(
        tester,
        api,
        plan: {
          'title': 'Test legacy plan',
          'description': 'Test description',
          'food_items': [_chiuraItem(80)],
        },
      );
      expect(find.byKey(const Key('plan_insert_saved_meal')), findsNothing);
      expect(find.byKey(const Key('plan_save_meal_to_library')), findsNothing);
      expect(
        api.calls.where((call) => call.path.startsWith('meal-library')),
        isEmpty,
      );
    },
  );

  testWidgets(
    "Given a new plan switched to a flat food list, when it shows, then the saved-meal actions are hidden",
    (tester) async {
      await _openEditor(tester, _Api());
      expect(find.byKey(const Key('plan_insert_saved_meal')), findsOneWidget);
      await _tap(tester, find.text('Flat food list'));
      expect(find.byKey(const Key('plan_insert_saved_meal')), findsNothing);
      expect(find.byKey(const Key('plan_save_meal_to_library')), findsNothing);
    },
  );

  for (final mode in ThemeMode.values.skip(1)) {
    testWidgets(
      "Given the plan meal library in ${mode.name} mode at 320 px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        final api = _Api(
          meals: [
            _mealJson(
              'm1',
              title: 'Test very long early morning lemon water and seeds',
              type: 'early_morning',
            ),
          ],
        );
        await _openEditor(
          tester,
          api,
          plan: _dayWisePlan(),
          mode: mode,
          textScale: 2,
          size: const Size(320, 640),
        );
        expect(tester.takeException(), isNull);
        await _insert(tester, 'm1');
        expect(tester.takeException(), isNull);
        // The inserted copy matches the saved meal, so a duplicate warning
        // comes first.
        await _tap(tester, find.byKey(const Key('plan_save_meal_to_library')));
        expect(tester.takeException(), isNull);
        await _tap(
          tester,
          find.byKey(const Key('plan_library_duplicate_confirm')),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(LibraryMealFormPage), findsOneWidget);
      },
    );
  }
}
