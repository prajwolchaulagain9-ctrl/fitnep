import '../support/offline_hosted_session.dart';

import 'package:fitnep/authentication/data/registration_privacy.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/app.dart';
import 'package:fitnep/authentication/screens/login_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/notifications/data/notification_repository.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_session_preference_store.dart';
import '../support/reduced_motion.dart';

class _User extends Fake implements User {
  @override
  bool get emailVerified => true;
  FirebaseAuthException? error;
  int refreshes = 0;
  @override
  String get uid => 'client';
  @override
  String get refreshToken => 'test-refresh-token';
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    expect(forceRefresh, isTrue);
    refreshes++;
    if (error != null) throw error!;
    return 'test-id-token';
  }
}

class _Auth extends Fake implements FirebaseAuth {
  _Auth(this.user);
  _User? user;
  final changes = StreamController<User?>.broadcast();
  @override
  User? get currentUser => user;
  @override
  Stream<User?> authStateChanges() async* {
    yield user;
    yield* changes.stream;
  }

  @override
  Future<void> signOut() async {
    user = null;
    changes.add(null);
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Auth auth, {
  NotificationRepository? notifications,
}) async {
  useReducedMotion(tester);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        offlineHostedSessionOverride,
        staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
        registrationAcceptedProvider.overrideWith((ref, uid) async => true),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        firebaseAuthProvider.overrideWithValue(auth),
        sessionPreferenceStoreProvider.overrideWithValue(
          MemorySessionPreferenceStore(rememberSession: true),
        ),
        if (notifications != null)
          notificationRepositoryProvider.overrideWithValue(notifications),
      ],
      child: const FitNepApp(),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(FitNepApp)),
  );
  container.read(appRouterProvider).goNamed(AppRoutes.about);
  await tester.pumpAndSettle();
  return container;
}

Future<void> _close(WidgetTester tester, _Auth auth) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await auth.changes.close();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  // A password reset on another device ends every session. An app left in the
  // background has to notice this when it returns.
  testWidgets(
    "Given a revoked session, when the app resumes, then the session is cleared and login shows",
    (tester) async {
      final user = _User();
      final auth = _Auth(user);
      await _open(tester, auth);
      user.error = FirebaseAuthException(code: 'user-token-expired');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(auth.currentUser == null, isTrue);
      expect(find.byType(LoginPage), findsOneWidget);
      await _close(tester, auth);
    },
  );
}
