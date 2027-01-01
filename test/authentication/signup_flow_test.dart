import 'package:fitnep/packages/data/package_repository.dart';

import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/app.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/authentication/data/authentication_service.dart';
import 'package:fitnep/authentication/data/email_verification_service.dart';
import 'package:fitnep/authentication/data/google_credential_provider.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/health_assessment/data/intake_workspace_repository.dart';
import 'package:fitnep/health_assessment/data/client_intake_remote_datasource.dart';
import 'package:fitnep/health_assessment/models/client_intake_form.dart';
import 'package:fitnep/health_assessment/providers/client_intake_controller.dart';
import 'package:fitnep/shared/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/memory_session_preference_store.dart';
import '../support/empty_notifications.dart';
import '../support/reduced_motion.dart';
import '../support/auth_ui_capture.dart';

class _IntakeWorkspace extends Fake implements IntakeWorkspaceRepository {
  @override
  Future<IntakeFormWorkspace> load(String uid) async =>
      const IntakeFormWorkspace(
        answers: {},
        version: 0,
        draftRevision: 0,
        profileReady: true,
      );
}

class _SignupProfile extends Fake implements AuthorizationRepository {
  _SignupProfile(this.auth, {required this.newGoogleAccount});
  final _Auth auth;
  final bool newGoogleAccount;
  Map<String, dynamic>? saved;
  Map<String, dynamic>? onboarding;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path == 'profile/me/onboarding' && method == 'PUT') {
      onboarding = data;
      return {'onboarding': onboarding};
    }
    expect(path, 'profile/me');
    if (method == 'PATCH') saved = data;
    return {
      'onboarding':
          onboarding ??
          {
            'status':
                auth.signUps > 0 || (newGoogleAccount && auth.googleSignIns > 0)
                ? 'required'
                : 'completed',
          },
      'account': {
        'id': 'signup-client',
        'full_name': 'Test Client',
        'email': 'client@example.com',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-11-27T00:00:00Z',
        'updated_at': '2026-11-27T00:00:00Z',
        ...?saved,
      },
    };
  }
}

class _ProviderInfo extends Fake implements UserInfo {
  @override
  String get providerId => 'password';
}

class _User extends Fake implements User {
  _User([this.email = 'client@example.com']);

  @override
  String get uid => 'signup-client';
  @override
  final String email;
  @override
  bool emailVerified = false;
  @override
  List<UserInfo> get providerData => [_ProviderInfo()];
  @override
  Future<void> updateDisplayName(String? displayName) async {}
}

class _Credential extends Fake implements UserCredential {
  _Credential(this.user);
  @override
  final User? user;
}

class _Auth extends Fake implements FirebaseAuth {
  _User? user;
  int signUps = 0;
  int emailSignIns = 0;
  int googleSignIns = 0;
  bool emitSignIn = true;
  bool emitSignOut = true;
  Completer<void>? emailRequest;
  Completer<void>? registrationRequest;
  Completer<void>? verifiedAuthRefresh;
  final changes = StreamController<User?>.broadcast();
  @override
  User? get currentUser => user;
  @override
  Stream<User?> authStateChanges() async* {
    if (user?.emailVerified == true && verifiedAuthRefresh != null) {
      await verifiedAuthRefresh!.future;
    }
    yield user;
    yield* changes.stream;
  }

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    signUps++;
    await registrationRequest?.future;
    user = _User(email);
    changes.add(user);
    return _Credential(user);
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    emailSignIns++;
    await emailRequest?.future;
    user = _User()..emailVerified = true;
    if (emitSignIn) changes.add(user);
    return _Credential(user);
  }

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    googleSignIns++;
    user = _User()..emailVerified = true;
    changes.add(user);
    return _Credential(user);
  }

  @override
  Future<void> signOut() async {
    user = null;
    if (emitSignOut) changes.add(null);
  }
}

class _Google extends Fake implements GoogleCredentialProvider {
  bool cancel = false;
  int calls = 0;
  Completer<AuthCredential?>? pending;
  @override
  Future<AuthCredential?> authenticate() async {
    calls++;
    if (pending case final request?) return request.future;
    return cancel ? null : GoogleAuthProvider.credential(idToken: 'test-token');
  }
}

class _Verification extends Fake implements EmailVerificationService {
  _Verification(this.auth);
  @override
  final _Auth auth;
  int sends = 0;
  int linkSends = 0;
  int verifyAttempts = 0;
  int cooldown = 60;
  bool failToSendCode = false;
  bool failToVerifyCode = false;
  bool linkOpened = true;
  Completer<void>? deliveryRequest;
  Completer<void>? verifyRequest;
  Completer<void>? linkRequest;

  @override
  Future<EmailCodeDelivery> sendVerificationLink() async {
    linkSends++;
    await linkRequest?.future;
    return EmailCodeDelivery(
      resendAfterSeconds: cooldown,
      usesVerificationLink: true,
    );
  }

  @override
  Future<bool> checkVerificationLink() async {
    await verifyRequest?.future;
    if (!linkOpened) return false;
    auth.user!.emailVerified = true;
    return true;
  }

  @override
  Future<EmailCodeDelivery> sendCode({bool resend = false}) async {
    sends++;
    await deliveryRequest?.future;
    if (failToSendCode) {
      throw const EmailVerificationFailure(
        'Email verification is unavailable.',
      );
    }
    return EmailCodeDelivery(resendAfterSeconds: cooldown);
  }

  @override
  Future<void> verifyCode(String code) async {
    verifyAttempts++;
    await verifyRequest?.future;
    if (failToVerifyCode) {
      throw const AuthenticationFailure(
        'Check your connection and try again.',
        code: 'network-request-failed',
      );
    }
    if (code != '123456') {
      throw const EmailVerificationFailure(
        'That code is incorrect. Please try again.',
        code: 'invalid-argument',
      );
    }
    auth.user!.emailVerified = true;
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Auth auth, {
  _Google? google,
  _Verification? verification,
  bool newGoogleAccount = false,
  RegistrationPrivacyRequest? privacy,
  Future<bool> Function()? staffPasswordCheck,
  bool reduceMotion = true,
}) async {
  if (reduceMotion) useReducedMotion(tester);
  if (const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
    await tester.runAsync(loadAuthCaptureFonts);
  }
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        emptyPackageCatalogOverride,
        emptyMembershipOverride,
        authorizationRepositoryProvider.overrideWithValue(
          _SignupProfile(auth, newGoogleAccount: newGoogleAccount),
        ),
        availablePackagesProvider.overrideWith((ref) async => []),
        packageMembershipsProvider.overrideWith((ref) async => []),
        intakeWorkspaceRepositoryProvider.overrideWithValue(_IntakeWorkspace()),
        ownClientIntakeProvider.overrideWith(
          (ref, uid) async => throw const ClientIntakeException(
            ClientIntakeFailure.notFound,
            'Intake unavailable.',
          ),
        ),
        offlineHostedSessionOverride,
        staffPasswordChangeRequiredProvider.overrideWith((ref) async {
          if (staffPasswordCheck == null) return false;
          final user = await ref.watch(authenticationStateProvider.future);
          ref.watch(tokenStorageProvider);
          return user == null ? false : staffPasswordCheck();
        }),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        firebaseAuthProvider.overrideWithValue(auth),
        routeSessionProvider.overrideWith((ref) async {
          final user = await ref.watch(authenticationStateProvider.future);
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
        sessionPreferenceStoreProvider.overrideWithValue(
          MemorySessionPreferenceStore(),
        ),
        registrationPrivacyProvider.overrideWithValue(
          privacy ?? (data) async => true,
        ),
        googleCredentialProvider.overrideWithValue(google ?? _Google()),
        emailVerificationServiceProvider.overrideWithValue(
          verification ?? _Verification(auth),
        ),
      ],
      child: authCaptureBoundary(const FitNepApp()),
    ),
  );
  await tester.pumpAndSettle();
  if (const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
    await tester.runAsync(() async {
      await precacheImage(
        const AssetImage('assets/icons/google_g.png'),
        tester.element(find.byType(FitNepApp)),
      );
      await precacheImage(
        const AssetImage(FitNepWordmark.assetPath),
        tester.element(find.byType(FitNepApp)),
      );
    });
    await tester.pumpAndSettle();
  }
  return ProviderScope.containerOf(tester.element(find.byType(FitNepApp)));
}

Future<void> _close(WidgetTester tester, _Auth auth) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await auth.changes.close();
}

Future<void> _fill(
  WidgetTester tester, {
  String confirmation = 'Password!12',
}) async {
  await tester.enterText(find.byType(TextFormField).at(0), 'Test Client');
  await tester.enterText(
    find.byType(TextFormField).at(1),
    'client@example.com',
  );
  await tester.enterText(find.byType(TextFormField).at(2), 'Password!12');
  await tester.enterText(find.byType(TextFormField).at(3), confirmation);
  await tester.pump();
}

Future<void> _createAccount(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('signup_agreement')));
  await tester.tap(find.byKey(const Key('signup_agreement')));
  final create = find.widgetWithText(FilledButton, 'Create account');
  await tester.ensureVisible(create);
  await tester.tap(create);
  await tester.pumpAndSettle();
}

void main() {
  // Consent belongs to a verified account. The age is asked later, so the app
  // must not send one or claim guardian consent here.
  testWidgets(
    "Given terms consent and age during signup, when verification completes, then terms consent is saved after verification while age is deferred",
    (tester) async {
      final auth = _Auth();
      Map<String, Object>? savedConsent;
      final container = await _open(
        tester,
        auth,
        privacy: (data) async {
          expect(auth.currentUser?.emailVerified, isTrue);
          if (data['action'] == 'accept') savedConsent = data;
          return savedConsent != null;
        },
      );
      container.read(appRouterProvider).go(AppRoutes.signupPath);
      await tester.pumpAndSettle();
      await _fill(tester);
      await _createAccount(tester);
      expect(find.text('Verify your email'), findsOneWidget);
      expect(savedConsent, isNull);
      await tester.enterText(find.byType(TextFormField), '123456');
      await tester.tap(find.widgetWithText(FilledButton, 'Verify email'));
      await tester.pumpAndSettle();
      expect(savedConsent, containsPair('uid', 'signup-client'));
      expect(savedConsent!.containsKey('age'), isFalse);
      expect(savedConsent, containsPair('terms_accepted', true));
      expect(savedConsent, containsPair('guardian_consent_confirmed', false));
      expect(find.text('A little about you'), findsOneWidget);
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.clientPackages);
      await tester.pumpAndSettle();
      expect(find.text('A little about you'), findsOneWidget);
      router.goNamed(
        AppRoutes.clientCheckoutName,
        pathParameters: {'membershipId': 'pending-id'},
      );
      await tester.pumpAndSettle();
      expect(find.text('A little about you'), findsOneWidget);
      await tester.ensureVisible(find.text('Skip for now'));
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        AppRoutes.clientHome,
      );
      expect(find.text('Available packages'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Body measurements'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Body measurements'), findsOneWidget);
      router.go(AppRoutes.ownProfile);
      await tester.pumpAndSettle();
      final birthDate = find.widgetWithText(TextField, 'Date of birth');
      expect(find.byKey(const ValueKey('height_cm')), findsNothing);
      final year = DateTime.now().toUtc().year - 17;
      await tester.ensureVisible(birthDate);
      await tester.enterText(birthDate, '$year-01-01');
      await tester.pumpAndSettle();
      expect(find.text('Parent or guardian consent'), findsOneWidget);
      await tester.tap(find.text('Confirm permission'));
      await tester.pumpAndSettle();
      final next = find.text('Save profile');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      final repository =
          container.read(authorizationRepositoryProvider) as _SignupProfile;
      expect(repository.saved?['guardian_consent_confirmed'], true);
      expect(repository.saved?['date_of_birth'], '$year-01-01');
      expect(find.text('My profile'), findsOneWidget);
      await _close(tester, auth);
    },
  );

  // Someone who cannot read the e-mail address must not reach protected pages
  // by typing their address.
  testWidgets(
    "Given the OTP phase, when a protected route is opened, then it is blocked until the code verifies",
    (tester) async {
      final auth = _Auth();
      final verification = _Verification(auth);
      final container = await _open(
        tester,
        auth,
        verification: verification,
        reduceMotion: false,
      );
      container.read(appRouterProvider).go(AppRoutes.signupPath);
      await tester.pumpAndSettle();
      await _fill(tester);
      await _createAccount(tester);
      expect(find.text('Verify your email'), findsOneWidget);
      expect(verification.sends, 1);
      expect(find.text('Resend code in 60s'), findsOneWidget);
      await captureAuthUi(tester, 'verify-email');
      container.read(appRouterProvider).go(AppRoutes.clientHome);
      await tester.pumpAndSettle();
      expect(find.text('Verify your email'), findsOneWidget);
      final field = find.byType(TextFormField);
      await tester.enterText(field, '000000');
      final restingLeft = tester.getTopLeft(field).dx;
      await tester.tap(find.widgetWithText(FilledButton, 'Verify email'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      expect(tester.getTopLeft(field).dx, isNot(restingLeft));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(field).dx, restingLeft);
      expect(find.text('Email verified!'), findsNothing);
      expect(
        find.text('That code is incorrect. Please try again.'),
        findsOneWidget,
      );
      await tester.enterText(field, '123456');
      await tester.tap(find.widgetWithText(FilledButton, 'Verify email'));
      await tester.pumpAndSettle();
      expect(find.text('A little about you'), findsOneWidget);
      await _close(tester, auth);
    },
  );
}
