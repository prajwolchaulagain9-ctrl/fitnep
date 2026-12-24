import 'package:dio/dio.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/exchange_list.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/nutrition/exchange_list_repository.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_home_page.dart';
import 'package:fitnep/view/nutrition/pages/exchange_list_details_page.dart';
import 'package:fitnep/view/nutrition/pages/exchange_list_form_page.dart';
import 'package:fitnep/view/nutrition/pages/exchange_lists_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../dietitian/dietitian_fakes.dart';

// US21 Phase 5: exchange-list screens. Fictional lists and foods only.

const _rice = 'Test cooked rice';
const _chiura = 'Test beaten rice';
const _peanuts = 'Test roasted peanuts';

Map<String, dynamic> _nutrition(num calories) => {
  'standard_portion_size': 100,
  'calories_kcal': calories,
  'protein_g': 2.5,
  'carbohydrates_g': 29.4,
  'fat_g': 0.17,
};

final _foods = <String, Map<String, dynamic>>{
  'bhat-cooked': {
    'food_id': 'bhat-cooked',
    'name': _rice,
    'unit': 'g',
    'nutrition': _nutrition(129),
  },
  'chiura-taichin': {
    'food_id': 'chiura-taichin',
    'name': _chiura,
    'unit': 'g',
    'nutrition': _nutrition(360),
  },
  'peanuts-roasted': {
    'food_id': 'peanuts-roasted',
    'name': _peanuts,
    'unit': 'g',
    'nutrition': _nutrition(570),
    'allergen_tags': ['peanut'],
  },
};

Map<String, dynamic> _item(String id, {num? amount, String? text}) => {
  ..._foods[id]!,
  'amount': ?amount,
  'amount_text': ?text,
};

Map<String, dynamic> _listJson(
  String id, {
  String name = 'Test cereal alternatives',
  String description = 'Dietitian-chosen cereal portions.',
  String? group = 'cereals_grains',
  String status = 'active',
  int revision = 1,
  List<Map<String, dynamic>>? items,
}) => {
  'id': id,
  'name': name,
  'description': description,
  'food_group': group,
  'status': status,
  'revision': revision,
  'items':
      items ??
      [
        _item('bhat-cooked', amount: 150),
        _item('chiura-taichin', text: '1 cup / 40 g'),
      ],
  'created_at': '2026-12-09T00:00:00.000Z',
  'updated_at': '2026-12-09T00:00:00.000Z',
  'archived_at': status == 'archived' ? '2026-12-09T01:00:00.000Z' : null,
};

typedef _Call = ({
  String method,
  String path,
  Map<String, dynamic>? query,
  Map<String, dynamic>? data,
});

AuthorizationRequestFailure _failure(String message, int status) =>
    AuthorizationRequestFailure(
      message,
      host: 'api.example.test',
      type: DioExceptionType.badResponse,
      statusCode: status,
    );

/// An in-memory stand-in for the Phase 4 exchange-list API.
class _ListsApi extends Fake implements AuthorizationRepository {
  _ListsApi({List<Map<String, dynamic>>? lists, this.activeMax = 100})
    : lists = lists ?? [];

  final List<Map<String, dynamic>> lists;
  final int activeMax;
  final calls = <_Call>[];
  Object? listFailure;
  Object? saveFailure;

  Iterable<_Call> listCalls([String? method]) => calls.where(
    (call) =>
        call.path.startsWith('exchange-lists') &&
        (method == null || call.method == method),
  );

  int _count(String status) =>
      lists.where((list) => list['status'] == status).length;

  List<Map<String, dynamic>> _resolve(List items) => [
    for (final item in items) {..._foods[(item as Map)['food_id']]!, ...item},
  ];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add((method: method, path: path, query: query, data: data));
    if (path == 'profile/me') {
      return {'account': DietitianApi.account('dietitian')};
    }
    if (path == 'dietitian/consultations') return {'consultations': const []};
    if (path == 'food-catalogue') {
      return {
        'foods': [
          for (final food in _foods.values)
            {
              'id': food['food_id'],
              'name': food['name'],
              'standard_portion_size': 100,
              'standard_portion_unit': 'g',
              'calories_kcal': (food['nutrition'] as Map)['calories_kcal'],
              'protein_g': 2.5,
              'carbohydrates_g': 29.4,
              'fat_g': 0.17,
              'allergen_tags': food['allergen_tags'] ?? <String>[],
              'is_custom': false,
            },
        ],
      };
    }
    if (!path.startsWith('exchange-lists')) return <String, dynamic>{};
    if (method == 'GET') {
      if (listFailure case final failure?) throw failure;
      final status = query?['status'] ?? 'active';
      final group = query?['food_group'];
      return {
        'lists': [
          for (final list in lists)
            if (list['status'] == status &&
                (group == null || list['food_group'] == group))
              list,
        ],
        'counts': {'active': _count('active'), 'archived': _count('archived')},
        'limits': {'active_max': activeMax, 'archived_max': 100},
      };
    }
    if (saveFailure case final failure?) throw failure;
    final segments = path.split('/');
    if (method == 'POST' && segments.length == 1) {
      final list = {
        ..._listJson('list-new'),
        'name': data!['name'],
        'description': data['description'],
        'food_group': data['food_group'],
        'items': _resolve(data['items'] as List),
      };
      lists.add(list);
      return {'list': list};
    }
    final index = lists.indexWhere((list) => list['id'] == segments[1]);
    if (index == -1) throw _failure('Exchange list not found.', 404);
    final current = lists[index];
    final next = <String, dynamic>{
      ...current,
      'revision': (current['revision'] as int) + 1,
      if (method == 'PATCH') ...{
        'name': data!['name'],
        'description': data['description'],
        'food_group': data['food_group'],
        'items': _resolve(data['items'] as List),
      },
      if (segments.last == 'archive') ...{
        'status': 'archived',
        'archived_at': '2026-12-09T03:00:00.000Z',
      },
      if (segments.last == 'restore') ...{
        'status': 'active',
        'archived_at': null,
      },
    };
    lists[index] = next;
    return {'list': next};
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => const [];
}

Future<GoRouter> _pumpRouter(
  WidgetTester tester,
  _ListsApi api, {
  String location = AppRoutes.dietitianExchangeLists,
  FitNepRole role = FitNepRole.dietitian,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  Size? size,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'dietitian-1',
          role: role,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(dietitianAccount(role)),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(location);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      150,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Adds a food through the shared picker (nutrition hidden) and the amount
/// dialog.
Future<void> _addAlternative(
  WidgetTester tester,
  String name,
  String amount,
) async {
  await _tap(tester, find.byKey(const Key('exchange_list_add_food')));
  await _tap(tester, find.text(name).last);
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Assigned amount'),
    amount,
  );
  await _tap(tester, find.text('Use amount'));
}

void _expectNoNutrition() {
  for (final text in ['kcal', 'protein', 'carbs', ' fat', 'Calories']) {
    expect(find.textContaining(text), findsNothing, reason: text);
  }
}

void main() {
  group('exchange list model', () {
    test("Given exchange list data, when it is read, then lists, alternatives, allergens, groups, and counts are read", () {
      final collection = ExchangeListCollection.fromJson({
        'lists': [
          _listJson('l1'),
          _listJson(
            'l2',
            group: null,
            items: [
              _item('peanuts-roasted', amount: 20),
              _item('bhat-cooked', amount: 100),
            ],
          ),
        ],
        'counts': {'active': 2, 'archived': 0},
        'limits': {'active_max': 100, 'archived_max': 100},
      });
      final [first, second] = collection.lists;
      expect(first.foodGroup, ExchangeFoodGroup.cerealsGrains);
      expect(first.alternatives.map((a) => a.food.portionLabel), [
        '150 g',
        '1 cup / 40 g',
      ]);
      expect(second.foodGroup, isNull);
      expect(second.alternatives.first.allergenTags, ['peanut']);
      expect(collection.activeFull, isFalse);
      expect(first.alternativesFor('bhat-cooked').map((a) => a.food.foodId), [
        'chiura-taichin',
      ]);
      expect(first.alternativesFor('peanuts-roasted'), isEmpty);
      for (final bad in [
        {..._listJson('x'), 'description': ''},
        {..._listJson('x'), 'food_group': 'sweets'},
        {..._listJson('x'), 'status': 'deleted'},
        {..._listJson('x'), 'revision': 0},
      ]) {
        expect(() => ExchangeList.fromJson(bad), throwsFormatException);
      }
    });

    test("Given an exchange list draft, when it is sent, then only list fields and food portions are sent", () {
      final list = ExchangeList.fromJson(_listJson('l1'));
      final draft = ExchangeListDraft(
        name: '  Test cereals ',
        description: ' Pick one. ',
        foods: [for (final a in list.alternatives) a.food],
      );
      expect(draft.toJson(), {
        'name': 'Test cereals',
        'description': 'Pick one.',
        'items': [
          {'food_id': 'bhat-cooked', 'amount': 150.0},
          {'food_id': 'chiura-taichin', 'amount_text': '1 cup / 40 g'},
        ],
      });
      expect(
        ExchangeListDraft(
          name: 'x',
          description: 'y',
          foodGroup: ExchangeFoodGroup.fruits,
          foods: const [],
        ).toJson()['food_group'],
        'fruits',
      );
    });

    test("Given a plan portion, when it uses plan food details, then the details are used and unit clashes are refused", () {
      final alternative = ExchangeList.fromJson(_listJson('l1'))
          .alternatives
          .first;
      expect(alternative.toPlanFood().name, _rice);
      const planFood = DietPlanFood(
        foodId: 'bhat-cooked',
        name: 'Plan rice snapshot',
        unit: 'g',
        amount: 80,
      );
      expect(
        alternative.toPlanFood(planFoods: {'bhat-cooked': planFood}).name,
        _rice,
        reason: 'the plan snapshot has no nutrition and the same unit',
      );
      const cups = DietPlanFood(
        foodId: 'bhat-cooked',
        name: _rice,
        unit: 'cup',
        amount: 1,
      );
      expect(
        () => alternative.toPlanFood(planFoods: {'bhat-cooked': cups}),
        throwsA(isA<ExchangeUnitConflict>()),
      );
    });
  });

  test("Given the exchange list repository, when it makes requests, then it uses the Phase 4 endpoints", () async {
    final api = _ListsApi(lists: [_listJson('l1')]);
    final repository = ExchangeListRepository(api);
    await repository.list(
      status: ExchangeListStatus.archived,
      foodGroup: ExchangeFoodGroup.fruits,
    );
    await repository.list();
    final list = ExchangeList.fromJson(_listJson('l1'));
    final draft = ExchangeListDraft(
      name: 'Test',
      description: 'Test description',
      foods: [for (final a in list.alternatives) a.food],
    );
    await repository.create(draft, requestId: 'request-1');
    final updated = await repository.update(list, draft);
    final archived = await repository.archive(updated);
    await repository.restore(archived);
    expect(api.calls.map((call) => '${call.method} ${call.path}'), [
      'GET exchange-lists',
      'GET exchange-lists',
      'POST exchange-lists',
      'PATCH exchange-lists/l1',
      'POST exchange-lists/l1/archive',
      'POST exchange-lists/l1/restore',
    ]);
    expect(api.calls[0].query, {'status': 'archived', 'food_group': 'fruits'});
    expect(api.calls[1].query, {'status': 'active'});
    expect(api.calls[2].data!.keys.toSet(), {
      'name',
      'description',
      'items',
      'request_id',
    });
    expect(api.calls[3].data!['revision'], 1);
    expect(api.calls[4].data, {'revision': 2});
    expect(api.calls[5].data, {'revision': 3});
  });

  testWidgets(
    "Given a dietitian has exchange lists, when the page opens, then it lists, filters, and counts the dietitian's lists",
    (tester) async {
      final api = _ListsApi(
        lists: [
          _listJson('l1'),
          _listJson(
            'l2',
            name: 'Test nut alternatives',
            group: null,
            items: [
              _item('peanuts-roasted', amount: 20),
              _item('bhat-cooked', amount: 100),
            ],
          ),
          _listJson('l3', name: 'Test old list', status: 'archived'),
        ],
      );
      // Tall enough that both cards are built by the lazy list.
      await _pumpRouter(tester, api, size: const Size(800, 1600));
      expect(find.text('Active: 2 of 100'), findsOneWidget);
      expect(find.text('Archived: 1 of 100'), findsOneWidget);
      expect(find.byKey(const Key('exchange_list_l1')), findsOneWidget);
      expect(find.byKey(const Key('exchange_list_l2')), findsOneWidget);
      expect(find.text('2 alternatives'), findsNWidgets(2));
      expect(find.text('Cereals and grains'), findsWidgets);
      _expectNoNutrition();

      await _tap(tester, find.byKey(const Key('exchange_lists_group_none')));
      expect(find.byKey(const Key('exchange_list_l1')), findsNothing);
      expect(find.byKey(const Key('exchange_list_l2')), findsOneWidget);

      await _tap(tester, find.byKey(const Key('exchange_lists_group_fruits')));
      expect(api.listCalls('GET').last.query, {
        'status': 'active',
        'food_group': 'fruits',
      });
      expect(find.text('No lists in this group'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('exchange_lists_group_all')));

      await _tap(
        tester,
        find.byKey(const Key('exchange_lists_status_archived')),
      );
      expect(find.byKey(const Key('exchange_list_l3')), findsOneWidget);
      expect(find.byKey(const Key('exchange_lists_new')), findsNothing);
    },
  );

  testWidgets(
    "Given an exchange list, when the user views it and archives or restores it, then details show without nutrition and archive and restore work",
    (tester) async {
      final api = _ListsApi(
        lists: [
          _listJson(
            'l1',
            items: [
              _item('bhat-cooked', amount: 150),
              _item('peanuts-roasted', text: '1 handful'),
            ],
          ),
        ],
      );
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('exchange_list_l1')));
      expect(find.byType(ExchangeListDetailsPage), findsOneWidget);
      expect(find.text('Dietitian-chosen cereal portions.'), findsOneWidget);
      expect(find.text(_rice), findsOneWidget);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('1 handful'), findsOneWidget);
      expect(find.text('Contains: peanut'), findsOneWidget);
      expect(find.text(exchangeListDisclaimer), findsOneWidget);
      _expectNoNutrition();

      await _tap(tester, find.byKey(const Key('exchange_list_archive')));
      expect(find.text('Archive this list?'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(api.listCalls('POST'), isEmpty);

      await _tap(tester, find.byKey(const Key('exchange_list_archive')));
      await _tap(tester, find.byKey(const Key('exchange_list_status_confirm')));
      expect(api.listCalls('POST').single.path, 'exchange-lists/l1/archive');
      expect(find.text('List archived.'), findsOneWidget);
      expect(find.byKey(const Key('exchange_list_edit')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await _tap(tester, find.byKey(const Key('exchange_list_restore')));
      await _tap(tester, find.byKey(const Key('exchange_list_status_confirm')));
      expect(api.listCalls('POST').last.path, 'exchange-lists/l1/restore');
      expect(api.listCalls('POST').last.data, {'revision': 2});
      expect(find.text('List restored.'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a valid exchange list draft, when it is created, then nutrition stays hidden",
    (tester) async {
      final api = _ListsApi();
      await _pumpRouter(tester, api);
      expect(find.text('No exchange lists yet'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('exchange_lists_new')));
      expect(find.byType(ExchangeListFormPage), findsOneWidget);
      expect(
        find.byKey(const Key('exchange_list_privacy_hint')),
        findsOneWidget,
      );

      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      expect(find.text('Add at least 2 alternatives.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('exchange_list_name')),
        '  Test cereals ',
      );
      // The picker hides nutrition here (F2).
      await _tap(tester, find.byKey(const Key('exchange_list_add_food')));
      expect(find.text('Measured in g'), findsWidgets);
      expect(find.text('Allergens: peanut'), findsOneWidget);
      _expectNoNutrition();
      await _tap(tester, find.text(_rice).last);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Assigned amount'),
        '150',
      );
      await _tap(tester, find.text('Use amount'));
      await _addAlternative(tester, _rice, '100');
      expect(find.text('This food is already in the list.'), findsOneWidget);
      await _addAlternative(tester, _chiura, '40');
      _expectNoNutrition();

      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      expect(find.text('Enter a description.'), findsOneWidget);
      expect(api.listCalls('POST'), isEmpty);
      await tester.enterText(
        find.byKey(const Key('exchange_list_description_field')),
        'Pick one portion.',
      );
      await _tap(tester, find.byKey(const Key('exchange_list_group')));
      await tester.tap(find.text('Cereals and grains').last);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('exchange_list_save')));

      final post = api.listCalls('POST').single;
      expect(post.data!.keys.toSet(), {
        'name',
        'description',
        'food_group',
        'items',
        'request_id',
      });
      expect(post.data!['name'], 'Test cereals');
      expect(post.data!['food_group'], 'cereals_grains');
      expect(post.data!['items'], [
        {'food_id': 'bhat-cooked', 'amount': 150.0},
        {'food_id': 'chiura-taichin', 'amount': 40.0},
      ]);
      expect(find.byType(ExchangeListFormPage), findsNothing);
      expect(find.text('List saved.'), findsOneWidget);
      expect(find.text('Active: 1 of 100'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a create request is retried, when the retry runs, then it reuses its request ID",
    (tester) async {
      final api = _ListsApi()
        ..saveFailure = AuthorizationRequestFailure(
          'Connection failed',
          host: 'api.example.test',
          type: DioExceptionType.connectionError,
        );
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('exchange_lists_new')));
      await tester.enterText(
        find.byKey(const Key('exchange_list_name')),
        'Test',
      );
      await tester.enterText(
        find.byKey(const Key('exchange_list_description_field')),
        'Test description',
      );
      await _addAlternative(tester, _rice, '150');
      await _addAlternative(tester, _chiura, '40');
      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      expect(find.byKey(const Key('exchange_list_form_error')), findsOneWidget);
      expect(find.byType(ExchangeListFormPage), findsOneWidget);
      api.saveFailure = null;
      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      final posts = api.listCalls('POST').toList();
      expect(posts, hasLength(2));
      expect(posts.first.data!['request_id'], posts.last.data!['request_id']);
      expect(api.lists, hasLength(1));
    },
  );

  testWidgets(
    "Given an exchange list edit, when it is sent with the revision, then backend validation errors show",
    (tester) async {
      final api = _ListsApi(lists: [_listJson('l1')]);
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('exchange_list_l1')));
      await _tap(tester, find.byKey(const Key('exchange_list_edit')));
      expect(find.text('Edit exchange list'), findsOneWidget);
      api.saveFailure = _failure(
        'Remove e-mail addresses and phone numbers from the description.',
        400,
      );
      await tester.enterText(
        find.byKey(const Key('exchange_list_description_field')),
        'Call 980-000-0000',
      );
      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      expect(
        find.text(
          'Remove e-mail addresses and phone numbers from the description.',
        ),
        findsOneWidget,
      );
      expect(find.byType(ExchangeListFormPage), findsOneWidget);

      api.saveFailure = null;
      await tester.enterText(
        find.byKey(const Key('exchange_list_description_field')),
        'Pick one, 2-3 times a week.',
      );
      await _tap(tester, find.byKey(const Key('exchange_list_save')));
      final patch = api.listCalls('PATCH').last;
      expect(patch.path, 'exchange-lists/l1');
      expect(patch.data!['revision'], 1);
      expect(patch.data!['items'], [
        {'food_id': 'bhat-cooked', 'amount': 150.0},
        {'food_id': 'chiura-taichin', 'amount_text': '1 cup / 40 g'},
      ]);
      expect(find.text('List updated.'), findsOneWidget);
      expect(find.text('Pick one, 2-3 times a week.'), findsOneWidget);
    },
  );

  testWidgets(
    "Given exchange lists fail to load, when the error shows, then Try again and a full library are shown",
    (tester) async {
      final api = _ListsApi(lists: [_listJson('l1')], activeMax: 1)
        ..listFailure = AuthorizationRequestFailure(
          'Connection failed',
          host: 'api.example.test',
          type: DioExceptionType.connectionError,
        );
      await _pumpRouter(tester, api);
      expect(find.byKey(const Key('exchange_lists_error')), findsOneWidget);
      api.listFailure = null;
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.byKey(const Key('exchange_list_l1')), findsOneWidget);
      expect(
        find.textContaining('You have the most active lists allowed'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('exchange_lists_new')), findsNothing);
    },
  );

  testWidgets(
    "Given a non-dietitian, when they try to open exchange lists, then only dietitians can open them",
    (tester) async {
      for (final role in [
        FitNepRole.staff,
        FitNepRole.admin,
        FitNepRole.client,
      ]) {
        final api = _ListsApi(lists: [_listJson('l1')]);
        await _pumpRouter(tester, api, role: role);
        expect(
          find.byType(AccessDeniedPage),
          findsOneWidget,
          reason: role.name,
        );
        expect(find.byType(ExchangeListsPage), findsNothing);
        expect(api.listCalls(), isEmpty, reason: role.name);
      }
      expect(
        permissionForRoute(AppRoutes.dietitianExchangeLists),
        'manage_exchange_lists',
      );
      for (final role in FitNepRole.values) {
        expect(
          AuthorizationService(role).hasPermission('manage_exchange_lists'),
          role == FitNepRole.dietitian,
        );
      }
    },
  );

  testWidgets(
    "Given the dietitian Home shortcut, when it is tapped, then exchange lists open",
    (tester) async {
      final api = _ListsApi();
      await _pumpRouter(tester, api, location: AppRoutes.dietitianHome);
      expect(api.listCalls(), isEmpty, reason: 'Home does not load lists');
      await _tap(
        tester,
        find.byKey(const Key('dietitian_home_exchange_lists_shortcut')),
      );
      expect(find.byType(ExchangeListsPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(DietitianHomePage), findsOneWidget);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given exchange lists in ${mode.name} mode at 320 px and 2x text, when they open, then they fit the screen",
      (tester) async {
        final api = _ListsApi(
          lists: [
            _listJson(
              'l1',
              name: 'Test very long breakfast cereal alternatives list',
              items: [
                _item('bhat-cooked', amount: 150),
                _item('peanuts-roasted', text: '1 small handful'),
              ],
            ),
          ],
        );
        await _pumpRouter(
          tester,
          api,
          mode: mode,
          textScale: 2,
          size: const Size(320, 640),
        );
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('exchange_list_l1')));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('exchange_list_edit')));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('exchange_list_save')));
        expect(tester.takeException(), isNull);
        expect(find.byType(ExchangeListDetailsPage), findsOneWidget);
      },
    );
  }
}
