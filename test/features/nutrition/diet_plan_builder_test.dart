import 'package:dio/dio.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/authorization/account.dart'
    show AuthorizationFailure;
import 'package:fitnep/model/nutrition/food_catalogue_item.dart';
import 'package:fitnep/model/nutrition/food_nutrition_reference.dart';
import 'package:fitnep/model/nutrition/plan_template.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/view/nutrition/pages/diet_plan_builder_page.dart';
import 'package:fitnep/view/nutrition/widgets/plan_start_chooser.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../dietitian/dietitian_fakes.dart';

// Fictional plans, templates and foods only.

const _rice = DietPlanFood(
  foodId: 'bhat-cooked',
  name: 'Rice (cooked)',
  unit: 'g',
  amount: 150,
);
const _oats = DietPlanFood(
  foodId: 'oatmeal-cooked-water',
  name: 'Oats',
  unit: 'g',
  amount: 50,
);

final _milk = DietPlanFood(
  foodId: 'dudh-cow',
  name: 'Cow milk',
  unit: 'ml',
  amount: 200,
  nutrition: FoodNutritionReference.fromJson(const {
    'standard_portion_size': 100,
    'calories_kcal': 61,
    'protein_g': 3.2,
    'carbohydrates_g': 4.8,
    'fat_g': 3.3,
  }),
);

FoodCatalogueItem _catalogueFood(
  String id,
  String name,
  List<String> tags, {
  bool custom = false,
}) => FoodCatalogueItem.fromJson({
  'id': id,
  'name': name,
  'standard_portion_unit': 'g',
  'standard_portion_size': 100,
  'calories_kcal': 100,
  'protein_g': 1,
  'carbohydrates_g': 1,
  'fat_g': 1,
  'allergen_tags': tags,
  'is_custom': custom,
});

/// The FitNep catalogue as the server lists it (fictional subset).
class _Catalogue extends Fake implements FoodCatalogueRepository {
  _Catalogue([List<FoodCatalogueItem>? foods])
    : foods =
          foods ??
          [
            _catalogueFood('bhat-cooked', 'Rice (cooked)', []),
            _catalogueFood('oatmeal-cooked-water', 'Oats', ['oats']),
            _catalogueFood('dudh-cow', 'Cow milk', ['milk']),
            _catalogueFood(
              'chicken-breast-roasted',
              'Chicken breast (roasted)',
              [],
            ),
          ];

  final List<FoodCatalogueItem> foods;
  bool fail = false;
  final searches = <String>[];

  @override
  Future<List<FoodCatalogueItem>> search(String query) async {
    searches.add(query);
    if (fail) {
      throw const AuthorizationFailure('Could not read the food catalogue.');
    }
    return foods;
  }
}

Override _session([FitNepRole role = FitNepRole.dietitian]) =>
    routeSessionProvider.overrideWith(
      (ref) async => (
        uid: 'dietitian-1',
        role: role,
        auditRead: false,
        paymentsVerify: false,
        plansReview: false,
      ),
    );

Future<List<DietPlanBuilderResult>> _pumpBuilder(
  WidgetTester tester, {
  List<DietPlanDay>? days,
  bool isTemplate = false,
  String? sourceTemplate,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size? size,
  ClientIntake? intake,
  FoodCatalogueRepository? catalogue,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final saved = <DietPlanBuilderResult>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        _session(),
        if (intake != null)
          clientIntakeProvider.overrideWith((ref, access) async => intake),
        foodCatalogueRepositoryProvider.overrideWithValue(
          catalogue ?? _Catalogue(),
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
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<bool>(
                    builder: (_) => DietPlanBuilderPage(
                      isTemplate: isTemplate,
                      initialDays: days,
                      clientId: intake == null ? null : 'client-1',
                      viewerId: intake == null ? null : 'dietitian-1',
                      title: isTemplate ? '' : 'Test plan',
                      sourceTemplateTitle: sourceTemplate,
                      onSave: (result) async {
                        saved.add(result);
                        return null;
                      },
                    ),
                  ),
                ),
                child: const Text('Open builder'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open builder'));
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

String _dayCount(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(const Key('plan_builder_day_count')),
        matching: find.byType(Text),
      ),
    )
    .data!;

Future<void> _selectDay(WidgetTester tester, int number) async {
  await _tap(tester, find.byKey(const ValueKey('Plan day')));
  tester
      .widget<CupertinoPicker>(find.byType(CupertinoPicker))
      .scrollController!
      .jumpToItem(number - 1);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Select day'));
  await tester.pumpAndSettle();
}

Future<void> _openMealMenu(WidgetTester tester, int index) =>
    _tap(tester, find.byKey(ValueKey('plan_meal_menu_$index')));

ClientIntake _intake({
  List<String> allergies = const [],
  String restrictions = 'None',
}) => ClientIntake(
  clientId: 'client-1',
  allergies: allergies,
  medicalConditions: const [],
  submittedAt: null,
  updatedAt: null,
  sections: [
    ClientIntakeSection(
      title: 'Food and dietary habits',
      fields: [
        ClientIntakeField(label: 'Dietary restrictions', value: restrictions),
      ],
    ),
  ],
);

void main() {
  group('Diet Plan Builder', () {
    testWidgets(
      "Given a new plan, when it starts, then it is blank with 15 days and the standard meals",
      (tester) async {
        final saved = await _pumpBuilder(tester);
        expect(find.text('New diet plan'), findsOneWidget);
        expect(_dayCount(tester), '15 days');
        expect(find.text('Early Morning'), findsWidgets);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved, hasLength(1));
        final days = saved.single.days;
        expect(days, hasLength(15));
        expect(days.first.meals.map((meal) => meal.title), [
          'Early Morning',
          'Breakfast',
          'Lunch',
          'Snack',
          'Dinner',
        ]);
      },
    );

    testWidgets(
      "Given duration presets or a custom duration, when the duration is set, then the day count follows it",
      (tester) async {
        final saved = await _pumpBuilder(tester);
        await _tap(tester, find.byKey(const Key('plan_duration_7')));
        expect(_dayCount(tester), '7 days');
        await _tap(tester, find.byKey(const Key('plan_duration_30')));
        expect(_dayCount(tester), '30 days');

        await _tap(tester, find.byKey(const Key('plan_duration_custom')));
        await tester.enterText(
          find.byKey(const Key('plan_custom_duration_field')),
          '61',
        );
        await tester.tap(find.byKey(const Key('plan_custom_duration_apply')));
        await tester.pumpAndSettle();
        expect(find.text('Enter 1 to 60 days.'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('plan_custom_duration_field')),
          '10',
        );
        await tester.tap(find.byKey(const Key('plan_custom_duration_apply')));
        await tester.pumpAndSettle();
        expect(_dayCount(tester), '10 days');
        expect(find.text('Custom (10)'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days, hasLength(10));
      },
    );

    testWidgets(
      "Given a plan with planned days, when the user shortens it, then a prompt asks before planned days are removed",
      (tester) async {
        final days = DietPlanBuilderPage.blankDays();
        final withFood = [
          ...days.take(11),
          const DietPlanDay(
            meals: [
              DietPlanMeal(title: 'Lunch', foods: [_rice]),
            ],
          ),
          ...days.skip(12),
        ];
        final saved = await _pumpBuilder(tester, days: withFood);
        await _tap(tester, find.byKey(const Key('plan_duration_7')));
        expect(find.byKey(const Key('plan_duration_confirm')), findsOneWidget);
        expect(find.textContaining('day 12'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(_dayCount(tester), '15 days');

        await _tap(tester, find.byKey(const Key('plan_duration_7')));
        await tester.tap(find.text('Remove days'));
        await tester.pumpAndSettle();
        expect(_dayCount(tester), '7 days');
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days, hasLength(7));
      },
    );

    testWidgets(
      "Given the meal builder, when meals are added, then they can be added from categories or with a custom name",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(meals: [DietPlanMeal(title: 'Early Morning')]),
          ],
        );
        await _tap(tester, find.text('Add meal'));
        expect(
          find.byKey(const Key('plan_meal_category_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.text('Bedtime'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextFormField, 'Bedtime'), findsOneWidget);

        await _tap(tester, find.text('Add meal'));
        await tester.tap(find.byKey(const Key('plan_meal_category_custom')));
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved, isEmpty);
        expect(find.text('Enter a name for meal 3 on day 1.'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Meal name').last,
          'Post-workout shake',
        );
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days.single.meals.map((meal) => meal.title), [
          'Early Morning',
          'Bedtime',
          'Post-workout shake',
        ]);
      },
    );

    testWidgets(
      "Given a day, when it is duplicated, then the copies are not linked",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(
                  title: 'Lunch',
                  time: '13:00',
                  note: 'Steam the greens.',
                  foods: [_rice],
                ),
              ],
            ),
          ],
        );
        await _tap(tester, find.byKey(const Key('plan_duplicate_day')));
        expect(_dayCount(tester), '2 days');
        expect(find.text('Day 1 duplicated as day 2.'), findsOneWidget);
        // Editing the copy leaves day 1 unchanged.
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Lunch'),
          'Light lunch',
        );
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final days = saved.single.days;
        expect(days, hasLength(2));
        expect(days[0].meals.single.title, 'Lunch');
        expect(days[1].meals.single.title, 'Light lunch');
        expect(days[1].meals.single.note, 'Steam the greens.');
        expect(days[1].meals.single.time, '13:00');
        expect(days[1].meals.single.foods.single.foodId, 'bhat-cooked');
      },
    );

    testWidgets(
      "Given meals on one day, when they are copied to other days, then empty meals are filled",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', foods: [_oats]),
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
              ],
            ),
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast'),
                DietPlanMeal(title: 'Dinner', foods: [_rice]),
              ],
            ),
            DietPlanDay(meals: [DietPlanMeal(title: 'Snack')]),
          ],
        );
        await _tap(tester, find.byKey(const Key('plan_copy_meals')));
        expect(find.byKey(const Key('plan_copy_meals_dialog')), findsOneWidget);
        // Copy only Breakfast to days 2 and 3.
        await tester.tap(find.widgetWithText(CheckboxListTile, 'Lunch'));
        await tester.tap(find.widgetWithText(FilterChip, 'Day 2'));
        await tester.tap(find.widgetWithText(FilterChip, 'Day 3'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('plan_copy_meals_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Copied 1 meal to 2 days.'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final days = saved.single.days;
        expect(days[0].meals.map((meal) => meal.title), ['Breakfast', 'Lunch']);
        // Day 2's empty Breakfast was filled; Dinner was kept.
        expect(days[1].meals.map((meal) => meal.title), [
          'Breakfast',
          'Dinner',
        ]);
        expect(days[1].meals.first.foods.single.foodId, 'oatmeal-cooked-water');
        expect(days[2].meals.map((meal) => meal.title), ['Snack', 'Breakfast']);
      },
    );

    testWidgets(
      "Given a day with existing meals, when meals are copied to it, then copying can replace the existing meals",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
              ],
            ),
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Dinner', foods: [_oats]),
              ],
            ),
          ],
        );
        await _tap(tester, find.byKey(const Key('plan_copy_meals')));
        await tester.tap(find.widgetWithText(FilterChip, 'Day 2'));
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('plan_copy_meals_confirm')));
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days[1].meals.map((meal) => meal.title), ['Lunch']);
      },
    );

    testWidgets(
      "Given a day with several meals, when one meal is replaced, then no other meal changes",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', foods: [_oats]),
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
              ],
            ),
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Dinner', note: 'Light.', foods: [_rice]),
              ],
            ),
          ],
        );
        await _openMealMenu(tester, 0);
        await _tap(tester, find.byKey(const Key('plan_replace_meal')));
        expect(
          find.byKey(const Key('plan_replace_meal_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.text('Day 2 · Dinner'));
        await tester.pumpAndSettle();
        expect(
          find.text('Replaced meal 1 on day 1 with “Dinner”.'),
          findsOneWidget,
        );
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final days = saved.single.days;
        expect(days[0].meals.map((meal) => meal.title), ['Dinner', 'Lunch']);
        expect(days[0].meals.first.note, 'Light.');
        expect(days[0].meals.last.foods.single.foodId, 'bhat-cooked');
        expect(days[1].meals.single.title, 'Dinner');
      },
    );

    testWidgets(
      "Given a plan with several days, when a day is edited, then each day is edited on its own",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(meals: [DietPlanMeal(title: 'Breakfast')]),
            DietPlanDay(meals: [DietPlanMeal(title: 'Breakfast')]),
          ],
        );
        await _selectDay(tester, 2);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Breakfast'),
          'Brunch',
        );
        await _selectDay(tester, 1);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days.map((day) => day.meals.single.title), [
          'Breakfast',
          'Brunch',
        ]);
      },
    );

    testWidgets(
      "Given a plan preview, when it shows, then it shows every day and flags meals without foods",
      (tester) async {
        await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
                DietPlanMeal(title: 'Snack'),
              ],
            ),
          ],
        );
        await tester.tap(find.byKey(const Key('plan_builder_preview')));
        await tester.pumpAndSettle();
        expect(find.text('Preview'), findsWidgets);
        expect(find.text('Day 1'), findsOneWidget);
        expect(
          find.byKey(const Key('plan_preview_empty_meals')),
          findsOneWidget,
        );
        expect(find.textContaining('Day 1 · Snack'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a plan from a template, when it shows, then it says it is the client's own copy",
      (tester) async {
        await _pumpBuilder(tester, sourceTemplate: 'Test weight-loss week');
        expect(
          find.byKey(const Key('plan_builder_template_notice')),
          findsOneWidget,
        );
        expect(
          find.textContaining('never change the template'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given a template, when custom foods are checked, then the template refuses custom foods before sending anything",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          isTemplate: true,
          days: [
            DietPlanDay(
              meals: [
                DietPlanMeal(
                  title: 'Lunch',
                  foods: [
                    DietPlanFood(
                      foodId: 'custom-${'a' * 64}',
                      name: 'Test millet flakes',
                      unit: 'g',
                      amount: 30,
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
        expect(find.text('New template'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Template name'),
          'Test template',
        );
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved, isEmpty);
        expect(find.textContaining('catalogue foods only'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a plan day, when it shows, then it shows the whole day with each meal's own Add food",
      (tester) async {
        await _pumpBuilder(
          tester,
          days: [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', time: '08:00', foods: [_milk]),
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
                DietPlanMeal(title: 'Dinner'),
              ],
            ),
          ],
        );
        expect(find.text('Day 1 schedule'), findsOneWidget);
        for (var index = 0; index < 3; index++) {
          expect(find.byKey(ValueKey('plan_meal_card_$index')), findsOneWidget);
          expect(find.byKey(ValueKey('plan_add_food_$index')), findsOneWidget);
        }
        expect(find.byKey(const ValueKey('Meal')), findsNothing);
        expect(find.text('8:00 AM (Nepal time)'), findsOneWidget);
        expect(find.text('Set meal time (optional)'), findsNWidgets(2));
        // Where each food's nutrition comes from.
        expect(find.text('Calculated: 122 kcal'), findsOneWidget);
        expect(find.text('Nutrition unavailable'), findsOneWidget);

        await _tap(tester, find.byKey(const ValueKey('plan_add_food_2')));
        expect(find.byKey(const Key('plan_add_food_sheet')), findsOneWidget);
        expect(find.text('Add food to Dinner'), findsOneWidget);
        expect(find.text('Choose from Food Catalogue'), findsOneWidget);
        expect(find.text('Add Food Manually'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a food, when it is added manually, edited, and saved, then it is saved in full",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', foods: [_milk]),
              ],
            ),
          ],
        );
        await _tap(tester, find.byKey(const ValueKey('plan_add_food_0')));
        await tester.tap(find.byKey(const Key('plan_add_food_manual')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('manual_food_form')), findsOneWidget);

        // Name, amount and unit are required.
        await _tap(tester, find.byKey(const Key('manual_food_save')));
        expect(find.text('Enter a food name.'), findsOneWidget);
        expect(find.text('Enter a unit.'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('manual_food_name')),
          'Homemade millet porridge',
        );
        await tester.enterText(
          find.byKey(const Key('manual_food_amount')),
          '1',
        );
        await tester.enterText(
          find.byKey(const Key('manual_food_unit')),
          'bowl',
        );
        await tester.enterText(
          find.byKey(const Key('manual_food_preparation')),
          'Cooked with water',
        );
        await tester.enterText(
          find.byKey(const Key('manual_food_tags')),
          'Millet, millet',
        );
        await _tap(
          tester,
          find.byKey(const Key('manual_food_nutrition_toggle')),
        );
        await tester.enterText(
          find.byKey(const Key('manual_food_calories')),
          '210',
        );
        await _tap(tester, find.byKey(const Key('manual_food_save')));

        expect(find.text('Homemade millet porridge'), findsOneWidget);
        expect(find.text('1 bowl · Added manually'), findsOneWidget);
        expect(find.text('Preparation: Cooked with water'), findsOneWidget);
        expect(find.text('Entered nutrition: 210 kcal'), findsOneWidget);
        expect(
          find.byKey(const Key('nutrition_summary_manual_note')),
          findsWidgets,
        );

        // Editing opens the same form and keeps the food's identity.
        await _tap(tester, find.text('Homemade millet porridge'));
        expect(find.text('Edit food'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('manual_food_amount')),
          '2',
        );
        await _tap(tester, find.byKey(const Key('manual_food_save')));
        expect(find.text('2 bowl · Added manually'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final foods = saved.single.days.single.meals.single.foods;
        expect(foods.first.foodId, 'dudh-cow');
        final typed = foods.last;
        expect(typed.isManual, isTrue);
        expect(typed.toSelection(), {
          'food_id': typed.foodId,
          'source': 'manual',
          'name': 'Homemade millet porridge',
          'unit': 'bowl',
          'amount': 2.0,
          'preparation': 'Cooked with water',
          'allergen_tags': ['Millet'],
          'entered_nutrition': {'calories_kcal': 210.0},
        });
      },
    );

    testWidgets(
      "Given empty meals, when they are checked, then they are marked and can be removed together",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', foods: [_oats]),
                DietPlanMeal(title: 'Snack'),
                DietPlanMeal(title: 'Bedtime'),
              ],
            ),
          ],
        );
        expect(find.byKey(const ValueKey('plan_meal_empty_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('plan_meal_empty_2')), findsOneWidget);
        expect(
          find.text('2 meals have no foods yet: Snack, Bedtime.'),
          findsOneWidget,
        );
        await _tap(tester, find.byKey(const Key('plan_remove_empty_meals')));
        expect(
          find.byKey(const Key('plan_remove_empty_meals_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('plan_remove_empty_meals_confirm')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Removed 2 empty meals from day 1.'), findsOneWidget);
        expect(find.byKey(const Key('plan_empty_meals_notice')), findsNothing);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved.single.days.single.meals.map((meal) => meal.title), [
          'Breakfast',
        ]);
      },
    );

    testWidgets(
      "Given Review day, when it opens, then it summarises the day before moving on",
      (tester) async {
        await _pumpBuilder(
          tester,
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', time: '08:00', foods: [_oats]),
                DietPlanMeal(title: 'Snack'),
              ],
            ),
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Lunch', foods: [_rice]),
              ],
            ),
          ],
        );
        expect(find.text('Not reviewed'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_review_day')));
        expect(find.byKey(const Key('plan_review_day_dialog')), findsOneWidget);
        expect(find.text('Review day 1'), findsOneWidget);
        expect(find.text('Breakfast · 1 food'), findsOneWidget);
        expect(find.text('Snack · no foods'), findsOneWidget);
        expect(find.byKey(const Key('plan_review_empty')), findsOneWidget);
        expect(find.byKey(const Key('plan_review_no_checks')), findsOneWidget);

        // Keep editing stays on the day.
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(find.text('Day 1 schedule'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('plan_review_day')));
        await tester.tap(find.text('Continue to day 2'));
        await tester.pumpAndSettle();
        expect(find.text('Day 2 schedule'), findsOneWidget);
        await _selectDay(tester, 1);
        expect(find.text('Reviewed'), findsOneWidget);
      },
    );

    testWidgets(
      "Given food conflicts, when the plan is checked, then it warns about each conflict until each has a written reason",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Peanuts'], restrictions: 'Vegetarian'),
          days: [
            DietPlanDay(
              meals: [
                DietPlanMeal(
                  title: 'Lunch',
                  foods: [
                    DietPlanFood.manual(
                      name: 'Peanut butter toast',
                      unit: 'slice',
                      amount: 1,
                    ),
                    const DietPlanFood(
                      foodId: 'chicken-breast-roasted',
                      name: 'Chicken breast (roasted)',
                      unit: 'g',
                      amount: 100,
                    ),
                    _rice,
                  ],
                ),
              ],
            ),
          ],
        );
        // The server's conflicts, shown on each food with Remove and
        // Acknowledge (manual foods are checked by name too).
        expect(
          find.byKey(const ValueKey('plan_meal_warnings_0')),
          findsNothing,
        );
        expect(
          find.text(
            'Day 1, Lunch: Peanut butter toast - Allergy conflict: peanut',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'Day 1, Lunch: Chicken breast (roasted) - '
            "Conflicts with the client's vegetarian diet",
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Rice (cooked) -'), findsNothing);
        await _tap(tester, find.byKey(const Key('plan_review_day')));
        expect(find.byKey(const Key('plan_review_allergies')), findsOneWidget);
        expect(
          find.byKey(const Key('plan_review_restrictions')),
          findsOneWidget,
        );
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();

        await _tap(
          tester,
          find.widgetWithText(TextButton, 'Acknowledge').first,
        );
        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Reason for keeping this food (required)',
          ),
          'Client tolerates peanut butter, confirmed by the doctor.',
        );
        await tester.tap(find.text('Confirm acknowledgement'));
        await tester.pumpAndSettle();
        expect(find.text('Food warning acknowledged.'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_review_day')));
        expect(find.byKey(const Key('plan_review_allergies')), findsNothing);
        expect(
          find.byKey(const Key('plan_review_restrictions')),
          findsOneWidget,
        );
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();

        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final acknowledgements = planFoodAcknowledgements(saved.single.days);
        expect(acknowledgements, hasLength(1));
        expect(acknowledgements.single, {
          'food_id': saved.single.days.single.meals.single.foods.first.foodId,
          'conflict': 'allergy:peanut',
          'reason': 'Client tolerates peanut butter, confirmed by the doctor.',
        });
      },
    );

    // Fix 3: as on the server (`planFoodAllergenTags`), the catalogue's
    // current tags for the exact food ID come first, then the saved tags.
    // Manual and custom foods only ever use their own tags.
    List<DietPlanDay> lunch(List<DietPlanFood> foods) => [
      DietPlanDay(
        meals: [DietPlanMeal(title: 'Lunch', foods: foods)],
      ),
    ];
    const savedPaneer = DietPlanFood(
      foodId: 'paneer-plain',
      name: 'Paneer',
      unit: 'g',
      amount: 50,
    );

    testWidgets(
      "Given an older saved food without tags, when conflicts are checked, then it is checked with the catalogue tags",
      (tester) async {
        final catalogue = _Catalogue([
          _catalogueFood('paneer-plain', 'Paneer', ['milk']),
          _catalogueFood('bhat-cooked', 'Rice (cooked)', []),
        ]);
        final saved = await _pumpBuilder(
          tester,
          // Reported in Nepali (Fix 1): the conflict ID is still allergy:milk.
          intake: _intake(allergies: ['दूध']),
          catalogue: catalogue,
          days: lunch([savedPaneer, _rice]),
        );
        expect(catalogue.searches, ['']);
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: milk'),
          findsOneWidget,
        );
        expect(find.textContaining('Rice (cooked) -'), findsNothing);
        expect(
          find.byKey(const Key('plan_builder_tags_unconfirmed')),
          findsNothing,
        );

        await _tap(
          tester,
          find.widgetWithText(TextButton, 'Acknowledge').first,
        );
        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Reason for keeping this food (required)',
          ),
          'Client tolerates paneer, confirmed by the doctor.',
        );
        await tester.tap(find.text('Confirm acknowledgement'));
        await tester.pumpAndSettle();
        expect(find.text('Food warning acknowledged.'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_review_day')));
        expect(find.byKey(const Key('plan_review_allergies')), findsNothing);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();

        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [
          {
            'food_id': 'paneer-plain',
            'conflict': 'allergy:milk',
            'reason': 'Client tolerates paneer, confirmed by the doctor.',
          },
        ]);
        expect(catalogue.searches, hasLength(1));
      },
    );

    // Fix 5: the server matches a written reason by food ID and conflict, so
    // the builder shows one acknowledgement on every use it covers.
    const taggedPaneer = DietPlanFood(
      foodId: 'paneer-plain',
      name: 'Paneer',
      unit: 'g',
      amount: 50,
      allergenTags: ['milk'],
    );
    const paneerReason = 'Client tolerates paneer, confirmed by the doctor.';
    const paneerPayload = {
      'food_id': 'paneer-plain',
      'conflict': 'allergy:milk',
      'reason': paneerReason,
    };
    final acknowledgeButton = find.widgetWithText(TextButton, 'Acknowledge');
    final acknowledgedText = find.text('Food warning acknowledged.');

    Future<void> acknowledgeFirst(
      WidgetTester tester, {
      int uses = 1,
      String reason = paneerReason,
    }) async {
      await _tap(tester, acknowledgeButton.first);
      final note = find.byKey(const Key('plan_acknowledgement_uses'));
      if (uses == 1) {
        expect(note, findsNothing);
      } else {
        expect(
          tester.widget<Text>(note).data,
          contains('covers all $uses places'),
        );
      }
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Reason for keeping this food (required)',
        ),
        reason,
      );
      await tester.tap(find.text('Confirm acknowledgement'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      "Given the same food in several meals, when one reason is written, then it covers the same food in several meals",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          days: const [
            DietPlanDay(
              meals: [
                DietPlanMeal(title: 'Breakfast', foods: [taggedPaneer]),
                DietPlanMeal(title: 'Lunch', foods: [taggedPaneer, _rice]),
                DietPlanMeal(title: 'Dinner', foods: [taggedPaneer]),
              ],
            ),
          ],
        );
        expect(acknowledgeButton, findsNWidgets(3));
        await acknowledgeFirst(tester, uses: 3);
        expect(acknowledgeButton, findsNothing);
        expect(acknowledgedText, findsNWidgets(3));
        await _tap(tester, find.byKey(const Key('plan_review_day')));
        expect(find.byKey(const Key('plan_review_allergies')), findsNothing);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [paneerPayload]);
        // Foods without the conflict never receive a reason.
        final rice = saved.single.days.single.meals[1].foods.last;
        expect(rice.foodId, 'bhat-cooked');
        expect(rice.acknowledgements, isEmpty);
      },
    );

    testWidgets(
      "Given a reason written on a row, when that row is removed, then the reason covers other days and outlives the row",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          days: [
            ...lunch([taggedPaneer]),
            ...lunch([taggedPaneer]),
          ],
        );
        await acknowledgeFirst(tester, uses: 2);
        await _tap(tester, find.byTooltip('Remove Paneer'));
        expect(acknowledgedText, findsNothing);
        await _selectDay(tester, 2);
        expect(acknowledgedText, findsOneWidget);
        expect(acknowledgeButton, findsNothing);

        // Copies of the food stay covered too.
        await _tap(tester, find.byKey(const Key('plan_duplicate_day')));
        expect(acknowledgedText, findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [paneerPayload]);
      },
    );

    testWidgets(
      "Given a food added again while another use remains, when the reason is checked, then the food is still covered",
      (tester) async {
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          catalogue: _Catalogue([
            _catalogueFood('paneer-plain', 'Paneer', ['milk']),
          ]),
          days: lunch([taggedPaneer]),
        );
        Future<void> addPaneer() async {
          await _tap(tester, find.byKey(const ValueKey('plan_add_food_0')));
          await tester.tap(find.text('Choose from Food Catalogue'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Paneer').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Use amount'));
          await tester.pumpAndSettle();
        }

        await acknowledgeFirst(tester);
        await addPaneer();
        expect(acknowledgedText, findsNWidgets(2));

        // Once every use is gone, a new one needs its own reason.
        await _tap(tester, find.byTooltip('Remove Paneer').first);
        await _tap(tester, find.byTooltip('Remove Paneer'));
        await addPaneer();
        expect(acknowledgedText, findsNothing);
        expect(acknowledgeButton, findsOneWidget);
      },
    );

    testWidgets(
      "Given different food IDs with one name, when they are acknowledged, then they are acknowledged apart",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          days: lunch([
            taggedPaneer,
            const DietPlanFood(
              foodId: 'paneer-other',
              name: 'Paneer',
              unit: 'g',
              amount: 50,
              allergenTags: ['milk'],
            ),
            DietPlanFood.manual(
              name: 'Paneer',
              unit: 'g',
              amount: 50,
              allergenTags: ['milk'],
            ),
          ]),
        );
        expect(acknowledgeButton, findsNWidgets(3));
        await acknowledgeFirst(tester);
        expect(acknowledgedText, findsOneWidget);
        expect(acknowledgeButton, findsNWidgets(2));
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [paneerPayload]);
      },
    );

    testWidgets(
      "Given a conflict found on only one use, when reasons are checked, then that use still needs its own reason",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk', 'Peanuts']),
          days: lunch([
            taggedPaneer,
            const DietPlanFood(
              foodId: 'paneer-plain',
              name: 'Paneer',
              unit: 'g',
              amount: 50,
              allergenTags: ['milk'],
              preparation: 'Fried in peanut oil',
            ),
          ]),
        );
        await acknowledgeFirst(tester, uses: 2);
        // Milk is covered on both; peanut is still open on the fried one.
        expect(acknowledgedText, findsOneWidget);
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: milk'),
          findsNothing,
        );
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: peanut'),
          findsOneWidget,
        );
        await acknowledgeFirst(tester, reason: 'Oil is peanut-free.');
        expect(acknowledgedText, findsNWidgets(2));
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [
          paneerPayload,
          {
            'food_id': 'paneer-plain',
            'conflict': 'allergy:peanut',
            'reason': 'Oil is peanut-free.',
          },
        ]);
        final foods = saved.single.days.single.meals.single.foods;
        expect(foods.first.acknowledgements.keys, ['allergy:milk']);
      },
    );

    testWidgets(
      "Given a reopened plan, when it shows, then its saved reasons show on every use",
      (tester) async {
        // The saved shape: the server stores the reason on each use.
        Map<String, Object> item() => {
          'food_id': 'paneer-plain',
          'name': 'Paneer',
          'unit': 'g',
          'amount': 50,
          'allergen_tags': ['milk'],
          'acknowledgements': [
            {'conflict': 'allergy:milk', 'reason': paneerReason},
          ],
        };
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          days: DietPlanDay.readList([
            {
              'meals': [
                {
                  'title': 'Lunch',
                  'items': [item()],
                },
                {
                  'title': 'Dinner',
                  'items': [item()],
                },
              ],
            },
          ]),
        );
        expect(acknowledgedText, findsNWidgets(2));
        expect(acknowledgeButton, findsNothing);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [paneerPayload]);
      },
    );

    // The server keeps only the reasons sent with the foods (Fix 8).
    testWidgets(
      "Given saved reasons, when the plan is sent without intake checks, then every saved reason is still sent",
      (tester) async {
        final foods = [
          savedPaneer.withAcknowledgements({
            'allergy:milk': paneerReason,
            'restriction:vegan': 'Agreed with the client.',
          }),
          const DietPlanFood(
            foodId: 'manual-typedmix1',
            name: 'Typed mix',
            unit: 'g',
            amount: 30,
            acknowledgements: {'allergy:peanut': 'Peanut-free brand.'},
          ),
        ];
        final saved = await _pumpBuilder(tester, days: lunch(foods));
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [
          paneerPayload,
          {
            'food_id': 'paneer-plain',
            'conflict': 'restriction:vegan',
            'reason': 'Agreed with the client.',
          },
          {
            'food_id': 'manual-typedmix1',
            'conflict': 'allergy:peanut',
            'reason': 'Peanut-free brand.',
          },
        ]);
      },
    );

    testWidgets(
      "Given a saved tag the catalogue dropped, when conflicts are checked, then it is no longer a conflict",
      (tester) async {
        final catalogue = _Catalogue([
          _catalogueFood('paneer-plain', 'Paneer', []),
        ]);
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          catalogue: catalogue,
          days: lunch([
            savedPaneer.withAllergenTags(['milk']),
          ]),
        );
        expect(catalogue.searches, ['']);
        expect(find.textContaining('Allergy conflict'), findsNothing);
        expect(
          find.byKey(const Key('plan_builder_tags_unconfirmed')),
          findsNothing,
        );
      },
    );

    testWidgets(
      "Given an allergen added to the catalogue since saving, when conflicts are checked, then the new allergen is found",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Peanuts', 'Soy']),
          catalogue: _Catalogue([
            _catalogueFood('trail-mix', 'Trail mix', ['peanut']),
          ]),
          days: lunch([
            const DietPlanFood(
              foodId: 'trail-mix',
              name: 'Trail mix',
              unit: 'g',
              amount: 30,
              allergenTags: ['soy'],
            ),
          ]),
        );
        expect(
          find.text('Day 1, Lunch: Trail mix - Allergy conflict: peanut'),
          findsOneWidget,
        );
        expect(find.textContaining('Allergy conflict: soy'), findsNothing);

        await acknowledgeFirst(tester, reason: 'Confirmed by the doctor.');
        expect(acknowledgedText, findsOneWidget);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [
          {
            'food_id': 'trail-mix',
            'conflict': 'allergy:peanut',
            'reason': 'Confirmed by the doctor.',
          },
        ]);
      },
    );

    testWidgets(
      "Given a food the catalogue no longer lists, when conflicts are checked, then it keeps its saved tags",
      (tester) async {
        final catalogue = _Catalogue([
          _catalogueFood('bhat-cooked', 'Rice', []),
        ]);
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          catalogue: catalogue,
          days: lunch([
            savedPaneer.withAllergenTags(['milk']),
          ]),
        );
        expect(catalogue.searches, ['']);
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: milk'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('plan_builder_tags_unconfirmed')),
          findsNothing,
        );
      },
    );

    for (final fail in [false, true]) {
      testWidgets(
        fail
            ? 'Given a failed catalogue read, when the plan saves, then it never removes a saved reason'
            : 'Given the catalogue drops an allergen, when the plan saves, then the reason goes',
        (tester) async {
          final catalogue = _Catalogue([
            _catalogueFood('paneer-plain', 'Paneer', []),
          ])..fail = fail;
          final saved = await _pumpBuilder(
            tester,
            intake: _intake(allergies: ['Milk']),
            catalogue: catalogue,
            days: lunch([
              // No saved tags, so the conflict is unknown until the read.
              savedPaneer.withAcknowledgements({'allergy:milk': paneerReason}),
            ]),
          );
          expect(catalogue.searches, ['']);
          await _tap(tester, find.byKey(const Key('plan_builder_save')));
          expect(
            planFoodAcknowledgements(saved.single.days),
            fail ? [paneerPayload] : isEmpty,
          );
        },
      );
    }

    testWidgets(
      "Given a saved plan, when it reopens and saves again, then it keeps its reasons",
      (tester) async {
        final intake = _intake(allergies: ['Milk']);
        var saved = await _pumpBuilder(
          tester,
          intake: intake,
          days: lunch([taggedPaneer, _rice, taggedPaneer]),
        );
        await acknowledgeFirst(tester, uses: 2);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        final days = saved.single.days;

        await tester.pumpWidget(const SizedBox());
        saved = await _pumpBuilder(tester, intake: intake, days: days);
        expect(acknowledgedText, findsNWidgets(2));
        expect(acknowledgeButton, findsNothing);
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(planFoodAcknowledgements(saved.single.days), [paneerPayload]);
      },
    );

    testWidgets(
      "Given a failed read, when saved tags show, then saved tags stay and the page says they may be old",
      (tester) async {
        final catalogue = _Catalogue([
          _catalogueFood('paneer-plain', 'Paneer', []),
        ])..fail = true;
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          catalogue: catalogue,
          days: lunch([
            savedPaneer.withAllergenTags(['milk']),
            _rice,
            _oats,
            _milk,
          ]),
        );
        expect(
          find.textContaining(
            'Allergy warnings may be incomplete for Paneer, Rice (cooked), Oats '
            'and 1 more: the food catalogue could not be loaded, so their '
            'current allergens are not known.',
          ),
          findsOneWidget,
        );
        // Only the saved tag warns; nothing is invented for untagged foods.
        expect(find.textContaining('Allergy conflict'), findsOneWidget);
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: milk'),
          findsOneWidget,
        );

        catalogue.fail = false;
        await _tap(tester, find.byKey(const Key('plan_builder_tags_retry')));
        expect(find.textContaining('Allergy conflict'), findsNothing);
      },
    );

    testWidgets(
      "Given manual and custom foods, when tags are checked, then they keep their own saved tags",
      (tester) async {
        final custom = 'custom-${'b' * 64}';
        final catalogue = _Catalogue([
          _catalogueFood(custom, 'House mix', [], custom: true),
        ]);
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Sesame']),
          catalogue: catalogue,
          days: lunch([
            DietPlanFood.manual(
              name: 'Typed mix',
              unit: 'bowl',
              amount: 1,
              allergenTags: ['sesame'],
            ),
            DietPlanFood(
              foodId: custom,
              name: 'House mix',
              unit: 'g',
              amount: 50,
              allergenTags: const ['sesame'],
            ),
          ]),
        );
        expect(catalogue.searches, isEmpty);
        expect(
          find.text('Day 1, Lunch: Typed mix - Allergy conflict: sesame'),
          findsOneWidget,
        );
        expect(
          find.text('Day 1, Lunch: House mix - Allergy conflict: sesame'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given manual and custom foods, when catalogue tags are checked, then they never use catalogue tags",
      (tester) async {
        final custom = 'custom-${'a' * 64}';
        final catalogue = _Catalogue([
          _catalogueFood('house-mix', 'House mix', ['sesame']),
          _catalogueFood(custom, 'House mix', ['sesame'], custom: true),
        ]);
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Sesame']),
          catalogue: catalogue,
          days: lunch([
            DietPlanFood.manual(name: 'House mix', unit: 'bowl', amount: 1),
            DietPlanFood(
              foodId: custom,
              name: 'House mix',
              unit: 'g',
              amount: 50,
            ),
          ]),
        );
        expect(catalogue.searches, isEmpty);
        expect(find.textContaining('Allergy conflict'), findsNothing);
        expect(
          find.byKey(const Key('plan_builder_tags_unconfirmed')),
          findsNothing,
        );
      },
    );

    testWidgets(
      "Given a food the catalogue no longer lists, when tags are checked, then it is flagged, not cleared",
      (tester) async {
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['Milk']),
          catalogue: _Catalogue([_catalogueFood('bhat-cooked', 'Rice', [])]),
          days: lunch([
            const DietPlanFood(
              foodId: 'retired-food',
              name: 'Retired dessert',
              unit: 'g',
              amount: 80,
            ),
            _rice,
          ]),
        );
        final notice = find.byKey(const Key('plan_builder_tags_unconfirmed'));
        expect(notice, findsOneWidget);
        expect(
          find.descendant(
            of: notice,
            matching: find.textContaining(
              'Allergy warnings may be incomplete for Retired dessert: the '
              'FitNep catalogue no longer lists this food',
            ),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Rice (cooked)'), findsWidgets);
        expect(
          find.descendant(of: notice, matching: find.textContaining('Rice')),
          findsNothing,
        );
        // No tags are invented, so no conflict is shown for it either.
        expect(find.textContaining('Retired dessert -'), findsNothing);
        expect(find.byKey(const Key('plan_builder_tags_retry')), findsNothing);
      },
    );

    testWidgets(
      "Given a failed catalogue read, when the error shows, then it can be retried",
      (tester) async {
        final catalogue = _Catalogue([
          _catalogueFood('paneer-plain', 'Paneer', ['milk']),
        ])..fail = true;
        await _pumpBuilder(
          tester,
          intake: _intake(allergies: ['dudh']),
          catalogue: catalogue,
          days: lunch([savedPaneer]),
        );
        expect(
          find.textContaining('the food catalogue could not be loaded'),
          findsOneWidget,
        );
        expect(find.textContaining('Paneer -'), findsNothing);

        catalogue.fail = false;
        await _tap(tester, find.byKey(const Key('plan_builder_tags_retry')));
        expect(catalogue.searches, ['', '']);
        expect(
          find.byKey(const Key('plan_builder_tags_unconfirmed')),
          findsNothing,
        );
        expect(
          find.text('Day 1, Lunch: Paneer - Allergy conflict: milk'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given no client intake checks, when tags are checked, then no catalogue read runs",
      (tester) async {
        final catalogue = _Catalogue();
        await _pumpBuilder(
          tester,
          catalogue: catalogue,
          days: lunch([savedPaneer]),
        );
        expect(catalogue.searches, isEmpty);
      },
    );

    testWidgets(
      "Given a template, when manually added foods are checked, then the template refuses them",
      (tester) async {
        final saved = await _pumpBuilder(
          tester,
          isTemplate: true,
          days: [
            DietPlanDay(
              meals: [
                DietPlanMeal(
                  title: 'Lunch',
                  foods: [
                    DietPlanFood.manual(
                      name: 'Test stew',
                      unit: 'bowl',
                      amount: 1,
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Template name'),
          'Test template',
        );
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(saved, isEmpty);
        expect(
          find.textContaining('custom or manually added foods'),
          findsOneWidget,
        );
      },
    );

    for (final mode in ThemeMode.values.where((m) => m != ThemeMode.system)) {
      testWidgets(
        "Given the plan builder in ${mode.name} mode at 320 px and 2x text, when it opens, then it fits the screen",
        (tester) async {
          await _pumpBuilder(
            tester,
            mode: mode,
            textScale: 2,
            size: const Size(320, 640),
          );
          expect(tester.takeException(), isNull);
          await tester.dragUntilVisible(
            find.byKey(const Key('plan_review_day')),
            find.byKey(const Key('plan_builder_scroll')),
            const Offset(0, -200),
          );
          expect(tester.takeException(), isNull);
          // The Review day dialog, the Add food choice and the manual form.
          await _tap(tester, find.byKey(const Key('plan_review_day')));
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('Keep editing'));
          await tester.pumpAndSettle();
          await _tap(tester, find.byKey(const ValueKey('plan_add_food_0')));
          expect(find.byKey(const Key('plan_add_food_sheet')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await _tap(tester, find.byKey(const Key('plan_add_food_manual')));
          expect(find.byKey(const Key('manual_food_form')), findsOneWidget);
          await tester.dragUntilVisible(
            find.byKey(const Key('manual_food_nutrition_toggle')),
            find
                .descendant(
                  of: find.byKey(const Key('manual_food_form')),
                  matching: find.byType(Scrollable),
                )
                .first,
            const Offset(0, -100),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Shared plan templates', () {
    testWidgets(
      "Given the start dialog, when it opens, then it offers a blank plan or a template",
      (tester) async {
        final api = _TemplateApi();
        PlanStart? start;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              _session(),
              authorizationRepositoryProvider.overrideWithValue(api),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () async => start = await choosePlanStart(
                      context,
                      templatesAllowed: true,
                    ),
                    child: const Text('Start'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Start'));
        await tester.pumpAndSettle();
        expect(find.text('Create new plan'), findsOneWidget);
        expect(find.text('Use shared template'), findsOneWidget);
        await tester.tap(find.byKey(const Key('plan_start_blank')));
        await tester.pumpAndSettle();
        expect(start, isNotNull);
        expect(start!.template, isNull);

        await tester.tap(find.text('Start'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('plan_start_template')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('plan_template_picker')), findsOneWidget);
        expect(find.text('By Test Dietitian B'), findsOneWidget);
        await tester.tap(find.text('Test 7-day reset'));
        await tester.pumpAndSettle();
        expect(start!.template?.id, 'other');
        expect(start!.template?.days, hasLength(7));
        expect(
          api.calls.map((call) => call.path),
          contains('plan-templates/other'),
        );
      },
    );

    testWidgets(
      "Given a user without permission, when the start dialog opens, then it hides templates",
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [_session()],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () =>
                        choosePlanStart(context, templatesAllowed: false),
                    child: const Text('Start'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Start'));
        await tester.pumpAndSettle();
        expect(find.text('Use shared template'), findsNothing);
      },
    );

    testWidgets(
      "Given another user's plan, when its actions show, then others see Duplicate but never Edit or Delete",
      (tester) async {
        final api = _TemplateApi();
        await _pumpLibrary(tester, api);
        expect(find.text('Created by you'), findsOneWidget);
        expect(find.text('By Test Dietitian B'), findsOneWidget);
        await tester.tap(find.text('Test 7-day reset'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('plan_template_read_only')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('plan_template_duplicate')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('plan_template_edit')), findsNothing);
        expect(find.byKey(const Key('plan_template_delete')), findsNothing);

        await tester.tap(find.byKey(const Key('plan_template_duplicate')));
        await tester.pumpAndSettle();
        final duplicate = api.calls.lastWhere(
          (call) => call.path == 'plan-templates/other/duplicate',
        );
        expect(duplicate.method, 'POST');
        expect(duplicate.data?['request_id'], isA<String>());
        // The copy opens, owned by the dietitian.
        expect(find.byKey(const Key('plan_template_edit')), findsOneWidget);
        expect(find.text('Copy of Test 7-day reset'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a plan created by the user, when they delete it after confirming, then the plan is deleted",
      (tester) async {
        final api = _TemplateApi();
        await _pumpLibrary(tester, api);
        await tester.tap(find.text('Test own plan'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('plan_template_read_only')), findsNothing);
        await tester.tap(find.byKey(const Key('plan_template_delete')));
        await tester.pumpAndSettle();
        expect(find.textContaining('not changed'), findsOneWidget);
        await tester.tap(find.byKey(const Key('plan_template_delete_confirm')));
        await tester.pumpAndSettle();
        final delete = api.calls.lastWhere(
          (call) => call.path == 'plan-templates/own/delete',
        );
        expect(delete.data, {'revision': 2});
        expect(find.text('Plan templates'), findsOneWidget);
        expect(find.text('Test own plan'), findsNothing);
      },
    );

    testWidgets(
      "Given an edit is refused, when the refusal returns, then the server message shows",
      (tester) async {
        final api = _TemplateApi()..refuseEdits = true;
        await _pumpLibrary(tester, api);
        await tester.tap(find.text('Test own plan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('plan_template_edit')));
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const Key('plan_builder_save')));
        expect(
          find.textContaining('Only the dietitian who created'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given the plans list, when it loads or fails, then empty and error states show",
      (tester) async {
        final api = _TemplateApi(templates: []);
        await _pumpLibrary(tester, api);
        expect(find.byKey(const Key('plan_templates_empty')), findsOneWidget);
        api.failList = true;
        await tester.tap(find.byKey(const Key('plan_templates_filter_mine')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('plan_templates_error')), findsOneWidget);
      },
    );

    test("Given template data, when it is parsed and sent, then parsing is strict and only content is sent", () {
      final template = PlanTemplate.fromJson(_template('own', owner: true));
      expect(template.isOwner, isTrue);
      expect(template.days, hasLength(2));
      expect(
        () => PlanTemplateSummary.fromJson({
          ..._template('x', owner: true),
          'is_owner': 'yes',
        }),
        throwsFormatException,
      );
      final draft = PlanTemplateDraft(
        title: ' Test ',
        description: '',
        days: template.days,
      ).toJson();
      expect(draft.keys, ['title', 'description', 'days']);
      expect(draft['title'], 'Test');
      expect((draft['days'] as List).first, {
        'meals': [
          {
            'title': 'Lunch',
            'items': [
              {'food_id': 'bhat-cooked', 'amount': 150},
            ],
          },
        ],
      });
    });
  });
}

Map<String, dynamic> _template(
  String id, {
  required bool owner,
  String title = 'Test template',
  int days = 2,
  int revision = 2,
}) => {
  'id': id,
  'title': title,
  'description': '',
  'owner_name': owner ? 'Test Dietitian A' : 'Test Dietitian B',
  'is_owner': owner,
  'day_count': days,
  'meal_count': days,
  'revision': revision,
  'source_template_id': null,
  'created_at': '2026-12-18T00:00:00.000Z',
  'updated_at': '2026-12-18T00:00:00.000Z',
  'days': [
    for (var day = 0; day < days; day++)
      {
        'meals': [
          {
            'title': 'Lunch',
            'items': [
              {
                'food_id': 'bhat-cooked',
                'name': 'Rice (cooked)',
                'unit': 'g',
                'amount': 150,
              },
            ],
          },
        ],
      },
  ],
};

typedef _Call = ({String method, String path, Map<String, dynamic>? data});

class _TemplateApi extends Fake implements AuthorizationRepository {
  _TemplateApi({List<Map<String, dynamic>>? templates})
    : templates =
          templates ??
          [
            _template('own', owner: true, title: 'Test own plan'),
            _template(
              'other',
              owner: false,
              title: 'Test 7-day reset',
              days: 7,
            ),
          ];

  final List<Map<String, dynamic>> templates;
  final calls = <_Call>[];
  bool failList = false;
  bool refuseEdits = false;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add((method: method, path: path, data: data));
    if (path == 'plan-templates' && method == 'GET') {
      if (failList) {
        throw AuthorizationRequestFailure(
          'Server unavailable.',
          host: 'api.example.test',
          type: DioExceptionType.badResponse,
          statusCode: 503,
        );
      }
      final mine = query?['owner'] == 'me';
      return {
        'templates': [
          for (final item in templates)
            if (!mine || item['is_owner'] == true) Map.of(item)..remove('days'),
        ],
        'counts': {'own': templates.where((t) => t['is_owner'] == true).length},
        'limits': {'own_max': 100},
      };
    }
    final id = path.split('/')[1];
    final template = templates.firstWhere((item) => item['id'] == id);
    if (path.endsWith('/duplicate')) {
      final copy = {
        ...template,
        'id': 'copy',
        'title': 'Copy of ${template['title']}',
        'is_owner': true,
        'revision': 1,
        'source_template_id': id,
      };
      templates.add(copy);
      return {'template': copy};
    }
    if (path.endsWith('/delete')) {
      templates.remove(template);
      return {'id': id, 'deleted': true};
    }
    if (method == 'PATCH' && refuseEdits) {
      throw AuthorizationRequestFailure(
        'Only the dietitian who created this template can edit it. '
        'Duplicate it to make your own copy.',
        host: 'api.example.test',
        type: DioExceptionType.badResponse,
        statusCode: 403,
      );
    }
    return {'template': template};
  }
}

Future<void> _pumpLibrary(WidgetTester tester, _TemplateApi api) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      _session(),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(dietitianAccount()),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(AppRoutes.dietitianPlanTemplates);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}
