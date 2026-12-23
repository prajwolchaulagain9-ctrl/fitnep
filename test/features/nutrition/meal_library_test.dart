import 'package:dio/dio.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/library_meal.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/repo/nutrition/meal_library_repository.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_home_page.dart';
import 'package:fitnep/view/nutrition/pages/library_meal_details_page.dart';
import 'package:fitnep/view/nutrition/pages/library_meal_form_page.dart';
import 'package:fitnep/view/nutrition/pages/meal_library_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../dietitian/dietitian_fakes.dart';

// Fictional meals and foods only.

const _chiura = 'Chiura (Taichin beaten rice)';

Map<String, dynamic> _chiuraItem([num amount = 100]) => {
  'food_id': 'chiura-taichin',
  'name': _chiura,
  'unit': 'g',
  'amount': amount,
  'nutrition': <String, dynamic>{
    'standard_portion_size': 100,
    'calories_kcal': 360,
    'protein_g': 7.68,
    'carbohydrates_g': 77.9,
    'fat_g': 1.94,
  },
};

Map<String, dynamic> _mealJson(
  String id, {
  String title = 'Test oats breakfast',
  String type = 'breakfast',
  String status = 'active',
  int revision = 1,
  String? note = 'Soak overnight',
}) => {
  'id': id,
  'title': title,
  'note': note,
  'meal_type': type,
  'status': status,
  'revision': revision,
  'items': [
    _chiuraItem(),
    {
      'food_id': 'dudh-cow',
      'name': 'Cow milk',
      'unit': 'ml',
      'amount_text': '1 cup / 250 ml',
    },
  ],
  'created_at': '2026-12-08T00:00:00.000Z',
  'updated_at': '2026-12-08T00:00:00.000Z',
  'archived_at': status == 'archived' ? '2026-12-08T01:00:00.000Z' : null,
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

/// An in-memory stand-in for the Phase 1 meal library API.
class _LibraryApi extends Fake implements AuthorizationRepository {
  _LibraryApi({List<Map<String, dynamic>>? meals, this.activeMax = 200})
    : meals = meals ?? [];

  final List<Map<String, dynamic>> meals;
  final int activeMax;
  final calls = <_Call>[];
  Object? listFailure;
  Object? saveFailure;

  Iterable<_Call> libraryCalls([String? method]) => calls.where(
    (call) =>
        call.path.startsWith('meal-library') &&
        (method == null || call.method == method),
  );

  int _count(String status) =>
      meals.where((meal) => meal['status'] == status).length;

  Map<String, dynamic> _resolve(Map<String, dynamic> selection) =>
      selection['food_id'] == 'chiura-taichin'
      ? {..._chiuraItem(), ...selection}
      : {'name': 'Cow milk', 'unit': 'ml', ...selection};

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
          {
            'id': 'chiura-taichin',
            'name': _chiura,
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
    if (!path.startsWith('meal-library')) return <String, dynamic>{};
    if (method == 'GET') {
      if (listFailure case final failure?) throw failure;
      final status = query?['status'] ?? 'active';
      final type = query?['meal_type'];
      return {
        'meals': [
          for (final meal in meals)
            if (meal['status'] == status &&
                (type == null || meal['meal_type'] == type))
              meal,
        ],
        'counts': {'active': _count('active'), 'archived': _count('archived')},
        'limits': {'active_max': activeMax, 'archived_max': 200},
      };
    }
    if (saveFailure case final failure?) throw failure;
    final segments = path.split('/');
    if (method == 'POST' && segments.length == 1) {
      final meal = {
        'id': 'meal-new',
        'title': data!['title'],
        'note': data['note'],
        'meal_type': data['meal_type'],
        'status': 'active',
        'revision': 1,
        'items': [
          for (final item in data['items'] as List)
            _resolve(Map<String, dynamic>.from(item as Map)),
        ],
        'created_at': '2026-12-08T02:00:00.000Z',
        'updated_at': '2026-12-08T02:00:00.000Z',
        'archived_at': null,
      };
      meals.add(meal);
      return {'meal': meal};
    }
    final index = meals.indexWhere((meal) => meal['id'] == segments[1]);
    if (index == -1) throw _failure('Saved meal not found.', 404);
    final current = meals[index];
    final next = <String, dynamic>{
      ...current,
      'revision': (current['revision'] as int) + 1,
      if (method == 'PATCH') ...{
        'title': data!['title'],
        'note': data['note'],
        'meal_type': data['meal_type'],
        'items': [
          for (final item in data['items'] as List)
            _resolve(Map<String, dynamic>.from(item as Map)),
        ],
      },
      if (segments.last == 'archive') ...{
        'status': 'archived',
        'archived_at': '2026-12-08T03:00:00.000Z',
      },
      if (segments.last == 'restore') ...{
        'status': 'active',
        'archived_at': null,
      },
    };
    meals[index] = next;
    return {'meal': next};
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
  _LibraryApi api, {
  String location = AppRoutes.dietitianMealLibrary,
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
  // A focused text field keeps itself on screen; release it first.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  if (finder.evaluate().isEmpty) {
    // Lists build lazily; scroll the page until the target exists.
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

void main() {
  group('library meal model', () {
    test("Given meal library data with numeric and text quantities, when it is read, then quantities and counts are read", () {
      final list = LibraryMealList.fromJson({
        'meals': [
          _mealJson('m1', note: '  '),
          _mealJson('m2', type: 'early_morning'),
        ],
        'counts': {'active': 2, 'archived': 0},
        'limits': {'active_max': 200, 'archived_max': 200},
      });
      final meal = list.meals.first;
      expect(meal.note, isNull);
      expect(meal.mealType, LibraryMealType.breakfast);
      expect(meal.foods.map((food) => food.portionLabel), [
        '100 g',
        '1 cup / 250 ml',
      ]);
      expect(list.meals.last.mealType, LibraryMealType.earlyMorning);
      expect(list.activeFull, isFalse);
      expect(
        LibraryMealList.fromJson({
          'meals': const [],
          'counts': {'active': 200, 'archived': 0},
          'limits': {'active_max': 200, 'archived_max': 200},
        }).activeFull,
        isTrue,
      );
    });

    test("Given malformed meals, when the library reads them, then they are rejected", () {
      for (final broken in [
        {..._mealJson('m1'), 'meal_type': 'brunch'},
        {..._mealJson('m1'), 'status': 'deleted'},
        {..._mealJson('m1'), 'revision': 0},
        {..._mealJson('m1'), 'title': ' '},
        {..._mealJson('m1'), 'note': 5},
        {..._mealJson('m1'), 'items': 'oats'},
      ]) {
        expect(() => LibraryMeal.fromJson(broken), throwsFormatException);
      }
    });

    test(
      "Given a meal draft, when it is sent, then only meal content is sent",
      () {
        final meal = LibraryMeal.fromJson(_mealJson('m1'));
        final json = LibraryMealDraft(
          title: '  Test lunch ',
          note: '   ',
          mealType: LibraryMealType.lunch,
          foods: meal.foods,
        ).toJson();
        expect(json, {
          'title': 'Test lunch',
          'meal_type': 'lunch',
          'items': [
            {'food_id': 'chiura-taichin', 'amount': 100.0},
            {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
          ],
        });
        expect(
          LibraryMealDraft(
            title: 'Test',
            note: ' Eat slowly ',
            mealType: LibraryMealType.other,
            foods: const <DietPlanFood>[],
          ).toJson()['note'],
          'Eat slowly',
        );
      },
    );
  });

  group('meal library repository', () {
    test("Given meal library requests, when they run, then they use the Phase 1 endpoints with revisions and request IDs", () async {
      final api = _LibraryApi(meals: [_mealJson('m1')]);
      final repository = MealLibraryRepository(api);
      await repository.list(
        status: LibraryMealStatus.archived,
        mealType: LibraryMealType.snack,
      );
      await repository.list();
      final meal = LibraryMeal.fromJson(_mealJson('m1'));
      final draft = LibraryMealDraft(
        title: 'Test',
        mealType: LibraryMealType.other,
        foods: meal.foods,
      );
      await repository.create(draft, requestId: 'request-1');
      final updated = await repository.update(meal, draft);
      final archived = await repository.archive(updated);
      await repository.restore(archived);
      // Records compare maps by identity, so compare their printed form.
      expect(
        api.calls.map((call) => '${(call.method, call.path, call.query)}'),
        orderedEquals(
          [
            (
              'GET',
              'meal-library',
              <String, dynamic>{'status': 'archived', 'meal_type': 'snack'},
            ),
            ('GET', 'meal-library', <String, dynamic>{'status': 'active'}),
            ('POST', 'meal-library', null),
            ('PATCH', 'meal-library/m1', null),
            ('POST', 'meal-library/m1/archive', null),
            ('POST', 'meal-library/m1/restore', null),
          ].map((call) => '$call'),
        ),
      );
      expect(api.calls[2].data!['request_id'], 'request-1');
      expect(api.calls[3].data!['revision'], 1);
      expect(api.calls[4].data, {'revision': 2});
      expect(api.calls[5].data, {'revision': 3});
      for (final call in api.calls.where((call) => call.data != null)) {
        expect(call.data!.keys, isNot(contains('client_id')));
      }
    });
  });

  testWidgets(
    "Given the meal library, when it loads, then it lists active meals with counts and filters by type and status",
    (tester) async {
      final api = _LibraryApi(
        meals: [
          _mealJson('m1'),
          _mealJson(
            'm2',
            title: 'Test archived dinner',
            type: 'dinner',
            status: 'archived',
          ),
        ],
      );
      await _pumpRouter(tester, api);

      expect(find.byType(MealLibraryPage), findsOneWidget);
      expect(find.text('Meal library'), findsOneWidget);
      expect(find.text('Active: 1 of 200'), findsOneWidget);
      expect(find.text('Archived: 1 of 200'), findsOneWidget);
      expect(find.text('Test oats breakfast'), findsOneWidget);
      expect(find.text('Test archived dinner'), findsNothing);
      expect(find.text('2 foods · 360 kcal'), findsOneWidget);
      expect(find.byKey(const Key('meal_library_new')), findsOneWidget);

      await _tap(tester, find.byKey(const Key('meal_library_type_lunch')));
      expect(api.libraryCalls('GET').last.query, {
        'status': 'active',
        'meal_type': 'lunch',
      });
      expect(find.byKey(const Key('meal_library_empty')), findsOneWidget);
      expect(
        find.text('No meals of this type. Choose another meal type.'),
        findsOne,
      );

      await _tap(tester, find.byKey(const Key('meal_library_type_all')));
      await _tap(tester, find.byKey(const Key('meal_library_status_archived')));
      expect(api.libraryCalls('GET').last.query, {'status': 'archived'});
      expect(find.text('Test archived dinner'), findsOneWidget);
      expect(find.text('Archived'), findsWidgets);
      expect(find.byKey(const Key('meal_library_new')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a meal library meal, when it is viewed, archived, or restored, then foods, quantities, units, and notes show and archive and restore ask for confirmation",
    (tester) async {
      final api = _LibraryApi(meals: [_mealJson('m1')]);
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('library_meal_m1')));

      expect(find.byType(LibraryMealDetailsPage), findsOneWidget);
      expect(find.text('Soak overnight'), findsOneWidget);
      expect(find.text(_chiura), findsOneWidget);
      expect(find.text('100 g'), findsOneWidget);
      expect(find.text('Cow milk'), findsOneWidget);
      expect(find.text('1 cup / 250 ml'), findsOneWidget);
      expect(find.text('Breakfast'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('library_meal_archive')));
      expect(find.text('Archive this meal?'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(api.libraryCalls('POST'), isEmpty);

      await _tap(tester, find.byKey(const Key('library_meal_archive')));
      await _tap(tester, find.byKey(const Key('library_meal_status_confirm')));
      expect(api.libraryCalls('POST').single.path, 'meal-library/m1/archive');
      expect(api.libraryCalls('POST').single.data, {'revision': 1});
      expect(find.text('Meal archived.'), findsOneWidget);
      // Let the confirmation SnackBar close so it does not cover the buttons.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_meal_edit')), findsNothing);

      await _tap(tester, find.byKey(const Key('library_meal_restore')));
      expect(find.text('Restore this meal?'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('library_meal_status_confirm')));
      expect(api.libraryCalls('POST').last.path, 'meal-library/m1/restore');
      expect(api.libraryCalls('POST').last.data, {'revision': 2});
      expect(find.byKey(const Key('library_meal_archive')), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Active: 1 of 200'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a valid meal draft, when it is created, then only meal content is sent after validation",
    (tester) async {
      final api = _LibraryApi();
      await _pumpRouter(tester, api);
      expect(find.text('No saved meals yet'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('meal_library_new')));
      expect(find.byType(LibraryMealFormPage), findsOneWidget);
      expect(
        find.byKey(const Key('library_meal_privacy_hint')),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const Key('library_meal_save')));
      expect(find.text('Add at least one food to the meal.'), findsOneWidget);
      expect(api.libraryCalls('POST'), isEmpty);

      await tester.enterText(
        find.byKey(const Key('library_meal_title')),
        '  Test chiura snack ',
      );
      await _tap(tester, find.byKey(const Key('library_meal_type')));
      await tester.tap(find.text('Snack').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('library_meal_note')),
        'Serve with tea',
      );

      await _tap(tester, find.byKey(const Key('library_meal_add_food')));
      await _tap(tester, find.text(_chiura));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Assigned amount'),
        '60',
      );
      await _tap(tester, find.text('Use amount'));
      expect(find.text('60 g'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('library_meal_save')));
      final post = api.libraryCalls('POST').single;
      expect(post.path, 'meal-library');
      expect(post.data!.keys.toSet(), {
        'title',
        'note',
        'meal_type',
        'items',
        'request_id',
      });
      expect(post.data!['title'], 'Test chiura snack');
      expect(post.data!['note'], 'Serve with tea');
      expect(post.data!['meal_type'], 'snack');
      expect(post.data!['items'], [
        {'food_id': 'chiura-taichin', 'amount': 60.0},
      ]);
      expect(post.data!['request_id'], isA<String>());
      expect(find.byType(LibraryMealFormPage), findsNothing);
      expect(find.text('Meal saved.'), findsOneWidget);
      expect(find.text('Test chiura snack'), findsOneWidget);
      expect(find.text('Active: 1 of 200'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a meal without a name, when it is saved, then a meal name is required",
    (tester) async {
      final api = _LibraryApi(meals: [_mealJson('m1')]);
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('library_meal_m1')));
      await _tap(tester, find.byKey(const Key('library_meal_edit')));
      await tester.enterText(
        find.byKey(const Key('library_meal_title')),
        '   ',
      );
      await _tap(tester, find.byKey(const Key('library_meal_save')));
      expect(find.text('Enter a meal name.'), findsOneWidget);
      expect(api.libraryCalls('PATCH'), isEmpty);
    },
  );

  testWidgets(
    "Given a meal edit with the current revision, when it is saved, then backend validation errors show",
    (tester) async {
      final api = _LibraryApi(meals: [_mealJson('m1')]);
      await _pumpRouter(tester, api);
      await _tap(tester, find.byKey(const Key('library_meal_m1')));
      await _tap(tester, find.byKey(const Key('library_meal_edit')));
      expect(find.text('Edit saved meal'), findsOneWidget);

      api.saveFailure = _failure(
        'Remove e-mail addresses and phone numbers from the meal note.',
        400,
      );
      await tester.enterText(
        find.byKey(const Key('library_meal_note')),
        'Call 980-000-0000',
      );
      await _tap(tester, find.byKey(const Key('library_meal_save')));
      expect(
        find.text(
          'Remove e-mail addresses and phone numbers from the meal note.',
        ),
        findsOneWidget,
      );
      expect(find.byType(LibraryMealFormPage), findsOneWidget);

      api.saveFailure = null;
      await tester.enterText(
        find.byKey(const Key('library_meal_note')),
        'Soak for 6-8 hours',
      );
      await tester.enterText(
        find.byKey(const Key('library_meal_title')),
        'Test oats bowl',
      );
      await _tap(tester, find.byKey(const Key('library_meal_save')));
      final patch = api.libraryCalls('PATCH').last;
      expect(patch.path, 'meal-library/m1');
      expect(patch.data!['revision'], 1);
      expect(patch.data!['items'], [
        {'food_id': 'chiura-taichin', 'amount': 100.0},
        {'food_id': 'dudh-cow', 'amount_text': '1 cup / 250 ml'},
      ]);
      expect(find.text('Meal updated.'), findsOneWidget);
      expect(find.text('Test oats bowl'), findsOneWidget);
      expect(find.text('Soak for 6-8 hours'), findsOneWidget);
    },
  );

  testWidgets(
    "Given permission or network errors, when the library loads, then the errors show with Try again",
    (tester) async {
      final api = _LibraryApi(meals: [_mealJson('m1')])
        ..listFailure = _failure(
          'You do not have permission to access this feature.',
          403,
        );
      await _pumpRouter(tester, api);
      expect(find.text('Meal library unavailable'), findsOneWidget);
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('meal_library_new')), findsNothing);

      api.listFailure = AuthorizationRequestFailure(
        'FitNEP could not reach the server.',
        host: 'api.example.test',
        type: DioExceptionType.connectionError,
      );
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.text('Meal library unavailable'), findsOneWidget);

      api.listFailure = null;
      await _tap(tester, find.byKey(const Key('fit_error_retry')));
      expect(find.text('Test oats breakfast'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a full meal library, when the page shows, then New meal is hidden",
    (tester) async {
      await _pumpRouter(
        tester,
        _LibraryApi(meals: [_mealJson('m1')], activeMax: 1),
      );
      expect(find.text('Active: 1 of 1'), findsOneWidget);
      expect(
        find.text(
          'Your library is full. Archive a meal before adding another.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('meal_library_new')), findsNothing);
    },
  );

  testWidgets(
    "Given a non-dietitian, when they try to open the meal library, then only dietitians can open it",
    (tester) async {
      for (final role in [
        FitNepRole.staff,
        FitNepRole.admin,
        FitNepRole.client,
      ]) {
        final api = _LibraryApi(meals: [_mealJson('m1')]);
        await _pumpRouter(tester, api, role: role);
        expect(
          find.byType(AccessDeniedPage),
          findsOneWidget,
          reason: role.name,
        );
        expect(find.byType(MealLibraryPage), findsNothing);
        expect(api.libraryCalls(), isEmpty, reason: role.name);
      }
      expect(
        permissionForRoute(AppRoutes.dietitianMealLibrary),
        'manage_meal_library',
      );
      for (final role in FitNepRole.values) {
        expect(
          AuthorizationService(role).hasPermission('manage_meal_library'),
          role == FitNepRole.dietitian,
        );
      }
    },
  );

  testWidgets(
    "Given the dietitian Home shortcut, when it is tapped, then the library opens and can be returned from",
    (tester) async {
      final api = _LibraryApi();
      await _pumpRouter(tester, api, location: AppRoutes.dietitianHome);
      expect(
        api.libraryCalls(),
        isEmpty,
        reason: 'Home does not load the library',
      );
      await _tap(
        tester,
        find.byKey(const Key('dietitian_home_meal_library_shortcut')),
      );
      expect(find.byType(MealLibraryPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(DietitianHomePage), findsOneWidget);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the meal library in ${mode.name} mode at 320 px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        final api = _LibraryApi(
          meals: [
            _mealJson(
              'm1',
              title: 'Test very long early morning lemon water and seeds',
              type: 'early_morning',
              note: 'Drink slowly before breakfast; add seeds after soaking',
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
        await _tap(tester, find.byKey(const Key('library_meal_m1')));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('library_meal_edit')));
        expect(tester.takeException(), isNull);
        await _tap(tester, find.byKey(const Key('library_meal_save')));
        expect(tester.takeException(), isNull);
        expect(find.byType(LibraryMealDetailsPage), findsOneWidget);
      },
    );
  }
}
