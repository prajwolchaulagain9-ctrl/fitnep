import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/repo/authentication/hosted_session_service.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/authorization/published_diet_plan_cache.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authentication/hosted_session_ready.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/shared/connection_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/empty_notifications.dart';
import '../../../support/memory_session_preference_store.dart';

void main() {
  testWidgets(
    'reopens the saved plan at startup and refreshes after reconnecting',
    (tester) async {
      final fixture = await _open(tester);
      expect(find.text('Saved copy'), findsOneWidget);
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
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('My Plan uses the saved copy when its refresh loses connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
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
    final retry = find.widgetWithText(TextButton, 'Try again');
    await tester.scrollUntilVisible(retry, -120);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Updated plan'), 120);
    expect(find.text('Updated plan'), findsOneWidget);
    expect(find.text('Saved copy'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final variant in [
    'different login',
    'different account',
    'expired session',
    'denied',
  ]) {
    testWidgets('keeps the saved plan private with $variant', (tester) async {
      await _open(tester, variant: variant);

      expect(find.text('Saved copy'), findsNothing);
      expect(find.text('Original plan'), findsNothing);
      expect(find.text('We couldn’t connect.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

final _sessionId = 'a' * 43;

Future<({ProviderContainer container, _PlansApi api})> _open(
  WidgetTester tester, {
  String? variant,
  bool openMyPlan = false,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  FlutterSecureStorage.setMockInitialValues({});
  addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
  final cache = PublishedDietPlanCache();
  await cache.finishLoad(
    'client',
    cache.beginLoad(),
    _plan(1, 'Original plan'),
    sessionId: _sessionId,
  );
  final now = DateTime.now().toUtc();
  final authTime = now.subtract(const Duration(minutes: 3));
  final auth = _Auth(
    _Client(
      uid: variant == 'different account' ? 'someone-else' : 'client',
      authTime: variant == 'different login' ? now : authTime,
      expiration: now.add(const Duration(minutes: 30)),
    ),
  );
  final hosted = _Hosted(
    _Store({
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
  addTearDown(hosted.close);
  final api = _PlansApi()
    ..online = openMyPlan
    ..planUnavailable = openMyPlan;
  final container = ProviderContainer(
    overrides: [
      firebaseInitializationProvider.overrideWith((_) async {}),
      firebaseAuthProvider.overrideWithValue(auth),
      sessionPreferenceStoreProvider.overrideWithValue(
        MemorySessionPreferenceStore(),
      ),
      hostedSessionServiceProvider.overrideWithValue(hosted),
      hostedSessionReadyProvider.overrideWith((_, _) async => _sessionId),
      authorizationRepositoryProvider.overrideWithValue(api),
      registrationAcceptedProvider.overrideWith((_, _) async => true),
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
    ],
  );
  addTearDown(container.dispose);
  if (openMyPlan) container.read(appRouterProvider).go(AppRoutes.clientRecords);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const FitNepApp()),
  );
  await tester.pumpAndSettle();
  return (container: container, api: api);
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
  bool planUnavailable = false;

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
  }) async {
    if (key != 'plans') return [];
    if (planUnavailable) {
      throw const AuthorizationRequestFailure(
        'Offline',
        host: 'test',
        type: DioExceptionType.connectionError,
      );
    }
    return [_plan(2, 'Updated plan')];
  }
}

class _Auth extends Fake implements FirebaseAuth {
  _Auth(this.currentUser);
  @override
  final User currentUser;
  @override
  Stream<User?> authStateChanges() => Stream.value(currentUser);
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
