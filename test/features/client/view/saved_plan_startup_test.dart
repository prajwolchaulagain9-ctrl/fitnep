import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/authentication/hosted_session_service.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/authorization/published_diet_plan_cache.dart';
import 'package:fitnep/repo/client/meal_photo_picker.dart';
import 'package:fitnep/repo/client/meal_photo_queue_store.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/client/widgets/client_dashboard_cards.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authentication/hosted_session_ready.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/empty_notifications.dart';
import '../../../support/memory_session_preference_store.dart';
import '../../../support/weight_sources.dart';

void main() {
  testWidgets(
    "Given loaded Meals, when Wi-Fi is lost, then Meals stays available to queue a photo",
    (tester) async {
      final setup = await _prepare(tester, seedSaved: false);
      setup.api.online = true;
      final photos = _QueuedPhotos(setup.api);
      final fixture = await _open(
        tester,
        setup: setup,
        openMeals: true,
        photos: photos,
      );
      expect(find.text('Breakfast'), findsOneWidget);
      expect((await PublishedDietPlanCache().read('client'))?.plan.id, 'plan');

      setup.api.online = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Offline · showing saved meals'), findsOneWidget);
      expect(find.text('Breakfast'), findsOneWidget);

      Future<void> tap(String text) async {
        final button = find.text(text);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tap('Add meal photo');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tap('Choose from gallery');
      await tap('Upload photo');
      expect(find.text('Queued on this device'), findsOneWidget);
      final queue = MealPhotoQueueStore();
      final queued = (await queue.read('client')).single.upload;
      expect(queued.meal.mealKey, 'meal-0');

      setup.api.online = true;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(await queue.read('client'), isEmpty);
      expect(photos.requests, [queued.id, queued.id]);

      setup.api.sessionDenied = true;
      fixture.container.invalidate(hostedSessionReadyProvider('client'));
      await tester.pumpAndSettle();
      expect(find.text('Breakfast'), findsNothing);
      expect(find.text('Add meal photo'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.container.dispose();
    },
  );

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

  testWidgets(
    "Given queued meal photos after starting the app offline, when the app syncs, then it retries them",
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final setup = await _prepare(tester, seedSaved: false);
      final photos = _QueuedPhotos(setup.api);
      final upload = MealPhotoUpload(
        meal: (
          planId: 'plan',
          planVersion: 1,
          scheduledDate: '2026-12-10',
          mealKey: 'meal-0',
        ),
        bytes: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
        ),
      );
      final queue = MealPhotoQueueStore();
      await queue.update(
        'client',
        (_) => [(upload: upload, mealName: 'Breakfast', blockedMessage: null)],
      );
      final fixture = await _open(tester, setup: setup, photos: photos);
      expect(photos.requests, [upload.id]);
      expect((await queue.read('client')).single.upload.id, upload.id);

      setup.api.online = true;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(photos.requests, [upload.id, upload.id]);
      expect(await queue.read('client'), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.container.dispose();
    },
  );

  testWidgets(
    "Given a weight queued before the app started offline, when the server can be reached, then the open app sends it once",
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final setup = await _prepare(tester, seedSaved: false);
      final queue = MemoryWeightQueueStore([
        weightRecord('2026-12-10', 64, clientId: 'client'),
      ]);
      final weights = MemoryWeightRepository()
        ..error = FirebaseException(
          plugin: 'cloud_firestore',
          code: 'unavailable',
        );
      final fixture = await _open(
        tester,
        setup: setup,
        weights: weights,
        weightQueue: queue,
      );
      expect(weights.requests, ['read 2026-12-10']);
      expect(queue.entries, hasLength(1));

      setup.api.online = true;
      weights.error = null;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(weights.records['2026-12-10']!.weightKg, 64);
      expect(queue.entries, isEmpty);
      await tester.pump(const Duration(minutes: 2));
      expect(weights.requests, [
        'read 2026-12-10',
        'read 2026-12-10',
        'add 2026-12-10',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.container.dispose();
    },
  );

  testWidgets(
    "Given a published plan, when the client loads it, reopens offline, refreshes, and switches account, then it loads, reopens, refreshes, and clears on the account switch",
    (tester) async {
      final setup = await _prepare(tester, seedSaved: false);
      setup.api
        ..online = true
        ..plans = [_plan(1, 'Original plan')];
      final online = await _open(tester, setup: setup, openMyPlan: true);
      expect(find.text('Original plan'), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'My Plan'), findsOneWidget);
      expect(find.text('Saved copy'), findsNothing);
      final initial = await online.container
          .read(publishedDietPlanCacheProvider)
          .read('client');
      expect(initial?.plan.version, 1);
      expect(initial?.sessionId, _sessionId);

      await tester.pumpWidget(const SizedBox.shrink());
      online.container.dispose();
      setup.api
        ..online = false
        ..plans = [_plan(2, 'Updated plan')];
      final fixture = await _open(tester, setup: setup);
      expect(find.text('Saved copy'), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'My Plan'), findsOneWidget);
      expect(find.textContaining('Last saved'), findsOneWidget);
      expect(find.text('Original plan'), findsOneWidget);
      expect(find.text('Records'), findsNothing);

      await tester.tap(find.text('Meals'));
      await tester.pumpAndSettle();
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('80 g'), findsOneWidget);
      expect(find.text('Prepare overnight.'), findsOneWidget);

      fixture.api.online = true;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();

      expect(
        fixture.container
            .read(appRouterProvider)
            .routeInformationProvider
            .value
            .uri
            .path,
        AppRoutes.clientRecords,
      );
      expect(find.text('Updated plan'), findsOneWidget);
      expect(find.textContaining('Version 2'), findsOneWidget);
      expect(find.text('Saved copy'), findsNothing);
      expect(find.text('Original plan'), findsNothing);
      final saved = await fixture.container
          .read(publishedDietPlanCacheProvider)
          .read('client');
      expect(saved?.plan.version, 2);
      expect(saved?.sessionId, _sessionId);

      fixture.api.online = false;
      fixture.container.invalidate(staffPasswordChangeRequiredProvider);
      await tester.pumpAndSettle();
      expect(find.text('Saved copy'), findsOneWidget);
      expect(find.text('Updated plan'), findsOneWidget);

      final switchAccount = find.widgetWithText(
        TextButton,
        'Use another account',
      );
      await tester.scrollUntilVisible(switchAccount, 160);
      await tester.tap(switchAccount);
      await tester.pumpAndSettle();
      expect(setup.auth.currentUser, isNull);
      expect(await PublishedDietPlanCache().read('client'), isNull);

      final now = DateTime.now().toUtc();
      setup.auth.use(
        _Client(
          uid: 'someone-else',
          authTime: now,
          expiration: now.add(const Duration(minutes: 30)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t connect.'), findsOneWidget);
      expect(find.text('Saved copy'), findsNothing);
      expect(find.text('Updated plan'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      "Given the saved plan copy at large text ($brightness), when My Plan shows it, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final fixture = await _open(tester, openMyPlan: true);

        expect(find.text('Saved copy'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Original plan'), 120);
        expect(find.text('Original plan'), findsOneWidget);
        expect(find.text('Records'), findsNothing);
        expect(tester.takeException(), isNull);

        fixture.api.planUnavailable = false;
        final retry = find.widgetWithText(OutlinedButton, 'Try again');
        await tester.scrollUntilVisible(retry, -120);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Updated plan'), 120);
        expect(find.text('Updated plan'), findsOneWidget);
        expect(find.text('Saved copy'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final variant in [
    'different login',
    'different account',
    'expired session',
    'denied',
  ]) {
    testWidgets(
      "Given $variant, when the saved plan is accessed, then it stays private",
      (tester) async {
        await _open(tester, variant: variant);

        expect(find.text('Saved copy'), findsNothing);
        expect(find.text('Original plan'), findsNothing);
        expect(find.text('We couldn’t connect.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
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

class _QueuedPhotos extends Fake implements MealPhotoRepository {
  _QueuedPhotos(this.api);

  final _PlansApi api;
  final requests = <String>[];

  @override
  Future<MealPhoto> upload(String clientId, MealPhotoUpload upload) async {
    expectSync(clientId, 'client');
    requests.add(upload.id);
    if (!api.online) {
      throw const MealPhotoFailure(MealPhotoFailureKind.connection, 'Offline');
    }
    return MealPhoto.fromJson({
      'id': 'uploaded-photo',
      'recorded_at': '2026-12-10T06:15:00Z',
      'details': {
        'content_type': upload.format.contentType,
        ...upload.meal.toJson(),
      },
    });
  }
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
