import 'package:dio/dio.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/exchange_list_repository.dart';
import 'package:fitnep/repo/nutrition/food_catalogue_repository.dart';
import 'package:fitnep/repo/nutrition/meal_library_repository.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_editor.dart';
import 'package:fitnep/view/nutrition/widgets/exchange_substitution.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// US21 Phase 5: manual food swaps from exchange lists in the day-wise plan
// editor. Fictional lists, foods and plans only.

const _rice = 'Test cooked rice';
const _chiura = 'Test beaten rice';
const _peanuts = 'Test roasted peanuts';
const _milk = 'Test cow milk';

Map<String, dynamic> _nutrition(num calories) => {
  'standard_portion_size': 100,
  'calories_kcal': calories,
  'protein_g': 2.5,
  'carbohydrates_g': 29.4,
  'fat_g': 0.17,
};

Map<String, dynamic> _rice_([num amount = 150]) => {
  'food_id': 'bhat-cooked',
  'name': _rice,
  'unit': 'g',
  'amount': amount,
  'nutrition': _nutrition(129),
};

Map<String, dynamic> _chiura_({num? amount = 40, String? text}) => {
  'food_id': 'chiura-taichin',
  'name': _chiura,
  'unit': 'g',
  'amount': ?(text == null ? amount : null),
  'amount_text': ?text,
  'nutrition': _nutrition(360),
};

Map<String, dynamic> _peanuts_({String unit = 'g'}) => {
  'food_id': 'peanuts-roasted',
  'name': _peanuts,
  'unit': unit,
  'amount': 20,
  'nutrition': _nutrition(570),
  'allergen_tags': ['peanut'],
};

Map<String, dynamic> _milk_() => {
  'food_id': 'dudh-cow',
  'name': _milk,
  'unit': 'ml',
  'amount_text': '1 cup / 250 ml',
};

Map<String, dynamic> _listJson(
  String id, {
  String name = 'Test cereal alternatives',
  String status = 'active',
  List<Map<String, dynamic>>? items,
}) => {
  'id': id,
  'name': name,
  'description': 'Dietitian-chosen cereal portions.',
  'food_group': 'cereals_grains',
  'status': status,
  'revision': 1,
  'items': items ?? [_rice_(), _chiura_(), _peanuts_()],
  'created_at': '2026-12-09T00:00:00.000Z',
  'updated_at': '2026-12-09T00:00:00.000Z',
  'archived_at': null,
};

/// A fictional day-wise plan: rice (150 g) and milk at breakfast on day 1.
Map<String, dynamic> _dayWisePlan({List<Map<String, dynamic>>? items}) => {
  'title': 'Test weekly plan',
  'description': 'Test description',
  'days': [
    {
      'meals': [
        {
          'title': 'Breakfast',
          'note': 'Eat slowly',
          'items': items ?? [_rice_(), _milk_()],
        },
      ],
    },
  ],
};

typedef _Call = ({
  String method,
  String path,
  Map<String, dynamic>? query,
  Map<String, dynamic>? data,
});

class _Api extends Fake implements AuthorizationRepository {
  _Api({List<Map<String, dynamic>>? lists})
    : lists = lists ?? [_listJson('l1')];

  final List<Map<String, dynamic>> lists;
  final calls = <_Call>[];
  Object? listFailure;

  Iterable<_Call> listCalls() =>
      calls.where((call) => call.path.startsWith('exchange-lists'));

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add((method: method, path: path, query: query, data: data));
    if (path == 'food-catalogue') return {'foods': const []};
    if (path.startsWith('meal-library')) {
      return {
        'meals': const [],
        'counts': {'active': 0, 'archived': 0},
        'limits': {'active_max': 200, 'archived_max': 200},
      };
    }
    // The swap must only ever read lists.
    expect(method, 'GET', reason: 'exchange lists are never written');
    expect(path, 'exchange-lists');
    if (listFailure case final failure?) throw failure;
    final status = query?['status'] ?? 'active';
    final matching = [
      for (final list in lists)
        if (list['status'] == status) list,
    ];
    return {
      'lists': matching,
      'counts': {'active': matching.length, 'archived': 0},
      'limits': {'active_max': 100, 'archived_max': 100},
    };
  }
}

Future<List<Map<String, dynamic>>> _openEditor(
  WidgetTester tester,
  _Api api, {
  Map<String, dynamic>? plan,
  FitNepRole role = FitNepRole.dietitian,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size size = const Size(800, 1000),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final saved = <Map<String, dynamic>>[];
  // Start from a fresh tree, so an editor opened earlier is gone.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: 'user-1',
            role: role,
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
        exchangeListRepositoryProvider.overrideWithValue(
          ExchangeListRepository(api),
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

/// Opens the swap, picks the plan food at [index] and the alternative
/// [foodId] from list [listId], and stops at the portion dialog.
Future<void> _chooseAlternative(
  WidgetTester tester, {
  int index = 0,
  String listId = 'l1',
  String foodId = 'chiura-taichin',
}) async {
  await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
  expect(find.byType(ExchangeSwapDialog), findsOneWidget);
  await _tap(tester, find.byKey(Key('plan_exchange_food_$index')));
  await _tap(
    tester,
    find.byKey(Key('plan_exchange_alternative_${listId}_$foodId')),
  );
}

List<Map<String, dynamic>> _items(Map<String, dynamic> submission) {
  final day = (submission['days'] as List).first as Map;
  final meal = (day['meals'] as List).first as Map;
  return [
    for (final item in meal['items'] as List)
      Map<String, dynamic>.from(item as Map),
  ];
}

void _expectNoEquivalenceOrNutrition(WidgetTester tester) {
  final dialog = find.byType(Dialog).last;
  for (final text in ['kcal', 'protein', 'carbs', 'Calories', 'equivalent ']) {
    expect(
      find.descendant(of: dialog, matching: find.textContaining(text)),
      findsNothing,
      reason: text,
    );
  }
}

void main() {
  testWidgets(
    "Given a food to swap, when the user reviews and chooses an alternative, then the food is swapped",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());

      await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
      expect(find.text('Swap a food'), findsOneWidget);
      expect(find.text('In 1 list'), findsOneWidget);
      expect(find.text('Not in any exchange list'), findsOneWidget);
      _expectNoEquivalenceOrNutrition(tester);
      expect(api.listCalls().single.query, {'status': 'active'});

      // Milk is in no list and cannot be chosen.
      await _tap(tester, find.byKey(const Key('plan_exchange_food_1')));
      expect(find.text('Swap a food'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('plan_exchange_food_0')));
      expect(find.text('Choose an alternative'), findsOneWidget);
      // Only other foods from the list: never the food being replaced.
      expect(
        find.byKey(const Key('plan_exchange_alternative_l1_bhat-cooked')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('plan_exchange_alternative_l1_chiura-taichin')),
        findsOneWidget,
      );
      expect(find.text('Contains: peanut'), findsOneWidget);
      _expectNoEquivalenceOrNutrition(tester);

      await _tap(
        tester,
        find.byKey(const Key('plan_exchange_alternative_l1_chiura-taichin')),
      );
      // The list portion is pre-filled and can be changed.
      final amount = find.widgetWithText(TextFormField, 'Assigned amount');
      expect(tester.widget<TextFormField>(amount).controller!.text, '40');
      await tester.enterText(amount, '45');
      await _tap(tester, find.text('Use amount'));

      expect(find.byKey(const Key('plan_exchange_review')), findsOneWidget);
      expect(find.text('Replace: $_rice · 150 g'), findsOneWidget);
      expect(find.text('With: $_chiura · 45 g'), findsOneWidget);
      expect(find.text('From: Test cereal alternatives'), findsOneWidget);
      expect(find.text('In: Breakfast, day 1'), findsOneWidget);
      expect(
        find.byKey(const Key('plan_exchange_already_in_meal')),
        findsNothing,
      );

      await _tap(tester, find.byKey(const Key('plan_exchange_confirm')));
      expect(
        find.text('Replaced $_rice with $_chiura in Breakfast, day 1.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('plan_exchange_undo')), findsOneWidget);

      await _tap(tester, find.text('Save plan'));
      // Same position; the milk is untouched.
      expect(_items(saved.single), [
        {'food_id': 'chiura-taichin', 'amount': 45.0},
        {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
      ]);
      expect(api.listCalls().every((call) => call.method == 'GET'), isTrue);
    },
  );

  testWidgets(
    "Given the swap flow, when the user cancels at any step, then nothing changes",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());

      // Step 1: close the food chooser.
      await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
      await _tap(tester, find.text('Cancel').last);
      // Step 2: back out of the alternatives, then cancel.
      await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
      await _tap(tester, find.byKey(const Key('plan_exchange_food_0')));
      await _tap(tester, find.byKey(const Key('plan_exchange_back')));
      expect(find.text('Swap a food'), findsOneWidget);
      await _tap(tester, find.text('Cancel').last);
      // Step 3: cancel the portion.
      await _chooseAlternative(tester);
      await _tap(tester, find.text('Cancel').last);
      // Step 4: cancel the review.
      await _chooseAlternative(tester);
      await _tap(tester, find.text('Use amount'));
      await _tap(tester, find.text('Cancel').last);

      expect(find.byKey(const Key('plan_exchange_undo')), findsNothing);
      expect(find.textContaining('Replaced'), findsNothing);
      await _tap(tester, find.text('Save plan'));
      expect(_items(saved.single), [
        {'food_id': 'bhat-cooked', 'amount': 150.0},
        {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
      ]);
    },
  );

  testWidgets(
    "Given a completed swap, when the user taps Undo, then the original food and portion are restored exactly",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(
        tester,
        api,
        plan: _dayWisePlan(items: [_rice_(137.5), _milk_()]),
      );
      await _chooseAlternative(tester, foodId: 'peanuts-roasted');
      await _tap(tester, find.text('Use amount'));
      expect(find.text('Contains: peanut'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('plan_exchange_confirm')));
      await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
      expect(find.text('Swap undone. $_rice is back.'), findsOneWidget);
      expect(find.byKey(const Key('plan_exchange_undo')), findsNothing);

      await _tap(tester, find.text('Save plan'));
      expect(_items(saved.single), [
        {'food_id': 'bhat-cooked', 'amount': 137.5},
        {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
      ]);
    },
  );

  testWidgets(
    "Given a completed swap, when the plan changes next, then Undo ends",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(tester, api, plan: _dayWisePlan());
      await _chooseAlternative(tester);
      await _tap(tester, find.text('Use amount'));
      await _tap(tester, find.byKey(const Key('plan_exchange_confirm')));
      expect(find.byKey(const Key('plan_exchange_undo')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Eat slowly'),
        'Eat slowly, sit down',
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('plan_exchange_undo')));
      expect(
        find.text('The plan changed after the swap, so it cannot be undone.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('plan_exchange_undo')), findsNothing);
      await _tap(tester, find.text('Save plan'));
      expect(_items(saved.single).first, {
        'food_id': 'chiura-taichin',
        'amount': 40.0,
      });
    },
  );

  testWidgets(
    "Given a text portion or a food already in the meal, when a swap runs, then the text portion is kept and the duplicate food is flagged",
    (tester) async {
      final api = _Api(
        lists: [
          _listJson(
            'l1',
            items: [
              _rice_(),
              _chiura_(text: '1 cup / 40 g'),
            ],
          ),
        ],
      );
      final saved = await _openEditor(
        tester,
        api,
        plan: _dayWisePlan(items: [_rice_(), _chiura_(amount: 20)]),
      );
      await _chooseAlternative(tester);
      expect(find.text('1 cup / 40 g'), findsOneWidget);
      await _tap(tester, find.text('Use amount'));
      expect(
        find.byKey(const Key('plan_exchange_already_in_meal')),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const Key('plan_exchange_confirm')));
      await _tap(tester, find.text('Save plan'));
      expect(_items(saved.single).first, {
        'food_id': 'chiura-taichin',
        'amount_text': '1 cup / 40 g',
      });
    },
  );

  testWidgets(
    "Given a food measured in another unit in the plan, when a swap runs, then the swap is refused",
    (tester) async {
      final api = _Api();
      final saved = await _openEditor(
        tester,
        api,
        plan: {
          'title': 'Test weekly plan',
          'description': 'Test description',
          'days': [
            {
              'meals': [
                {
                  'title': 'Breakfast',
                  'items': [_rice_()],
                },
                {
                  'title': 'Snack',
                  'items': [_peanuts_(unit: 'piece')],
                },
              ],
            },
          ],
        },
      );
      await _chooseAlternative(tester, foodId: 'peanuts-roasted');
      expect(find.byKey(const Key('plan_exchange_conflict')), findsOneWidget);
      await _tap(tester, find.text('OK'));
      expect(find.byKey(const Key('plan_exchange_review')), findsNothing);
      await _tap(tester, find.text('Save plan'));
      expect(_items(saved.single), [
        {'food_id': 'bhat-cooked', 'amount': 150.0},
      ]);
    },
  );

  testWidgets(
    "Given archived exchange lists, when alternatives show, then archived lists are not offered",
    (tester) async {
      final api = _Api(lists: [_listJson('l1', status: 'archived')]);
      await _openEditor(tester, api, plan: _dayWisePlan());
      await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
      expect(find.text('Not in any exchange list'), findsNWidgets(2));
      await _tap(tester, find.byKey(const Key('plan_exchange_food_0')));
      expect(find.text('Choose an alternative'), findsNothing);
    },
  );

  testWidgets(
    "Given the exchange list list fails to load, when the error shows, then Try again is offered",
    (tester) async {
      final api = _Api()
        ..listFailure = AuthorizationRequestFailure(
          'Connection failed',
          host: 'api.example.test',
          type: DioExceptionType.connectionError,
        );
      await _openEditor(tester, api, plan: _dayWisePlan());
      await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
      expect(find.byKey(const Key('plan_exchange_error')), findsOneWidget);
      api.listFailure = null;
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.byKey(const Key('plan_exchange_food_0')), findsOneWidget);
    },
  );

  testWidgets(
    "Given a legacy flat plan or another role, when the plan opens, then no swap action is offered",
    (tester) async {
      final api = _Api();
      await _openEditor(
        tester,
        api,
        plan: {
          'title': 'Test legacy plan',
          'description': 'Test description',
          'food_items': [_rice_()],
        },
      );
      expect(find.byKey(const Key('plan_exchange_swap')), findsNothing);

      for (final role in [FitNepRole.staff, FitNepRole.admin]) {
        await _openEditor(tester, api, plan: _dayWisePlan(), role: role);
        expect(
          find.byKey(const Key('plan_exchange_swap')),
          findsNothing,
          reason: role.name,
        );
      }
      expect(api.listCalls(), isEmpty);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the exchange swap flow in ${mode.name} mode at 320 px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        final api = _Api();
        await _openEditor(
          tester,
          api,
          plan: _dayWisePlan(),
          mode: mode,
          textScale: 2,
          size: const Size(320, 640),
        );
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('plan_exchange_swap')));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('plan_exchange_food_0')));
        expect(tester.takeException(), isNull);
        await _tap(
          tester,
          find.byKey(const Key('plan_exchange_alternative_l1_peanuts-roasted')),
        );
        await _tap(tester, find.text('Use amount'));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('plan_exchange_confirm')));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('plan_exchange_undo')), findsOneWidget);
      },
    );
  }
}
