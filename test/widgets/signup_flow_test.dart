import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/repo/packages/package_repository.dart';

import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/constants/app_assets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/view/authentication/pages/signup_page.dart';
import 'package:fitnep/view/authentication/widgets/verification_code_field.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/repo/authentication/authentication_service.dart';
import 'package:fitnep/repo/authentication/email_verification_service.dart';
import 'package:fitnep/repo/authentication/google_credential_provider.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/repo/health_assessment/client_intake_remote_datasource.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:fitnep/widgets/app_startup_view.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
        const AssetImage('lib/view/assets/icons/google_g.png'),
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

Future<void> _signInExisting(
  WidgetTester tester,
  ProviderContainer container,
) async {
  container.read(appRouterProvider).goNamed(AppRoutes.login);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(
    find.byType(TextFormField).at(0),
    'client@example.com',
  );
  await tester.enterText(find.byType(TextFormField).at(1), 'Password!12');
  final login = find.widgetWithText(FilledButton, 'Log in');
  await tester.ensureVisible(login);
  await tester.tap(login);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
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
  testWidgets('Email login stays inline until Firebase publishes the user', (
    tester,
  ) async {
    final request = Completer<void>();
    final accountCheck = Completer<bool>();
    final auth = _Auth()
      ..emailRequest = request
      ..emitSignIn = false;
    final container = await _open(
      tester,
      auth,
      reduceMotion: false,
      staffPasswordCheck: () => accountCheck.future,
    );
    final theme = container.read(themeModeProvider.notifier);
    theme.select(ThemeMode.light);
    await _signInExisting(tester, container);
    final pending = find.widgetWithText(FilledButton, 'Logging in…');
    expect(pending, findsOneWidget);
    expect(tester.widget<FilledButton>(pending).onPressed, isNull);
    expect(find.text('Connecting…'), findsNothing);
    expect(find.byType(AppStartupView), findsNothing);
    expect(auth.emailSignIns, 1);
    await tester.ensureVisible(pending);
    await captureAuthUi(tester, 'login-loading-light');
    theme.select(ThemeMode.dark);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await captureAuthUi(tester, 'login-loading-dark');
    await tester.pump(const Duration(milliseconds: 300));
    request.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(pending, findsOneWidget);
    expect(auth.emailSignIns, 1);
    expect(find.byType(ClientHomePage), findsNothing);

    auth.changes.add(auth.user);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AppStartupView), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
    await captureAuthUi(tester, 'session-loading-dark');
    theme.select(ThemeMode.light);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await captureAuthUi(tester, 'session-loading-light');
    accountCheck.complete(false);
    await tester.pumpAndSettle();
    expect(find.byType(ClientHomePage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
    await _close(tester, auth);
  });

  testWidgets('Google cancellation and resume restore only the active action', (
    tester,
  ) async {
    final auth = _Auth();
    final google = _Google()..pending = Completer<AuthCredential?>();
    final container = await _open(
      tester,
      auth,
      google: google,
      reduceMotion: false,
    );
    final router = container.read(appRouterProvider);
    final theme = container.read(themeModeProvider.notifier);
    theme.select(ThemeMode.light);
    router.goNamed(AppRoutes.login);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final googleIdle = find.widgetWithText(
      OutlinedButton,
      'Continue with Google',
    );
    final emailIdle = find.widgetWithText(FilledButton, 'Log in');
    final connecting = find.widgetWithText(OutlinedButton, 'Connecting…');
    await tester.ensureVisible(googleIdle);
    final size = tester.getSize(googleIdle);
    await tester.tap(googleIdle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.getSize(connecting), size);
    expect(tester.widget<FilledButton>(emailIdle).onPressed, isNull);
    expect(find.text('Logging in…'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await captureAuthUi(tester, 'google-loading-light');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    theme.select(ThemeMode.dark);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.getSize(connecting), size);
    expect(google.calls, 1);
    await captureAuthUi(tester, 'google-loading-dark');
    google.pending!.complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(googleIdle, findsOneWidget);
    expect(tester.widget<FilledButton>(emailIdle).onPressed, isNotNull);
    expect(auth.googleSignIns, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    router.goNamed(AppRoutes.signup);
    await tester.pumpAndSettle();
    final agreement = find.byKey(const Key('signup_agreement'));
    await tester.ensureVisible(agreement);
    await tester.tap(agreement);
    await tester.pumpAndSettle();
    google.pending = Completer<AuthCredential?>();
    await tester.ensureVisible(googleIdle);
    await tester.tap(googleIdle);
    await tester.pump();
    expect(connecting, findsOneWidget);
    expect(find.text('Creating account…'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create account'),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(milliseconds: 300));
    google.pending!.completeError(
      const AuthenticationFailure('Google is offline.'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Google is offline.'), findsOneWidget);
    expect(googleIdle, findsOneWidget);
    expect(google.calls, 2);

    google.pending = Completer<AuthCredential?>();
    await tester.ensureVisible(googleIdle);
    await tester.tap(googleIdle);
    await tester.pump();
    router.goNamed(AppRoutes.login);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(connecting, findsNothing);
    expect(tester.widget<FilledButton>(emailIdle).onPressed, isNull);
    // Disposal may precede the platform chooser's response.
    await _close(tester, auth);
    google.pending!.complete(null);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Sign-up preserves validated fields while a duplicate account fails',
    (tester) async {
      final auth = _Auth()..registrationRequest = Completer<void>();
      final container = await _open(tester, auth, reduceMotion: false);
      final theme = container.read(themeModeProvider.notifier);
      theme.select(ThemeMode.light);
      container.read(appRouterProvider).goNamed(AppRoutes.signup);
      await tester.pumpAndSettle();
      await _fill(tester);
      final agreement = find.byKey(const Key('signup_agreement'));
      await tester.ensureVisible(agreement);
      await tester.tap(agreement);
      await tester.pumpAndSettle();
      final idle = find.widgetWithText(FilledButton, 'Create account');
      final busy = find.widgetWithText(FilledButton, 'Creating account…');
      await tester.ensureVisible(idle);
      final size = tester.getSize(idle);
      await tester.tap(idle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getSize(busy), size);
      expect(tester.widget<FilledButton>(busy).onPressed, isNull);
      expect(find.text('Connecting…'), findsNothing);
      expect(auth.signUps, 1);
      await captureAuthUi(tester, 'signup-loading-light');
      theme.select(ThemeMode.dark);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await captureAuthUi(tester, 'signup-loading-dark');

      auth.registrationRequest!.completeError(
        FirebaseAuthException(code: 'email-already-in-use'),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Try logging in or resetting your password'),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(idle).onPressed, isNotNull);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller!
            .text,
        'client@example.com',
      );
      expect(tester.widget<CheckboxListTile>(agreement).value, isTrue);
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Verification delivery and OTP keep their own pending indicators',
    (tester) async {
      final auth = _Auth();
      final verification = _Verification(auth)
        ..cooldown = 0
        ..deliveryRequest = Completer<void>();
      final container = await _open(
        tester,
        auth,
        verification: verification,
        reduceMotion: false,
      );
      final theme = container.read(themeModeProvider.notifier);
      theme.select(ThemeMode.light);
      await auth.createUserWithEmailAndPassword(
        email: 'client@example.com',
        password: 'unused',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final sending = find.widgetWithText(TextButton, 'Sending…');
      final idle = find.widgetWithText(FilledButton, 'Verify email');
      final pending = find.widgetWithText(FilledButton, 'Verifying…');
      expect(sending, findsOneWidget);
      expect(tester.widget<FilledButton>(idle).onPressed, isNull);
      expect(pending, findsNothing);
      expect(verification.sends, 1);
      verification.deliveryRequest!.complete();
      await tester.pumpAndSettle();

      verification.deliveryRequest = Completer<void>();
      final resend = find.widgetWithText(TextButton, 'Resend code');
      await tester.ensureVisible(resend);
      final resendHeight = tester.getSize(resend).height;
      await tester.tap(resend);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getSize(sending).height, resendHeight);
      expect(tester.widget<TextButton>(sending).onPressed, isNull);
      expect(tester.widget<FilledButton>(idle).onPressed, isNull);
      await captureAuthUi(tester, 'resend-loading-light');
      theme.select(ThemeMode.dark);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await captureAuthUi(tester, 'resend-loading-dark');
      verification.failToSendCode = true;
      verification.deliveryRequest!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Email verification is unavailable.'), findsOneWidget);
      expect(sending, findsNothing);
      verification.failToSendCode = false;
      verification.cooldown = 47;
      await tester.ensureVisible(resend);
      await tester.tap(resend);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp(r'^Resend code in 4[0-7]s$')),
        findsOneWidget,
      );
      expect(verification.sends, 3);

      final field = find.byType(TextFormField);
      await tester.ensureVisible(field);
      await tester.enterText(field, '123456');
      await tester.ensureVisible(idle);
      final size = tester.getSize(idle);
      verification.verifyRequest = Completer<void>();
      await tester.tap(idle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getSize(pending), size);
      expect(
        tester
            .widget<VerificationCodeField>(find.byType(VerificationCodeField))
            .readOnly,
        isTrue,
      );
      expect(tester.widget<TextFormField>(field).controller!.text, '123456');
      expect(sending, findsNothing);
      expect(verification.verifyAttempts, 1);
      await captureAuthUi(tester, 'otp-loading-dark');
      theme.select(ThemeMode.light);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining(RegExp(r'^Resend code in 4[0-7]s$')),
        findsOneWidget,
      );
      await captureAuthUi(tester, 'otp-loading-light');
      verification.verifyRequest!.completeError(
        const AuthenticationFailure('That code has expired.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('That code has expired.'), findsOneWidget);
      expect(tester.widget<FilledButton>(idle).onPressed, isNotNull);
      expect(tester.widget<TextFormField>(field).controller!.text, '123456');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given Google password recovery, when it is reached, then it remains reachable without reopening startup",
    (tester) async {
      final auth = _Auth();
      final container = await _open(tester, auth);
      await _signInExisting(tester, container);
      final router = container.read(appRouterProvider);
      router.go('${AppRoutes.changeStaffPasswordPath}?recover=google');
      await tester.pumpAndSettle();
      expect(find.text('Change your temporary password'), findsOneWidget);
      expect(find.text('Checking your account…'), findsNothing);
      router.go(AppRoutes.changeStaffPasswordPath);
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given Google sign-in, when it checks the account, then it checks once and does not reopen startup",
    (tester) async {
      final auth = _Auth();
      var checks = 0;
      final container = await _open(
        tester,
        auth,
        staffPasswordCheck: () async {
          checks++;
          return false;
        },
      );
      container.read(appRouterProvider).go(AppRoutes.loginPath);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(checks, 1);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.text('Checking your account…'), findsNothing);
      expect(find.text('We couldn’t connect.'), findsNothing);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given an account service error after login, when it shows, then sign-out is still allowed",
    (tester) async {
      final auth = _Auth();
      final container = await _open(
        tester,
        auth,
        staffPasswordCheck: () async {
          throw StateError('Session endpoint unavailable');
        },
      );
      await _signInExisting(tester, container);
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t connect.'), findsOneWidget);
      expect(find.byType(ClientHomePage), findsNothing);
      await tester.tap(find.text('Use another account'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('welcome_carousel')), findsOneWidget);
      expect(auth.currentUser, isNull);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given an existing client and a privacy service failure, when they read the policy and retry, then the policy shows and retry works",
    (tester) async {
      final auth = _Auth();
      var available = false;
      final container = await _open(
        tester,
        auth,
        privacy: (_) async {
          if (!available) {
            throw FirebaseFunctionsException(
              code: 'unimplemented',
              message: 'Endpoint unavailable',
            );
          }
          return true;
        },
      );
      await _signInExisting(tester, container);
      await tester.pumpAndSettle();
      expect(
        find.text('The privacy service is temporarily unavailable.'),
        findsOneWidget,
      );
      expect(find.byType(ClientHomePage), findsNothing);

      await tester.tap(find.text('Read Privacy Policy'));
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);
      container.read(appRouterProvider).pop();
      await tester.pumpAndSettle();

      available = true;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given a stalled privacy check, when it times out and another account is used, then the timeout returns and another account can be used while retrying",
    (tester) async {
      final auth = _Auth()..emitSignOut = false;
      final pending = Completer<bool>();
      final container = await _open(
        tester,
        auth,
        privacy: (_) => pending.future,
      );
      await _signInExisting(tester, container);
      expect(
        find.text('Checking your privacy policy acceptance…'),
        findsOneWidget,
      );
      expect(find.text('Use another account'), findsOneWidget);
      await tester.pump(const Duration(seconds: 26));
      await tester.pumpAndSettle();
      expect(
        find.text('The privacy check took too long. Please try again.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(
        find.text('Checking your privacy policy acceptance…'),
        findsOneWidget,
      );
      await tester.tap(find.text('Use another account'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('welcome_carousel')), findsOneWidget);
      expect(auth.currentUser, isNull);

      pending.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsNothing);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given an existing client, when they retry saving consent, then they can save without reviewing it again",
    (tester) async {
      final auth = _Auth();
      var attempts = 0;
      var saved = false;
      final saving = Completer<void>();
      final container = await _open(
        tester,
        auth,
        privacy: (data) async {
          if (data['action'] == 'status') return saved;
          expect(data.containsKey('age'), isFalse);
          expect(data['terms_accepted'], isTrue);
          expect(data['privacy_policy_accepted'], isTrue);
          attempts++;
          if (attempts == 1) {
            await saving.future;
            throw StateError('Consent save unavailable');
          }
          saved = true;
          return saved;
        },
      );
      await _signInExisting(tester, container);
      await tester.pumpAndSettle();
      expect(find.text('Complete registration'), findsOneWidget);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Agree and continue'));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Saving…'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Use another account'),
            )
            .onPressed,
        isNull,
      );
      saving.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save your agreement. Please try again.'),
        findsOneWidget,
      );
      expect(find.byType(ClientHomePage), findsNothing);
      await tester.tap(find.text('Agree and continue'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(attempts, 2);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given the privacy policy, when the user reads it before signup and OTP verification, then it is readable",
    (tester) async {
      final auth = _Auth();
      final container = await _open(tester, auth);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.privacyPolicy);
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);

      await auth.createUserWithEmailAndPassword(
        email: 'client@example.com',
        password: 'Password!12',
      );
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);

      router.go(AppRoutes.clientHome);
      await tester.pumpAndSettle();
      expect(find.text('Verify your email'), findsOneWidget);
      router.goNamed(AppRoutes.privacyPolicy);
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given the Login page, when the user opens branded signup, then the signup page has consistent mobile fields",
    (tester) async {
      final auth = _Auth();
      final container = await _open(tester, auth);
      container.read(appRouterProvider).go(AppRoutes.loginPath);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Sign up'));
      await tester.tap(find.widgetWithText(TextButton, 'Sign up'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      expect(
        find.bySemanticsLabel('FitNep, Your Health Partner'),
        findsOneWidget,
      );
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(4));
      await captureAuthUi(tester, 'signup-top');
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Create account'),
      );
      await tester.pumpAndSettle();
      await captureAuthUi(tester, 'signup-bottom');
      expect(tester.takeException(), isNull);
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Signup compacts its logo without moving the mountains during navigation',
    (tester) async {
      final auth = _Auth();
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final container = await _open(tester, auth, reduceMotion: false);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.login);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      final artwork = find.byKey(const ValueKey(AppAssets.himalayaLight));
      final wordmark = find.byType(FitNepWordmark);
      final originalArt = tester.getRect(artwork);
      final originalLogo = tester.widget<FitNepWordmark>(wordmark).width;
      unawaited(router.pushNamed<void>(AppRoutes.signup));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      final signup = find.byType(SignupPage);
      final signupArt = find.descendant(of: signup, matching: artwork);
      final signupLogo = find.descendant(of: signup, matching: wordmark);
      expect(tester.getRect(signupArt), originalArt);
      expect(
        tester.widget<FitNepWordmark>(signupLogo).width,
        inExclusiveRange(100, originalLogo),
      );
      await tester.pump(const Duration(milliseconds: 320));
      expect(tester.getRect(signupArt), originalArt);
      expect(tester.widget<FitNepWordmark>(signupLogo).width, 100);
      expect(
        find.descendant(
          of: signupLogo,
          matching: find.text('Your Health Partner'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Sign up to create your FitNep account.'),
        findsOneWidget,
      );
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Compact signup scrolls to errors and keeps password feedback and focus across themes',
    (tester) async {
      final auth = _Auth();
      final container = await _open(tester, auth);
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetViewInsets);
      container.read(appRouterProvider).goNamed(AppRoutes.signup);
      await tester.pumpAndSettle();
      final create = find.widgetWithText(FilledButton, 'Create account');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      expect(fields.first.hitTestable(), findsOneWidget);
      expect(find.text('Enter your name.'), findsOneWidget);
      expect(auth.signUps, 0);
      expect(
        tester
            .widget<CheckboxListTile>(find.byKey(const Key('signup_agreement')))
            .value,
        isFalse,
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 210);
      await tester.pump();
      await tester.ensureVisible(fields.at(2));
      await tester.enterText(fields.at(2), '1234567');
      await tester.pump();
      expect(find.text('At least 8 characters'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked_rounded), findsOneWidget);
      await tester.enterText(fields.at(2), '12345678');
      await tester.ensureVisible(fields.at(3));
      await tester.enterText(fields.at(3), '12345678');
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsNWidgets(2));
      expect(find.text('Passwords match'), findsOneWidget);

      final confirm = find.descendant(
        of: fields.at(3),
        matching: find.byType(EditableText),
      );
      final focus = tester.widget<EditableText>(confirm).focusNode;
      expect(focus.hasFocus, isTrue);
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(confirm).focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
      expect(tester.widget<EditableText>(confirm).controller.text, '12345678');
      expect(
        find.byKey(const ValueKey(AppAssets.himalayaDark)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given mismatched signup passwords, when the user submits, then account creation is prevented",
    (tester) async {
      final auth = _Auth();
      final container = await _open(tester, auth);
      container.read(appRouterProvider).go(AppRoutes.signupPath);
      await tester.pumpAndSettle();
      await _fill(tester, confirmation: 'Different!12');
      final continueButton = find.widgetWithText(
        FilledButton,
        'Create account',
      );
      await tester.ensureVisible(continueButton);
      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match.'), findsOneWidget);
      expect(auth.signUps, 0);
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Leaving verification during code delivery safely discards the response',
    (tester) async {
      final auth = _Auth();
      final request = Completer<void>();
      final verification = _Verification(auth)..deliveryRequest = request;
      await _open(tester, auth, verification: verification);
      await auth.createUserWithEmailAndPassword(
        email: 'client@example.com',
        password: 'unused',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(verification.sends, 1);
      expect(find.widgetWithText(TextButton, 'Sending…'), findsOneWidget);

      await _close(tester, auth);
      request.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given code delivery fails, when signup continues, then signup can use a verification link",
    (tester) async {
      final auth = _Auth();
      final verification = _Verification(auth)
        ..failToSendCode = true
        ..linkOpened = false;
      final container = await _open(tester, auth, verification: verification);
      container.read(appRouterProvider).go(AppRoutes.signupPath);
      await tester.pumpAndSettle();
      await _fill(tester);
      await _createAccount(tester);
      expect(
        find.text("We've sent a 6-digit verification code to"),
        findsNothing,
      );
      expect(find.text('Send verification email'), findsOneWidget);
      final fallback = find.text('Send a verification link instead');
      await tester.enterText(find.byType(TextFormField), '1');
      await tester.pumpAndSettle();
      expect(fallback, findsOneWidget);
      await tester.ensureVisible(fallback);
      verification.linkRequest = Completer<void>();
      await tester.tap(fallback);
      await tester.pump();
      expect(find.widgetWithText(TextButton, 'Sending…'), findsOneWidget);
      expect(find.text('Verifying…'), findsNothing);
      expect(find.text('Verify email'), findsOneWidget);
      verification.linkRequest!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('client@example.com'), findsOneWidget);
      expect(find.text('Resend link in 60s'), findsOneWidget);
      expect(verification.linkSends, 1);
      await captureAuthUi(tester, 'verify-email-link');
      final verify = find.text('I verified my email');
      await tester.ensureVisible(verify);
      verification.verifyRequest = Completer<void>();
      await tester.tap(verify);
      await tester.pump();
      expect(find.widgetWithText(FilledButton, 'Verifying…'), findsOneWidget);
      expect(find.text('Sending…'), findsNothing);
      verification.verifyRequest!.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('Open the verification link in your email, then try again.'),
        findsOneWidget,
      );
      expect(auth.currentUser?.emailVerified, isFalse);
      verification.linkOpened = true;
      await tester.ensureVisible(verify);
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(find.text('A little about you'), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Verification keeps one editable code across paste, keyboard edits, and theme changes',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final auth = _Auth();
      final verification = _Verification(auth);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetViewInsets);
      final container = await _open(tester, auth, verification: verification);
      tester.view.physicalSize = const Size(320, 640);
      final email = '${List.filled(60, 'w').join()}@example.com';
      await auth.createUserWithEmailAndPassword(
        email: email,
        password: 'unused',
      );
      await tester.pumpAndSettle();
      expect(find.text(email), findsOneWidget);
      final codeSemantics = find.bySemanticsLabel('Verification code');
      expect(codeSemantics, findsOneWidget);
      expect(
        tester.getSemantics(codeSemantics),
        isSemantics(isTextField: true, maxValueLength: 6),
      );
      expect(
        find.byKey(const ValueKey(AppAssets.himalayaLight)),
        findsOneWidget,
      );

      final field = find.byType(TextFormField);
      final editable = find.byType(EditableText);
      expect(editable, findsOneWidget);
      expect(
        tester.widget<EditableText>(editable).keyboardType,
        TextInputType.number,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).autofillHints,
        contains(AutofillHints.oneTimeCode),
      );
      final controller = tester.widget<EditableText>(editable).controller;
      await tester.ensureVisible(field);
      await tester.enterText(field, '1x2');
      expect(controller.text, '12');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(verification.verifyAttempts, 0);
      expect(
        find.text('Enter the 6-digit code from your email.'),
        findsOneWidget,
      );

      await tester.ensureVisible(field);
      await tester.showKeyboard(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      await tester.ensureVisible(field);
      final focus = tester.widget<EditableText>(editable).focusNode;
      expect(tester.testTextInput.isVisible, isTrue);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        return switch (call.method) {
          'Clipboard.getData' => {'text': '123 456'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester
          .state<EditableTextState>(editable)
          .pasteText(SelectionChangedCause.toolbar);
      await tester.pumpAndSettle();
      expect(controller.text, '123456');
      for (final digit in '123456'.split('')) {
        expect(find.text(digit), findsOneWidget);
      }
      expect(verification.verifyAttempts, 0);

      final row = tester.getRect(field);
      expect(row.left, greaterThan(0));
      expect(row.right, lessThan(320));
      await tester.tapAt(Offset(row.left + row.width / 2, row.center.dy));
      await tester.pump();
      expect(controller.selection.baseOffset, 3);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(controller.text, '12456');
      expect(controller.selection.baseOffset, 2);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '123456',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pumpAndSettle();
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(AppAssets.himalayaDark)),
        findsOneWidget,
      );
      expect(tester.widget<EditableText>(editable).focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
      expect(controller.text, '123456');
      expect(controller.selection.baseOffset, 3);
      expect(field.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(FitNepWordmark),
          matching: find.text('Your Health Partner'),
        ),
        findsOneWidget,
      );
      await captureAuthUi(tester, 'verify-email-compact-dark');
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Incorrect OTP keeps the error readable and skips the shake with reduced motion',
    (tester) async {
      final auth = _Auth();
      final verification = _Verification(auth);
      await _open(
        tester,
        auth,
        verification: verification,
        reduceMotion: false,
      );
      await auth.createUserWithEmailAndPassword(
        email: 'client@example.com',
        password: 'unused',
      );
      await tester.pumpAndSettle();

      final field = find.byType(TextFormField);
      final error = find.text('That code is incorrect. Please try again.');
      await tester.ensureVisible(field);
      await tester.enterText(field, '654321');
      await tester.pumpAndSettle();
      final rest = tester.getTopLeft(field).dx;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final displacement = (tester.getTopLeft(field).dx - rest).abs();
      expect(displacement, inExclusiveRange(3.0, 5.0));
      expect(error, findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(field).dx, rest);

      useReducedMotion(tester);
      await tester.enterText(field, '111111');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.getTopLeft(field).dx, rest);
      expect(error, findsOneWidget);
      expect(verification.verifyAttempts, 2);
      expect(tester.takeException(), isNull);
      await _close(tester, auth);
    },
  );

  testWidgets(
    'Verification uses the delivery cooldown and retains the code after a network error',
    (tester) async {
      final auth = _Auth();
      final verification = _Verification(auth)
        ..cooldown = 1
        ..failToVerifyCode = true;
      await _open(
        tester,
        auth,
        verification: verification,
        reduceMotion: false,
      );
      await auth.createUserWithEmailAndPassword(
        email: 'client@example.com',
        password: 'unused',
      );
      await tester.pumpAndSettle();
      expect(find.text('Resend code in 1s'), findsOneWidget);
      expect(find.text('Resend code'), findsNothing);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 1)),
      );
      await tester.pump(const Duration(seconds: 1));
      final resend = find.text('Resend code');
      expect(resend, findsOneWidget);
      await tester.ensureVisible(resend);
      await tester.tap(resend);
      await tester.pumpAndSettle();
      expect(verification.sends, 2);
      expect(find.text('Resend code in 1s'), findsOneWidget);

      final field = find.byType(TextFormField);
      await tester.ensureVisible(field);
      await tester.enterText(field, '123456');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Check your connection and try again.'), findsOneWidget);
      expect(find.text('Email verified!'), findsNothing);
      expect(tester.widget<TextFormField>(field).controller!.text, '123456');
      expect(verification.verifyAttempts, 1);

      verification.failToVerifyCode = false;
      final refresh = auth.verifiedAuthRefresh = Completer<void>();
      final verify = find.widgetWithText(FilledButton, 'Verify email');
      await tester.ensureVisible(verify);
      await tester.tap(verify);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(verification.verifyAttempts, 2);
      expect(auth.currentUser?.emailVerified, isTrue);
      expect(find.text('Email verified!'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(
        find.text('Your FitNep account has been successfully verified.'),
        findsOneWidget,
      );
      expect(find.text('Verify your email'), findsNothing);
      await captureAuthUi(tester, 'verify-email-success');
      refresh.complete();
      await tester.pumpAndSettle();
      expect(find.text('A little about you'), findsOneWidget);
      await _close(tester, auth);
    },
  );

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

  testWidgets(
    "Given the Google signup prompt, when the user cancels and then succeeds, then signup stays usable and success enters the app",
    (tester) async {
      final auth = _Auth();
      final google = _Google()..cancel = true;
      final container = await _open(
        tester,
        auth,
        google: google,
        newGoogleAccount: true,
      );
      container.read(appRouterProvider).go(AppRoutes.signupPath);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('signup_agreement')));
      await tester.tap(find.byKey(const Key('signup_agreement')));
      await tester.ensureVisible(find.text('Continue with Google'));
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      expect(auth.googleSignIns, 0);
      google.cancel = false;
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(auth.googleSignIns, 1);
      expect(find.text('A little about you'), findsOneWidget);
      expect(find.text('Verify your email'), findsNothing);
      await _close(tester, auth);
    },
  );
}
