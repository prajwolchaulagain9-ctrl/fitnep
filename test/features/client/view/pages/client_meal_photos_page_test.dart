import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/offline_hosted_session.dart';

const _uid = 'client-1';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('opens uploaded meal photos and a protected preview ($mode)', (
      tester,
    ) async {
      final repository = _Photos();
      await _open(tester, repository, mode);

      await _tap(tester, find.text('Uploaded meal photos'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.textContaining('Scheduled '), findsOneWidget);
      expect(repository.previewRequests, isEmpty);
      expect(repository.listRequests, [(_uid, null, _uid)]);

      await _tap(tester, find.text('Meal 2'));
      expect(repository.previewRequests, [(_uid, 'photo-1', _uid)]);
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await _tap(tester, find.byTooltip('Back'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'retries failed pages and previews without losing loaded photos',
    (tester) async {
      final repository = _Photos()
        ..failNextPage = true
        ..failPreview = true;
      await _open(
        tester,
        repository,
        ThemeMode.light,
        path: AppRoutes.clientMealPhotos,
      );

      await _tap(tester, find.text('Load more photos'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.text('Page unavailable.'), findsOneWidget);
      await _tap(tester, find.text('Retry loading more photos'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.text('Meal photo'), findsOneWidget);
      expect(find.text('Load more photos'), findsNothing);
      expect(repository.listRequests, [
        (_uid, null, _uid),
        (_uid, 'photo-1', _uid),
        (_uid, 'photo-1', _uid),
      ]);

      await _tap(tester, find.text('Meal photo'));
      expect(find.text('Could not open this photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
      await _tap(tester, find.text('Try again'));
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);
      expect(repository.previewRequests, [
        (_uid, 'legacy-photo', _uid),
        (_uid, 'legacy-photo', _uid),
      ]);
    },
  );

  testWidgets('a direct preview route requires the client permission', (
    tester,
  ) async {
    final repository = _Photos();
    await _open(
      tester,
      repository,
      ThemeMode.dark,
      path: AppRoutes.clientMealPhotoPreview('photo-1'),
      role: FitNepRole.staff,
    );
    expect(find.text('Access denied'), findsOneWidget);
    expect(repository.listRequests, isEmpty);
    expect(repository.previewRequests, isEmpty);
  });
}

Future<void> _open(
  WidgetTester tester,
  _Photos repository,
  ThemeMode mode, {
  String path = AppRoutes.clientMeals,
  FitNepRole role = FitNepRole.client,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 660);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      offlineHostedSessionOverride,
      authenticationStateProvider.overrideWith((ref) => Stream.value(_User())),
      staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
      routeSessionProvider.overrideWith(
        (ref) async =>
            (uid: _uid, role: role, auditRead: false, paymentsVerify: false),
      ),
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      clientOnboardingStatusProvider.overrideWith(
        (ref, uid) async => ClientOnboardingStatus.completed,
      ),
      clientDailyMealsProvider.overrideWith(
        (ref, uid) async => (
          date: null,
          today: null,
          period: null,
          planDay: null,
          startUnavailable: false,
          planNotStarted: false,
          day: null,
        ),
      ),
      mealPhotoRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider)..go(path);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _User extends Fake implements User {
  @override
  String get uid => _uid;

  @override
  bool get emailVerified => true;
}

class _Photos extends Fake implements MealPhotoRepository {
  final listRequests = <(String, String?, String?)>[];
  final previewRequests = <(String, String, String?)>[];
  bool failNextPage = false;
  bool failPreview = false;

  @override
  Future<MealPhotoPage> list(
    String clientId, {
    String? after,
    String? viewerId,
  }) async {
    listRequests.add((clientId, after, viewerId));
    if (after != null && failNextPage) {
      failNextPage = false;
      throw const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'Page unavailable.',
      );
    }
    final recent = MealPhoto.fromJson({
      'id': 'photo-1',
      'recorded_at': '2026-12-10T06:15:00Z',
      'details': {
        'content_type': 'image/png',
        'plan_id': 'plan-1',
        'plan_version': 2,
        'scheduled_date': '2026-12-10',
        'meal_key': 'meal-1',
      },
    });
    if (after == null) return (records: [recent], nextCursor: 'photo-1');
    final legacy = MealPhoto.fromJson({
      'id': 'legacy-photo',
      'recorded_at': '2026-12-09T06:15:00Z',
      'details': {'content_type': 'image/png'},
    });
    return (records: [recent, legacy], nextCursor: null);
  }

  @override
  Future<Uint8List> preview(
    String clientId,
    String recordId, {
    String? viewerId,
  }) async {
    previewRequests.add((clientId, recordId, viewerId));
    if (failPreview) {
      failPreview = false;
      throw const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'Preview unavailable.',
      );
    }
    return _png;
  }
}
