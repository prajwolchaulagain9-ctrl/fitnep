import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';

import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/published_diet_plan_cache.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/model/shared/app_config.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/memory_session_preference_store.dart';
import '../support/empty_notifications.dart';

class _User extends Fake implements User {
  @override
  bool get emailVerified => true;
  @override
  String get uid => 'client-1';
}

class _Credential extends Fake implements UserCredential {}

class _Auth extends Fake implements FirebaseAuth {
  _Auth({this.user});

  User? user;
  FirebaseAuthException? signInError;
  String? email;
  String? password;
  int signOuts = 0;
  final changes = StreamController<User?>.broadcast();

  /// Every account the session that opens protected pages was given.
  final routeUsers = <User?>[];

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() async* {
    yield user;
    yield* changes.stream;
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    this.email = email;
    this.password = password;
    if (signInError != null) throw signInError!;
    user = _User();
    changes.add(user);
    return _Credential();
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
    changes.add(null);
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Auth auth,
  MemorySessionPreferenceStore preferences,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        emptyPackageCatalogOverride,
        emptyMembershipOverride,
        clientOnboardingStatusProvider.overrideWith(
          (ref, uid) async => ClientOnboardingStatus.completed,
        ),
        offlineHostedSessionOverride,
        registrationAcceptedProvider.overrideWith((ref, uid) async => true),
        staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        firebaseAuthProvider.overrideWithValue(auth),
        sessionPreferenceStoreProvider.overrideWithValue(preferences),
        routeSessionProvider.overrideWith((ref) async {
          final user = await ref.watch(authenticationStateProvider.future);
          auth.routeUsers.add(user);
          return user == null
              ? null
              : (
                  uid: user.uid,
                  role: FitNepRole.client,
                  auditRead: false,
                  paymentsVerify: false,
                  plansReview: false,
                );
        }),
        notificationControllerProvider.overrideWith(EmptyNotifications.new),
      ],
      child: const FitNepApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(FitNepApp)));
}

Future<void> _close(WidgetTester tester, _Auth auth) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await auth.changes.close();
}

void main() {
  // Signing out first clears the saved plan from this storage. Without a fake
  // one, that never finishes in a widget test and the sign-out never starts.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    "Given a signed-out user, when they open a protected route, then they are redirected away",
    (tester) async {
      final auth = _Auth();
      final container = await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(),
      );

      container.read(appRouterProvider).go(AppRoutes.clientHome);
      await tester.pumpAndSettle();

      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Client Home'), findsNothing);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given the Login page, when the user opens the public privacy policy and returns, then Login shows again",
    (tester) async {
      final auth = _Auth();
      final container = await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(),
      );
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.login);
      await tester.pumpAndSettle();

      final policyLink = find.byKey(const Key('login_privacy_policy_button'));
      await tester.ensureVisible(policyLink);
      await tester.tap(policyLink);
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);
      expect(auth.currentUser, isNull);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given Firebase login, when the user logs in, then client home opens and the user can log out",
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final auth = _Auth();
      final preferences = MemorySessionPreferenceStore();
      final container = await _open(tester, auth, preferences);

      if (AppConfig.useFirebaseEmulators) {
        await tester.tap(find.text('View welcome screen'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const Key('welcome_login_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        ' client@example.com ',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password!12');
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(auth.email, 'client@example.com');
      expect(auth.password, 'Password!12');
      expect(preferences.rememberSession, isTrue);
      expect(find.byType(ClientHomePage), findsOneWidget);
      final cache = container.read(publishedDietPlanCacheProvider);
      final load = cache.beginLoad();
      await cache.finishLoad('client-1', load, {
        'id': 'saved-plan',
        'status': 'published',
        'version': 1,
      });
      final signOut = find.byKey(ClientHomePage.signOutButtonKey);
      expect(signOut.hitTestable(), findsOneWidget);
      await tester.tap(signOut);
      await tester.pumpAndSettle();

      // Sign-out asks first; cancelling keeps the session.
      expect(find.text('Sign out?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(auth.signOuts, 0);
      expect(find.text('Sign out?'), findsNothing);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect((await cache.read('client-1'))?.plan.id, 'saved-plan');

      await tester.tap(signOut);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign_out_confirm')));
      await tester.pumpAndSettle();

      expect(auth.signOuts, 1);
      expect(preferences.rememberSession, isNull);
      expect(await PublishedDietPlanCache().read('client-1'), isNull);
      expect(find.text('Welcome back'), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given a login failure, when it shows, then Firebase details are not exposed",
    (tester) async {
      final auth = _Auth()
        ..signInError = FirebaseAuthException(code: 'invalid-credential');
      await _open(tester, auth, MemorySessionPreferenceStore());

      await tester.tap(find.byKey(const Key('welcome_login_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'client@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'wrong');
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(find.text('The email or password is incorrect.'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller
            ?.text,
        isEmpty,
      );
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given a remembered session, when the app starts, then client home opens",
    (tester) async {
      final auth = _Auth(user: _User());
      await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(rememberSession: true),
      );

      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(auth.signOuts, 0);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given an unremembered session, when the app starts, then it signs out before protected UI appears",
    (tester) async {
      final auth = _Auth(user: _User());
      await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(rememberSession: false),
      );

      expect(find.text('App Under Development'), findsNothing);
      expect(find.byType(ClientHomePage), findsNothing);
      expect(find.text('Learn about FitNep'), findsOneWidget);
      expect(auth.signOuts, 1);
      // Protected pages were never given the old account, not even briefly.
      expect(auth.routeUsers, everyElement(isNull));
      await _close(tester, auth);
    },
  );
}
