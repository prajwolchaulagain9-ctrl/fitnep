import 'package:fitnep/client/screens/client_home_page.dart';
import 'package:fitnep/onboarding/client_onboarding_status.dart';

import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/nutrition/data/published_diet_plan_cache.dart';
import 'package:fitnep/app.dart';
import 'package:fitnep/authentication/screens/login_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/shared/app_config.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/memory_session_preference_store.dart';
import '../support/empty_notifications.dart';
import '../support/reduced_motion.dart';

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
  MemorySessionPreferenceStore preferences, {
  bool reduceMotion = true,
}) async {
  if (reduceMotion) useReducedMotion(tester);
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

  // Knowing the address of a page must not be enough to open it.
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

      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.text('Client Home'), findsNothing);
      await _close(tester, auth);
    },
  );

  // The main way in and out: cancelling the sign-out question keeps the
  // session, confirming it ends the session.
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

      final welcomeLogin = find.byKey(const Key('welcome_login_button'));
      await tester.ensureVisible(welcomeLogin);
      await tester.tap(welcomeLogin);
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
      expect(find.byType(LoginPage), findsOneWidget);
      await _close(tester, auth);
    },
  );

  // On a shared phone, somebody who did not choose to be remembered must not
  // find their records open at the next start, not even for a moment.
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
