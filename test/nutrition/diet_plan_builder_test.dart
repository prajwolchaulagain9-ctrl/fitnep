import 'package:fitnep/health_assessment/models/client_intake.dart';
import 'package:fitnep/nutrition/models/diet_plan_day.dart';
import 'package:fitnep/nutrition/models/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/account/models/account.dart' show AuthorizationFailure;
import 'package:fitnep/nutrition/models/food_catalogue_item.dart';
import 'package:fitnep/nutrition/data/food_catalogue_repository.dart';
import 'package:fitnep/nutrition/screens/diet_plan_builder_page.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/health_assessment/providers/client_intake_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/each_case.dart';

// Fictional plans, templates and foods only.

const _rice = DietPlanFood(
  foodId: 'bhat-cooked',
  name: 'Rice (cooked)',
  unit: 'g',
  amount: 150,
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
    // Patient safety: a food that conflicts with a reported allergy or
    // restriction needs the dietitian's own written reason, never a silent
    // acceptance.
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

    // The server counts only the reasons sent with a save, so a reopened plan
    // has to send its earlier ones again.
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

    testWidgetsForEach(
      "Given the plan builder in both modes at 320 px and 2x text, when it opens, then it fits the screen",
      bothModes,
      (tester, mode) async {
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
  });
}
