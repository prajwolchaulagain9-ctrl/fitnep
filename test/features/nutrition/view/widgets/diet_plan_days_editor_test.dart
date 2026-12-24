import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/food_catalogue_item.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_days_editor.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// When the day editor shares written reasons. Fictional foods only.

const _milk = 'allergy:milk';
const _peanut = 'allergy:peanut';
const _reason = 'Confirmed by the doctor.';
const _milkOnly = {_milk: _reason};

DietPlanFood _paneer({
  Map<String, String> reasons = const {},
  String? preparation,
  String id = 'paneer-plain',
}) => DietPlanFood(
  foodId: id,
  name: 'Paneer',
  unit: 'g',
  amount: 50,
  allergenTags: const ['milk'],
  preparation: preparation,
  acknowledgements: reasons,
);

const _fried = 'Fried in peanut oil';

const _rice = DietPlanFood(
  foodId: 'bhat-cooked',
  name: 'Rice',
  unit: 'g',
  amount: 150,
);

DietPlanMeal _meal(String title, List<DietPlanFood> foods) =>
    DietPlanMeal(title: title, foods: foods);

DietPlanDay _day(List<DietPlanMeal> meals) => DietPlanDay(meals: meals);

/// Milk by tag, peanut by preparation note.
Map<String, String> _conflicts(DietPlanFood food) => {
  if (food.allergenTags.contains('milk')) _milk: 'Allergy conflict: milk',
  if (food.preparation?.contains('peanut') ?? false)
    _peanut: 'Allergy conflict: peanut',
};

class _Catalogue extends Fake implements FoodCatalogueRepository {
  @override
  Future<List<FoodCatalogueItem>> search(String query) async => [
    FoodCatalogueItem.fromJson(const {
      'id': 'paneer-plain',
      'name': 'Paneer',
      'standard_portion_unit': 'g',
      'standard_portion_size': 100,
      'calories_kcal': 100,
      'protein_g': 1,
      'carbohydrates_g': 1,
      'fat_g': 1,
      'allergen_tags': ['milk'],
      'is_custom': false,
    }),
  ];
}

class _Harness {
  final key = GlobalKey<DietPlanDaysEditorState>();
  Map<String, String> Function(DietPlanFood)? conflictsFor = _conflicts;
  bool Function(DietPlanFood)? conflictsConfirmed;
  PlanFoodSwap? swap;
  DietPlanMeal? savedMeal;
  bool planTools = true;

  List<DietPlanFood> get foods => [
    for (final day in key.currentState!.days)
      for (final meal in day.meals) ...meal.foods,
  ];

  /// Every food's reasons, in plan order.
  List<Map<String, String>> get reasons => [
    for (final food in foods) food.acknowledgements,
  ];

  Future<void> pump(WidgetTester tester, List<DietPlanDay> days) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          foodCatalogueRepositoryProvider.overrideWithValue(_Catalogue()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: DietPlanDaysEditor(
                key: key,
                initialDays: days,
                planTools: planTools,
                conflictsFor: conflictsFor,
                conflictsConfirmed: conflictsConfirmed,
                onSwapFood: (meal, label, planFoods) async => swap,
                onInsertSavedMeal: (planFoods) async => savedMeal,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String item, {int meal = 0}) async {
  await _tap(tester, find.byKey(ValueKey('plan_meal_menu_$meal')));
  await tester.tap(find.byKey(Key(item)));
  await tester.pumpAndSettle();
}

Future<void> _writeReason(
  WidgetTester tester, [
  String reason = _reason,
]) async {
  await _tap(tester, find.widgetWithText(TextButton, 'Acknowledge').first);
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

Future<void> _addPaneer(WidgetTester tester, {int meal = 0}) async {
  await _tap(tester, find.byKey(ValueKey('plan_add_food_$meal')));
  await tester.tap(find.text('Paneer').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Use amount'));
  await tester.pumpAndSettle();
}

void main() {
  late _Harness editor;
  setUp(() => editor = _Harness());

  group('opening and rebuilding', () {
    final days = [
      _day([
        _meal('Lunch', [_paneer(reasons: _milkOnly), _rice]),
        _meal('Dinner', [_paneer(), _paneer(id: 'paneer-other')]),
      ]),
      _day([
        _meal('Lunch', [
          _paneer(reasons: {_milk: 'Own reason.'}),
        ]),
      ]),
    ];
    const shared = [
      _milkOnly,
      <String, String>{},
      _milkOnly,
      <String, String>{},
      {_milk: 'Own reason.'},
    ];

    testWidgets(
      "Given a saved plan, when the days editor opens, then reasons are shared",
      (tester) async {
        await editor.pump(tester, days);
        // Not to rice, not to another food ID, and not over another reason.
        expect(editor.reasons, shared);
      },
    );

    testWidgets(
      "Given client checks are loading, when they finish, then reasons are shared once",
      (tester) async {
        editor.conflictsFor = null;
        await editor.pump(tester, days);
        expect(editor.reasons[2], isEmpty);
        editor.conflictsFor = _conflicts;
        await editor.pump(tester, days);
        expect(editor.reasons, shared);
      },
    );

    testWidgets(
      "Given confirmed foods, when reasons are shared, then reasons are shared only between confirmed foods",
      (tester) async {
        final plan = [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
            _meal('Dinner', [_paneer(preparation: 'Grilled')]),
          ]),
        ];
        Future<void> confirm(bool Function(DietPlanFood) confirmed) async {
          editor.conflictsConfirmed = confirmed;
          await editor.pump(tester, plan);
        }

        await confirm((_) => false);
        expect(editor.reasons, [_milkOnly, isEmpty]);
        // Only the food holding the reason, then only the one missing it.
        await confirm((food) => food.preparation == null);
        expect(editor.reasons, [_milkOnly, isEmpty]);
        await confirm((food) => food.preparation != null);
        expect(editor.reasons, [_milkOnly, isEmpty]);
        await confirm((_) => true);
        expect(editor.reasons, [_milkOnly, _milkOnly]);
      },
    );

    testWidgets(
      "Given the days editor, when it rebuilds, then the plan never changes",
      (tester) async {
        var active = false;
        editor.conflictsFor = (food) => active ? _conflicts(food) : const {};
        editor.conflictsConfirmed = (_) => active;
        await editor.pump(tester, days);
        final before = editor.foods;
        // The conflicts differ now, but building alone must not act on them.
        active = true;
        tester.element(find.byType(DietPlanDaysEditor)).markNeedsBuild();
        await tester.pumpAndSettle();
        expect(find.text('Food warning acknowledged.'), findsOneWidget);
        var after = editor.foods;
        for (final (index, food) in before.indexed) {
          expect(after[index], same(food));
        }

        // Once shared, a new widget with the same conflicts changes nothing.
        await editor.pump(tester, days);
        final settled = editor.foods;
        await editor.pump(tester, days);
        after = editor.foods;
        for (final (index, food) in settled.indexed) {
          expect(after[index], same(food));
        }
      },
    );

    testWidgets(
      "Given a food without the conflict, when reasons are shared, then a reason is not shared from it",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [
              _paneer(reasons: {_peanut: 'Old reason.'}),
              _paneer(preparation: _fried),
            ]),
          ]),
        ]);
        expect(editor.reasons.last, isEmpty);
        await _writeReason(tester);
        expect(editor.reasons.last, {_milk: _reason});
      },
    );
  });

  group('conflicts that end', () {
    List<DietPlanDay> plan(List<DietPlanFood> foods) => [
      _day([_meal('Lunch', foods)]),
    ];

    /// Edits the food in [row], as from its amount dialog.
    Future<void> prepare(
      WidgetTester tester,
      String note, {
      int row = 0,
    }) async {
      await _tap(tester, find.text('Paneer').at(row));
      await tester.enterText(
        find.byKey(const Key('food_amount_preparation')),
        note,
      );
      await tester.tap(find.text('Use amount'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      "Given the conflict ends, when the reason is checked, then its reason is removed and a return needs a new one",
      (tester) async {
        final days = plan([_paneer(reasons: _milkOnly)]);
        await editor.pump(tester, days);
        expect(editor.reasons, [_milkOnly]);
        editor.conflictsFor = (_) => const {};
        await editor.pump(tester, days);
        expect(editor.reasons, [isEmpty]);

        editor.conflictsFor = _conflicts;
        await editor.pump(tester, days);
        expect(editor.reasons, [isEmpty]);
        expect(find.text('Acknowledge'), findsOneWidget);
        await _writeReason(tester, 'Asked again.');
        expect(editor.reasons, [
          {_milk: 'Asked again.'},
        ]);
      },
    );

    testWidgets(
      "Given another conflict has its own reason, when one conflict ends, then only that conflict loses its reason",
      (tester) async {
        await editor.pump(
          tester,
          plan([
            _paneer(reasons: {_milk: _reason, _peanut: 'Old reason.'}),
            _paneer(
              preparation: _fried,
              reasons: {_peanut: 'Peanut-free oil.'},
            ),
          ]),
        );
        // The old reason neither stays nor replaces the valid one, and the
        // active milk reason is still shared.
        expect(editor.reasons, [
          _milkOnly,
          {_peanut: 'Peanut-free oil.', _milk: _reason},
        ]);
      },
    );

    testWidgets(
      "Given a food use is removed, when reasons are shared, then its reason cannot reach another use",
      (tester) async {
        await editor.pump(
          tester,
          plan([
            _paneer(reasons: {_peanut: 'Old reason.'}),
            _paneer(preparation: _fried),
          ]),
        );
        expect(editor.reasons, [isEmpty, isEmpty]);
        await prepare(tester, _fried);
        expect(editor.reasons, [isEmpty, isEmpty]);
        expect(find.text('Acknowledge'), findsNWidgets(2));
      },
    );

    for (final confirmed in [true, false]) {
      testWidgets(
        "Given a food with a conflict (${confirmed ? 'confirmed' : 'unconfirmed'} tags), when the food is edited, then its reason ends",
        (tester) async {
          editor.conflictsConfirmed = (_) => confirmed;
          const both = {_milk: _reason, _peanut: 'Peanut-free oil.'};
          await editor.pump(
            tester,
            plan([_paneer(preparation: _fried, reasons: both)]),
          );
          expect(editor.reasons, [both]);
          await prepare(tester, 'Grilled');
          expect(editor.reasons, [_milkOnly]);
          await prepare(tester, _fried);
          expect(editor.reasons, [_milkOnly]);
          expect(find.text('Acknowledge'), findsOneWidget);
        },
      );
    }

    testWidgets(
      "Given a missing checker, when the plan updates, then nothing is removed",
      (tester) async {
        const old = {_milk: _reason, _peanut: 'Old reason.'};
        final days = plan([_paneer(reasons: old)]);
        editor.conflictsFor = null;
        await editor.pump(tester, days);
        expect(editor.reasons, [old]);
        await prepare(tester, 'Grilled');
        expect(editor.reasons, [old]);
        editor.conflictsFor = _conflicts;
        await editor.pump(tester, days);
        expect(editor.reasons, [_milkOnly]);
        // Lost again, for example while the intake reloads.
        editor.conflictsFor = null;
        await editor.pump(tester, days);
        expect(editor.reasons, [_milkOnly]);
      },
    );

    testWidgets(
      "Given unconfirmed conflicts, when the plan updates or a food is edited, then nothing is removed",
      (tester) async {
        final days = plan([_paneer(reasons: _milkOnly)]);
        editor
          ..conflictsFor = ((_) => const {})
          ..conflictsConfirmed = (_) => false;
        await editor.pump(tester, days);
        expect(editor.reasons, [_milkOnly]);
        await prepare(tester, 'Grilled');
        expect(editor.reasons, [_milkOnly]);
        editor.conflictsConfirmed = (_) => true;
        await editor.pump(tester, days);
        expect(editor.reasons, [isEmpty]);
      },
    );
  });

  group('adding and removing', () {
    testWidgets(
      "Given a written reason, when other uses appear and its row is removed, then the reason reaches every use and outlives its row",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(), _paneer()]),
          ]),
          _day([
            _meal('Lunch', [_paneer()]),
          ]),
        ]);
        await _writeReason(tester);
        expect(editor.reasons, [_milkOnly, _milkOnly, _milkOnly]);
        await _tap(tester, find.byTooltip('Remove Paneer').first);
        expect(editor.reasons, [_milkOnly, _milkOnly]);
      },
    );

    testWidgets(
      "Given a food with a reason, when another use is added, then the new use is covered until the last use is removed",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
        ]);
        await _addPaneer(tester);
        expect(editor.reasons, [_milkOnly, _milkOnly]);
        await _tap(tester, find.byTooltip('Remove Paneer').first);
        await _tap(tester, find.byTooltip('Remove Paneer'));
        await _addPaneer(tester);
        expect(editor.reasons, [isEmpty]);
        expect(find.text('Acknowledge'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a food with reasons for several conflicts, when a new use is added, then the new use takes only the reasons for its own conflicts",
      (tester) async {
        const both = {_milk: _reason, _peanut: 'Peanut-free oil.'};
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(preparation: _fried, reasons: both)]),
          ]),
        ]);
        await _addPaneer(tester);
        expect(editor.reasons, [both, _milkOnly]);

        // The last fried use goes; frying the other one needs a new reason.
        await _tap(tester, find.byTooltip('Remove Paneer').first);
        await _tap(tester, find.text('Paneer'));
        await tester.enterText(
          find.byKey(const Key('food_amount_preparation')),
          _fried,
        );
        await tester.tap(find.text('Use amount'));
        await tester.pumpAndSettle();
        expect(editor.foods.single.preparation, _fried);
        expect(editor.reasons, [_milkOnly]);
        expect(find.text('Acknowledge'), findsOneWidget);
      },
    );
  });

  group('while the checks are not confirmed', () {
    final coverage = find.byKey(const Key('plan_acknowledgement_uses'));
    final days = [
      _day([
        _meal('Lunch', [_paneer(reasons: _milkOnly)]),
      ]),
    ];

    for (final (label, conflictsFor) in [
      ('unconfirmed', _conflicts),
      ('missing', null),
    ]) {
      testWidgets(
        "Given a picked food ($label), when it is added, then it inherits no reason until it is confirmed",
        (tester) async {
          editor
            ..conflictsFor = conflictsFor
            ..conflictsConfirmed = (_) => false;
          await editor.pump(tester, days);
          await _addPaneer(tester);
          expect(editor.reasons, [_milkOnly, isEmpty]);
          editor
            ..conflictsFor = _conflicts
            ..conflictsConfirmed = null;
          await editor.pump(tester, days);
          expect(editor.reasons, [_milkOnly, _milkOnly]);
        },
      );
    }

    testWidgets(
      "Given a copied day, when the copy is made, then it keeps its reasons and a swapped-in food gets none",
      (tester) async {
        editor
          ..conflictsConfirmed = ((_) => false)
          ..swap = (index: 0, food: _paneer(reasons: _milkOnly));
        final plan = [
          _day([
            _meal('Lunch', [_rice, _paneer(reasons: _milkOnly)]),
          ]),
        ];
        await editor.pump(tester, plan);
        await _tap(tester, find.byKey(const Key('plan_duplicate_day')));
        expect(editor.reasons, [isEmpty, _milkOnly, isEmpty, _milkOnly]);
        await _menu(tester, 'plan_exchange_swap');
        expect(editor.reasons, [isEmpty, _milkOnly, isEmpty, _milkOnly]);
        expect(editor.foods[2].foodId, 'paneer-plain');

        // Confirming shares the reason and is no change to the plan, so the
        // swap can still be undone.
        editor.conflictsConfirmed = null;
        await editor.pump(tester, plan);
        expect(editor.reasons, [isEmpty, _milkOnly, _milkOnly, _milkOnly]);
        await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
        expect(editor.foods[2].foodId, 'bhat-cooked');
        expect(editor.reasons, [isEmpty, _milkOnly, isEmpty, _milkOnly]);
      },
    );

    testWidgets(
      "Given the reason dialog, when it opens, then it says which uses a reason covers",
      (tester) async {
        final plan = [
          _day([
            _meal('Lunch', [_paneer(), _paneer()]),
            _meal('Dinner', [_paneer(preparation: 'Grilled')]),
          ]),
        ];
        Future<void> expectCoverage(
          List<String> parts, {
          bool all = false,
        }) async {
          await editor.pump(tester, plan);
          await _tap(
            tester,
            find.widgetWithText(TextButton, 'Acknowledge').first,
          );
          final text = tester.widget<Text>(coverage).data!;
          for (final part in parts) {
            expect(text, contains(part));
          }
          expect(text.contains('covers all'), all);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }

        editor.conflictsConfirmed = (_) => false;
        await expectCoverage(['covers only this place', '2 other places']);
        editor.conflictsConfirmed = (food) => food.preparation == null;
        await expectCoverage(['covers 2 places', '1 other place,']);
        editor.conflictsConfirmed = null;
        await expectCoverage(['covers all 3 places'], all: true);
      },
    );

    testWidgets(
      "Given a reason written on a row, when the row is unconfirmed, then the reason stays on its row until confirmation",
      (tester) async {
        editor.conflictsConfirmed = (_) => false;
        final plan = [
          _day([
            _meal('Lunch', [_paneer(), _paneer()]),
          ]),
        ];
        await editor.pump(tester, plan);
        await _writeReason(tester);
        expect(editor.reasons, [_milkOnly, isEmpty]);
        expect(find.text('Food warning acknowledged.'), findsOneWidget);
        expect(find.text('Acknowledge'), findsOneWidget);
        editor.conflictsConfirmed = null;
        await editor.pump(tester, plan);
        expect(editor.reasons, [_milkOnly, _milkOnly]);
        expect(find.text('Acknowledge'), findsNothing);
      },
    );
  });

  group('copying', () {
    testWidgets(
      "Given a day with reasons, when the day is duplicated, then the copy keeps its reasons",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly), _rice]),
          ]),
        ]);
        await _tap(tester, find.byKey(const Key('plan_duplicate_day')));
        expect(editor.reasons, [_milkOnly, isEmpty, _milkOnly, isEmpty]);
      },
    );

    testWidgets(
      "Given meals with reasons, when they are copied, then the copies keep their reasons",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
          _day([
            _meal('Dinner', [_rice]),
          ]),
        ]);
        await _tap(tester, find.byKey(const Key('plan_copy_meals')));
        await _tap(tester, find.text('Select all days'));
        await _tap(tester, find.byKey(const Key('plan_copy_meals_confirm')));
        expect(editor.reasons, [_milkOnly, isEmpty, _milkOnly]);
      },
    );

    testWidgets(
      "Given copying a day in the earlier layout, when the copy is made, then the copy keeps its reasons",
      (tester) async {
        editor.planTools = false;
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
          _day([
            _meal('Dinner', [_rice]),
          ]),
          _day([const DietPlanMeal(title: '', foods: [])]),
        ]);
        await _tap(tester, find.text('Copy day'));
        await _tap(tester, find.text('Select empty days'));
        await _tap(tester, find.text('Copy meals'));
        expect(editor.reasons, [_milkOnly, isEmpty, _milkOnly]);
      },
    );
  });

  group('replacing and inserting meals', () {
    testWidgets(
      "Given an obsolete reason in the new meal, when reasons are shared, then it is not shared",
      (tester) async {
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_rice]),
            _meal('Dinner', [
              _paneer(reasons: {_peanut: 'Old reason.', _milk: _reason}),
            ]),
            _meal('Snack', [_paneer(preparation: _fried)]),
          ]),
        ]);
        await _menu(tester, 'plan_replace_meal');
        await _tap(tester, find.text('Day 1 · Dinner'));
        expect(editor.foods.map((food) => food.foodId).toSet(), {
          'paneer-plain',
        });
        expect(editor.reasons.last, _milkOnly);
      },
    );

    testWidgets(
      "Given a saved meal that replaces the last use or another use, when it is inserted, then it needs a new reason or is covered",
      (tester) async {
        editor.savedMeal = _meal('Saved', [_paneer()]);
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
        ]);
        await _menu(tester, 'plan_insert_saved_meal');
        expect(editor.reasons, [_milkOnly, _milkOnly]);
        await _menu(tester, 'plan_replace_meal');
        await _tap(tester, find.byKey(const Key('plan_replace_with_saved')));
        expect(editor.reasons, [_milkOnly, _milkOnly]);

        await _menu(tester, 'plan_remove_meal');
        await _menu(tester, 'plan_replace_meal');
        await _tap(tester, find.byKey(const Key('plan_replace_with_saved')));
        expect(editor.reasons, [isEmpty]);
      },
    );
  });

  group('swapping', () {
    testWidgets(
      "Given a removed food, when the user undoes the removal, then the food returns with its reason",
      (tester) async {
        editor.swap = (index: 0, food: _rice);
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
        ]);
        await _menu(tester, 'plan_exchange_swap');
        expect(editor.foods.single.foodId, 'bhat-cooked');
        expect(editor.reasons, [isEmpty]);
        await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
        expect(editor.foods.single.foodId, 'paneer-plain');
        expect(editor.reasons, [_milkOnly]);
      },
    );

    testWidgets(
      "Given a swapped-in food, when it is added, then it takes only current reasons",
      (tester) async {
        editor.swap = (
          index: 0,
          food: _paneer(reasons: {_milk: _reason, _peanut: 'Old reason.'}),
        );
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_rice]),
            _meal('Dinner', [_paneer(reasons: _milkOnly)]),
          ]),
        ]);
        await _menu(tester, 'plan_exchange_swap');
        expect(editor.reasons, [_milkOnly, _milkOnly]);
        await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
        expect(editor.reasons, [isEmpty, _milkOnly]);
      },
    );

    testWidgets(
      "Given a reason written after a swap, when the user undoes the swap, then the undo picks up the reason",
      (tester) async {
        editor.swap = (index: 0, food: _rice);
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer()]),
            _meal('Dinner', [_paneer()]),
          ]),
        ]);
        await _menu(tester, 'plan_exchange_swap');
        await _writeReason(tester);
        await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
        expect(editor.reasons, [_milkOnly, _milkOnly]);
      },
    );

    testWidgets(
      "Given a food swapped back in after its last use, when it returns, then it needs a reason",
      (tester) async {
        editor.swap = (index: 0, food: _rice);
        await editor.pump(tester, [
          _day([
            _meal('Lunch', [_paneer(reasons: _milkOnly)]),
          ]),
        ]);
        await _menu(tester, 'plan_exchange_swap');
        editor.swap = (index: 0, food: _paneer());
        await editor.pump(tester, const []);
        await _menu(tester, 'plan_exchange_swap');
        expect(editor.foods.single.foodId, 'paneer-plain');
        expect(editor.reasons, [isEmpty]);
      },
    );
  });
}
