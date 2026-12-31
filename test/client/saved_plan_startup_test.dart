import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/account/models/role_permissions.dart';
import 'package:fitnep/client/models/client_meals.dart';
import 'package:fitnep/client/models/meal_photo.dart';
import 'package:fitnep/onboarding/client_onboarding_status.dart';
import 'package:fitnep/authentication/data/hosted_session_service.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/nutrition/data/published_diet_plan_cache.dart';
import 'package:fitnep/client/data/meal_photo_picker.dart';
import 'package:fitnep/client/data/meal_photo_repository.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/app.dart';
import 'package:fitnep/client/widgets/client_dashboard_cards.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/authentication/providers/hosted_session_ready.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/shared/data/connection_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/empty_notifications.dart';
import '../support/memory_session_preference_store.dart';
import '../support/weight_sources.dart';

void main() {
  // Clients need their plan without a connection too. Logging is hidden because
  // it could not be saved.
  testWidgets(
    "Given a saved plan and no network, when the client opens the Meals shortcut, then the saved plan can be browsed offline",
    (tester) async {
      final setup = await _prepare(tester, seedSaved: false);
      final plan = _plan(1, 'Original plan');
      plan['published_at'] = DateTime.now().toUtc().toIso8601String();
      (plan['days'] as List).add({
        'meals': [
          {
            'title': 'Lunch',
            'items': [
              {'food_id': 'rice', 'name': 'Rice', 'unit': 'g', 'amount': 120},
            ],
          },
        ],
      });
      final cache = PublishedDietPlanCache();
      await cache.finishLoad(
        'client',
        cache.beginLoad(),
        plan,
        sessionId: _sessionId,
      );
      final fixture = await _open(tester, setup: setup);

      final shortcut = find.descendant(
        of: find.byType(ClientMealsShortcut),
        matching: find.text('Meals'),
      );
      await tester.ensureVisible(shortcut);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(find.text('Plan Day 1'), findsOneWidget);
      expect(find.text('Oats · 80 g'), findsOneWidget);
      expect(find.text('Log Meal'), findsNothing);

      final next = find.byTooltip('Next day');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Plan Day 2'), findsOneWidget);
      expect(find.text('Rice · 120 g'), findsOneWidget);
      expect(find.text('Oats · 80 g'), findsNothing);
      expect(find.text('Add meal photo'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.container.dispose();
    },
  );
}

final _sessionId = 'a' * 43;

typedef _Setup = ({_Auth auth, _PlansApi api, _Store store});

Future<_Setup> _prepare(
  WidgetTester tester, {
  String? variant,
  bool seedSaved = true,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
  if (seedSaved) {
    final cache = PublishedDietPlanCache();
    await cache.finishLoad(
      'client',
      cache.beginLoad(),
      _plan(1, 'Original plan'),
      sessionId: _sessionId,
    );
  }
  final now = DateTime.now().toUtc();
  final authTime = now.subtract(const Duration(minutes: 3));
  final auth = _Auth(
    _Client(
      uid: variant == 'different account' ? 'someone-else' : 'client',
      authTime: variant == 'different login' ? now : authTime,
      expiration: now.add(const Duration(minutes: 30)),
    ),
  );
  addTearDown(auth.close);
  return (
    auth: auth,
    api: _PlansApi(),
    store: _Store({
      HostedSessionService.sessionKey: jsonEncode({
        'uid': 'client',
        'auth_time': authTime.millisecondsSinceEpoch ~/ 1000,
        'session_id': _sessionId,
        'expires_at': now
            .add(Duration(minutes: variant == 'expired session' ? -1 : 10))
            .toIso8601String(),
      }),
    }),
  );
}

Future<({ProviderContainer container, _PlansApi api})> _open(
  WidgetTester tester, {
  String? variant,
  bool openMyPlan = false,
  bool openMeals = false,
  _Setup? setup,
  MealPhotoRepository? photos,
  MemoryWeightRepository? weights,
  MemoryWeightQueueStore? weightQueue,
}) async {
  final fixture = setup ?? await _prepare(tester, variant: variant);
  final (auth: auth, api: api, store: store) = fixture;
  if (setup == null && openMyPlan) {
    api
      ..online = true
      ..planUnavailable = true;
  }
  final container = ProviderContainer(
    overrides: [
      firebaseInitializationProvider.overrideWith((_) async {}),
      firebaseAuthProvider.overrideWithValue(auth),
      sessionPreferenceStoreProvider.overrideWithValue(
        MemorySessionPreferenceStore(),
      ),
      hostedSessionServiceProvider.overrideWith((ref) {
        final hosted = _Hosted(store);
        ref.onDispose(hosted.close);
        return hosted;
      }),
      hostedSessionReadyProvider.overrideWith((_, _) async {
        if (openMeals) {
          final request = RequestOptions(path: 'sessions/me');
          if (api.sessionDenied) {
            throw DioException.badResponse(
              statusCode: 403,
              requestOptions: request,
              response: Response(requestOptions: request, statusCode: 403),
            );
          }
          if (!api.online) {
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'Offline',
            );
          }
        }
        return _sessionId;
      }),
      authorizationRepositoryProvider.overrideWithValue(api),
      registrationAcceptedProvider.overrideWith((_, _) async => true),
      if (openMeals)
        clientOnboardingStatusProvider.overrideWith(
          (_, _) async => ClientOnboardingStatus.completed,
        ),
      if (openMeals) mealPhotoPickerProvider.overrideWithValue(_PhotoPicker()),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      staffPasswordChangeRequiredProvider.overrideWith((_) async {
        if (api.online) return false;
        final request = RequestOptions(path: 'session');
        if (variant == 'denied') {
          throw DioException.badResponse(
            statusCode: 403,
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: 403),
          );
        }
        throw DioException.connectionError(
          requestOptions: request,
          reason: 'Offline',
        );
      }),
      connectionProbeProvider.overrideWithValue(() async => api.online),
      if (photos != null) mealPhotoRepositoryProvider.overrideWithValue(photos),
      if (weights != null) weightRepositoryProvider.overrideWithValue(weights),
      if (weightQueue != null)
        weightQueueStoreProvider.overrideWithValue(weightQueue),
    ],
  );
  addTearDown(container.dispose);
  if (openMyPlan) container.read(appRouterProvider).go(AppRoutes.clientRecords);
  if (openMeals) container.read(appRouterProvider).go(AppRoutes.clientMeals);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const FitNepApp()),
  );
  await tester.pumpAndSettle();
  return (container: container, api: api);
}

class _PhotoPicker extends Fake implements MealPhotoPicker {
  @override
  bool get supportsCamera => false;

  @override
  Future<MealPhotoUpload?> pick(
    ScheduledMealIdentity meal,
    ImageSource source,
  ) async => MealPhotoUpload(
    meal: meal,
    bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
    ),
  );
}

Map<String, dynamic> _plan(int version, String title) => {
  'id': 'plan',
  'title': title,
  'version': version,
  'status': 'published',
  'days': [
    {
      'meals': [
        {
          'title': 'Breakfast',
          'note': 'Prepare overnight.',
          'items': [
            {'food_id': 'oats', 'name': 'Oats', 'unit': 'g', 'amount': 80},
          ],
        },
      ],
    },
  ],
};

class _PlansApi extends Fake implements AuthorizationRepository {
  bool online = false;
  bool sessionDenied = false;
  bool planUnavailable = false;
  List<Map<String, dynamic>> plans = [_plan(2, 'Updated plan')];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expectSync(path, 'clients/client/daily-meals');
    if (!online) {
      throw const AuthorizationRequestFailure(
        'Offline',
        host: 'test',
        type: DioExceptionType.connectionError,
      );
    }
    return {
      'plan': _plan(1, 'Original plan'),
      'scheduled_date': '2026-12-10',
      'day': 1,
      'statuses': <String, dynamic>{},
    };
  }

  @override
  Future<FitNepAccount> current() async {
    if (!online) {
      throw const AuthorizationRequestFailure(
        'Offline',
        host: 'test',
        type: DioExceptionType.connectionError,
      );
    }
    return FitNepAccount(
      id: 'client',
      fullName: 'Client',
      email: 'client@example.test',
      role: FitNepRole.client,
      isActive: true,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
  }

  @override
  Stream<FitNepAccount?> watchAccount(String uid) => const Stream.empty();

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => [];

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async {
    expect(clientId, 'client');
    if (planUnavailable) {
      throw const AuthorizationRequestFailure(
        'Offline',
        host: 'test',
        type: DioExceptionType.connectionError,
      );
    }
    return (rows: plans, sessionId: _sessionId);
  }
}

class _Auth extends Fake implements FirebaseAuth {
  _Auth(this.currentUser);
  @override
  User? currentUser;
  final _changes = StreamController<User?>.broadcast();

  void use(User? user) {
    currentUser = user;
    _changes.add(user);
  }

  @override
  Future<void> signOut() async => use(null);

  @override
  Stream<User?> authStateChanges() async* {
    yield currentUser;
    yield* _changes.stream;
  }

  Future<void> close() => _changes.close();
}

class _Client extends Fake implements User {
  _Client({
    required this.uid,
    required this.authTime,
    required this.expiration,
  });
  @override
  final String uid;
  final DateTime authTime;
  final DateTime expiration;
  @override
  bool get emailVerified => true;
  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async =>
      _Token(authTime, expiration);
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async =>
      'synthetic-token';
}

class _Token extends Fake implements IdTokenResult {
  _Token(this.authTime, this.expirationTime);
  @override
  final DateTime authTime;
  @override
  final DateTime expirationTime;
  @override
  String get token => 'synthetic-token';
  @override
  Map<String, dynamic> get claims => {};
}

class _Hosted extends HostedSessionService {
  _Hosted(HostedSessionStore store)
    : super(identity: () async => null, store: store, enabled: true);

  @override
  Future<void> humanActivity() async {}

  @override
  Future<String?> readExistingFor(String uid) async =>
      uid == 'client' ? _sessionId : null;
}

class _Store implements HostedSessionStore {
  _Store(this.values);
  final Map<String, String> values;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}
