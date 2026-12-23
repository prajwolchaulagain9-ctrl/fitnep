import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/authorization/published_diet_plan_cache.dart';
import 'package:fitnep/repo/authorization/published_diet_plans.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PublishedDietPlanCache cache;
  late _PlanApi api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    cache = PublishedDietPlanCache();
    api = _PlanApi();
  });

  Future<void> load() async {
    await loadPublishedDietPlans(api, 'client', cache: cache);
  }

  test("Given published plans, when the cache saves them, then only the newest published plan for its account is kept", () async {
    api.rows = [
      _plan(1, id: 'older'),
      _plan(2),
      {..._plan(3, id: 'draft'), 'status': 'draft'},
    ];
    await load();

    expect(await cache.read('client'), isNotNull);
    final reopened = PublishedDietPlanCache();
    final saved = (await reopened.read('client'))!;
    expect(saved.plan.id, 'plan');
    expect(saved.plan.version, 2);
    expect(saved.plan.publishedAt, DateTime.utc(2026, 12, 2));
    expect(saved.savedAt.isUtc, isTrue);
    final breakfast = saved.plan.catalogueDays.single.meals.single;
    expect(breakfast.title, 'Breakfast');
    expect(breakfast.note, 'Serve warm.');
    expect(breakfast.foods.single.name, 'Oats');
    expect(breakfast.foods.single.portionLabel, '60 g');
    expect(await reopened.read('another-client'), isNull);
    final storage = await const FlutterSecureStorage().readAll();
    expect(storage.values, everyElement(isNot(contains('private_revision'))));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().single, isNot(contains('private_revision')));
  });

  test(
    "Given a session rotation, when the fetched plan is saved, then the cache saves the session that fetched the plan",
    () async {
      final previousSession = 'a' * 43;
      final currentSession = 'b' * 43;
      final dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'));
      addTearDown(dio.close);
      var session = previousSession;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            request.extra['account_uid'] = 'client';
            request.headers['X-FitNEP-Session'] = session;
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'data': {
                    'plans': [_plan(session == previousSession ? 1 : 2)],
                  },
                },
              ),
            );
          },
        ),
      );
      final repository = AuthorizationRepository(dio, _Firestore());
      await loadPublishedDietPlans(repository, 'client', cache: cache);
      expect((await cache.read('client'))?.sessionId, previousSession);

      session = currentSession;
      await loadPublishedDietPlans(repository, 'client', cache: cache);
      final saved = await cache.read('client');
      expect(saved?.plan.version, 2);
      expect(saved?.sessionId, currentSession);
    },
  );

  test(
    "Given a failed or malformed refresh, when the cache updates, then the saved version is kept",
    () async {
      await load();

      api.failure = const AuthorizationRequestFailure(
        'Unavailable',
        host: 'test',
        type: DioExceptionType.badResponse,
        statusCode: 503,
      );
      await expectLater(load(), throwsA(same(api.failure)));
      expect((await cache.read('client'))?.plan.version, 1);

      api.failure = null;
      api.rows = [
        {..._plan(2), 'version': 'invalid'},
      ];
      await expectLater(load(), throwsFormatException);
      expect((await cache.read('client'))?.plan.version, 1);

      api.rows = [_plan(2)];
      await load();
      expect((await cache.read('client'))?.plan.version, 2);
    },
  );

  for (final status in [401, 403]) {
    test("Given a saved plan copy, when access is denied ($status), then the saved copy is discarded", () async {
      await load();
      expect(await cache.read('client'), isNotNull);
      api.failure = AuthorizationRequestFailure(
        'Denied',
        host: 'test',
        type: DioExceptionType.badResponse,
        statusCode: status,
      );

      await expectLater(load(), throwsA(same(api.failure)));
      expect(await cache.read('client'), isNull);
      expect(await PublishedDietPlanCache().read('client'), isNull);
    });
  }

  test(
    "Given the server returns no published plans, when the cache updates, then the saved copy is cleared",
    () async {
      await load();
      expect(await cache.read('client'), isNotNull);
      api.rows = [];

      await load();

      expect(await cache.read('client'), isNull);
      expect(await PublishedDietPlanCache().read('client'), isNull);
    },
  );

  test(
    "Given an account becomes inactive, when its plan is read outside My Plan, then the plan is cleared",
    () async {
      await load();
      expect(await cache.read('client'), isNotNull);
      final accounts = StreamController<FitNepAccount?>();
      api.accountUpdates = accounts.stream;
      final container = ProviderContainer(
        overrides: [
          authenticationStateProvider.overrideWith(
            (ref) => Stream.value(_Client()),
          ),
          authorizationRepositoryProvider.overrideWithValue(api),
          publishedDietPlanCacheProvider.overrideWithValue(cache),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await accounts.close();
      });
      final inactive = Completer<void>();
      container.listen(accountSessionProvider, (_, next) {
        if (next.value?.isActive == false && !inactive.isCompleted) {
          inactive.complete();
        }
      });
      expect(
        (await container.read(accountSessionProvider.future))?.isActive,
        isTrue,
      );

      accounts.add(_account(isActive: false));
      await inactive.future;

      expect(await cache.read('client'), isNull);
      expect(await PublishedDietPlanCache().read('client'), isNull);
    },
  );

  test("Given a cleared or newer plan copy, when a late response arrives, then it cannot restore a cleared or newer copy", () async {
    await load();
    final stale = Completer<List<Map<String, dynamic>>>();
    api.pending = stale.future;
    final inFlight = load();

    await cache.clear('client');
    stale.complete([_plan(2)]);
    await inFlight;
    expect(await PublishedDietPlanCache().read('client'), isNull);

    final olderResponse = Completer<List<Map<String, dynamic>>>();
    api.pending = olderResponse.future;
    final olderLoad = load();
    api.pending = null;
    api.rows = [_plan(3)];
    await load();
    olderResponse.complete([_plan(2)]);
    await olderLoad;
    expect((await cache.read('client'))?.plan.version, 3);
  });
}

Map<String, dynamic> _plan(int version, {String id = 'plan'}) => {
  'id': id,
  'status': 'published',
  'title': 'Meal plan',
  'version': version,
  'published_at': DateTime.utc(2026, 12, version).toIso8601String(),
  'private_revision': 'ignored',
  'days': [
    {
      'meals': [
        {
          'title': 'Breakfast',
          'note': 'Serve warm.',
          'items': [
            {'food_id': 'oats', 'name': 'Oats', 'unit': 'g', 'amount': 60},
          ],
        },
      ],
    },
  ],
};

class _PlanApi extends Fake implements AuthorizationRepository {
  List<Map<String, dynamic>> rows = [_plan(1)];
  AuthorizationRequestFailure? failure;
  Future<List<Map<String, dynamic>>>? pending;
  Stream<FitNepAccount?> accountUpdates = const Stream.empty();

  @override
  Future<FitNepAccount> current() async => _account();

  @override
  Stream<FitNepAccount?> watchAccount(String uid) => accountUpdates;

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async {
    expect(clientId, 'client');
    if (failure case final error?) throw error;
    final response = pending;
    return (rows: response == null ? rows : await response, sessionId: null);
  }
}

class _Firestore extends Fake implements FirebaseFirestore {}

FitNepAccount _account({bool isActive = true}) => FitNepAccount(
  id: 'client',
  fullName: 'Client',
  email: 'client@example.test',
  role: FitNepRole.client,
  isActive: isActive,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

class _Client extends Fake implements User {
  @override
  String get uid => 'client';
}
