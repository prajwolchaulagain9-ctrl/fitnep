import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/account/models/role_permissions.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/nutrition/data/published_diet_plan_cache.dart';
import 'package:fitnep/nutrition/data/published_diet_plans.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/account/providers/account_session.dart';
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

  // The offline copy is health information, so it must not outlive the
  // account's access, whichever page is open.
  test("Given an account becomes inactive, when its plan is read outside My Plan, then the plan is cleared", () async {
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
