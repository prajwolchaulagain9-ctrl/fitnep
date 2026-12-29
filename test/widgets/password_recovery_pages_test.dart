import '../support/offline_hosted_session.dart';

import 'package:fitnep/repo/authentication/registration_privacy.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/repo/authentication/password_recovery_service.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fitnep/widgets/password_form_field.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/signed_out_auth.dart';
import '../support/reduced_motion.dart';
import '../support/auth_ui_capture.dart';

class _UnusedAuth extends Fake implements FirebaseAuth {}

class _Recovery extends PasswordRecoveryService {
  _Recovery() : super(_UnusedAuth());
  RecoveryFailure? error;
  Completer<void>? pending;
  Completer<void>? verifyPending;
  int requests = 0;
  int resets = 0;
  int signOuts = 0;
  String? password;
  final verifiedCodes = <String>[];
  List<String>? requirements = const ['At least 9 characters', 'a number'];

  @override
  Future<void> request(String email) async {
    requests++;
    if (pending != null) await pending!.future;
    if (error != null) throw error!;
  }

  @override
  Future<String> verify(String code) async {
    verifiedCodes.add(code);
    await verifyPending?.future;
    if (error != null) throw error!;
    return 'client@example.com';
  }

  @override
  Future<List<String>?> passwordRequirements() async => requirements;

  @override
  Future<void> confirm(String code, String newPassword) async {
    resets++;
    if (pending != null) await pending!.future;
    if (error != null) throw error!;
    password = newPassword;
  }

  @override
  Future<void> clearLocalSession() async {
    signOuts++;
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Recovery recovery,
  String route,
) async {
  if (const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
    await tester.runAsync(loadAuthCaptureFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        offlineHostedSessionOverride,
        registrationAcceptedProvider.overrideWith((ref, uid) async => true),
        firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        passwordRecoveryProvider.overrideWithValue(recovery),
      ],
      child: authCaptureBoundary(const FitNepApp()),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(FitNepApp)),
  );
  container.read(appRouterProvider).go(route);
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'Reset verification and update keep the form visible while pending',
    (tester) async {
      final recovery = _Recovery()..verifyPending = Completer<void>();
      final container = await _open(
        tester,
        recovery,
        AppRoutes.resetPasswordPath,
      );
      final theme = container.read(themeModeProvider.notifier);
      theme.select(ThemeMode.light);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'valid_code');
      final verifyIdle = find.widgetWithText(FilledButton, 'Continue');
      final verifying = find.widgetWithText(FilledButton, 'Verifying…');
      await tester.ensureVisible(verifyIdle);
      final verifySize = tester.getSize(verifyIdle);
      await tester.tap(verifyIdle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(verifying), verifySize);
      expect(tester.widget<FilledButton>(verifying).onPressed, isNull);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'valid_code',
      );
      expect(recovery.verifiedCodes, ['valid_code']);
      recovery.verifyPending!.complete();
      await tester.pumpAndSettle();

      recovery.pending = Completer<void>();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Stronger!12');
      await tester.enterText(fields.at(1), 'Stronger!12');
      await tester.pumpAndSettle();
      final idle = find.widgetWithText(FilledButton, 'Update password');
      final busy = find.widgetWithText(FilledButton, 'Updating password…');
      await tester.ensureVisible(idle);
      final size = tester.getSize(idle);
      await tester.tap(idle);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getSize(busy), size);
      expect(tester.widget<FilledButton>(busy).onPressed, isNull);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(recovery.resets, 1);
      await captureAuthUi(tester, 'reset-loading-light');
      theme.select(ThemeMode.dark);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await captureAuthUi(tester, 'reset-loading-dark');
      recovery.pending!.completeError(
        const RecoveryFailure('Check your connection and try again.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Check your connection and try again.'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(fields.first).controller!.text,
        'Stronger!12',
      );
      expect(tester.widget<FilledButton>(idle).onPressed, isNotNull);
      recovery.pending = null;
      await tester.ensureVisible(idle);
      await tester.tap(idle);
      await tester.pumpAndSettle();
      expect(find.text('Password updated'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    "Given a cold recovery link, when it opens before Firebase is ready, then it opens without waiting for Firebase",
    (tester) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          'fitnep://auth/forgot-password';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      final ready = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            registrationAcceptedProvider.overrideWith((ref, uid) async => true),
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) => ready.future),
          ],
          child: const FitNepApp(),
        ),
      );
      await tester.pump();
      expect(find.text('Send reset link'), findsOneWidget);
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('Send reset link'), findsOneWidget);
    },
  );
  testWidgets(
    "Given a successful password reset, when cleanup fails, then sign-out is retried without replaying the reset",
    (tester) async {
      final recovery = _Recovery();
      await _open(
        tester,
        recovery,
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      recovery.error = const RecoveryFailure(
        'Finish signing out.',
        passwordUpdated: true,
      );
      await tester.enterText(find.byType(TextFormField).at(0), 'Stronger!12');
      await tester.enterText(find.byType(TextFormField).at(1), 'Stronger!12');
      await tester.ensureVisible(find.text('Update password'));
      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      expect(find.text('Password updated'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('Back to login'), findsNothing);
      await tester.tap(find.text('Finish signing out'));
      await tester.pumpAndSettle();
      expect(recovery.resets, 1);
      expect(recovery.signOuts, 1);
      expect(find.text('Back to login'), findsOneWidget);
    },
  );
  testWidgets(
    "Given a signed-out visitor, when recovery routes open before Firebase is ready, then they open",
    (tester) async {
      final ready = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            registrationAcceptedProvider.overrideWith((ref, uid) async => true),
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) => ready.future),
          ],
          child: const FitNepApp(),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FitNepApp)),
      );
      container.read(appRouterProvider).go(AppRoutes.forgotPasswordPath);
      await tester.pump();
      expect(find.text('Send reset link'), findsOneWidget);
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('Send reset link'), findsOneWidget);
    },
  );

  testWidgets(
    "Given an invalid email, when the user submits and taps repeatedly, then submission is blocked and only one request is sent",
    (tester) async {
      final recovery = _Recovery()..pending = Completer<void>();
      await _open(tester, recovery, AppRoutes.forgotPasswordPath);
      await tester.tap(find.text('Send reset link'));
      await tester.pumpAndSettle();
      expect(recovery.requests, 0);
      await tester.enterText(find.byType(TextFormField), 'client@example.com');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Send reset link'));
      await tester.tap(find.text('Send reset link'));
      await tester.pump();
      await tester.tap(find.text('Sending…'));
      expect(recovery.requests, 1);
      recovery.pending!.complete();
      await tester.pumpAndSettle();
      expect(
        find.text(PasswordRecoveryService.requestConfirmation),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given delivery fails, when the error shows, then retry is offered and a successful retry confirms",
    (tester) async {
      final recovery = _Recovery()
        ..error = const RecoveryFailure('Check your connection and try again.');
      await _open(tester, recovery, AppRoutes.forgotPasswordPath);
      await tester.enterText(find.byType(TextFormField), 'client@example.com');
      await tester.tap(find.text('Send reset link'));
      await tester.pumpAndSettle();
      expect(find.text('Check your connection and try again.'), findsOneWidget);
      recovery.error = null;
      await tester.tap(find.text('Send reset link'));
      await tester.pumpAndSettle();
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('client@example.com'), findsNothing);
      expect(find.textContaining('Resend'), findsNothing);
      await tester.tap(find.text('Try another email'));
      await tester.pumpAndSettle();
      expect(find.text('Forgot your password?'), findsOneWidget);
      final input = tester.widget<TextFormField>(find.byType(TextFormField));
      expect(input.controller!.text, isEmpty);
      useReducedMotion(tester);
      await tester.ensureVisible(find.text('Back to login'));
      await tester.tap(find.text('Back to login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    },
  );

  testWidgets(
    "Given the reset form, when the passwords match, then it validates them, clears secrets, and returns to login",
    (tester) async {
      final recovery = _Recovery();
      await _open(
        tester,
        recovery,
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '  Stronger!12  ');
      await tester.enterText(fields.at(1), 'wrong');
      await tester.ensureVisible(find.text('Update password'));
      await tester.tap(find.text('Update password'));
      await tester.pump();
      expect(recovery.resets, 0);
      expect(find.text('Your passwords do not match.'), findsOneWidget);
      await tester.enterText(fields.at(1), '  Stronger!12  ');
      await tester.pumpAndSettle();
      expect(find.text('Passwords match'), findsOneWidget);
      expect(find.text('Your passwords do not match.'), findsNothing);
      await tester.ensureVisible(find.text('Update password'));
      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      expect(recovery.password, '  Stronger!12  ');
      expect(find.text('Password updated'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(
        find.text('Your password has been changed successfully.'),
        findsOneWidget,
      );
      expect(find.byType(TextFormField), findsNothing);
      useReducedMotion(tester);
      await tester.tap(find.text('Back to login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    },
  );

  testWidgets(
    "Given an expired recovery link, when it opens, then a fresh request is offered and no password form shows",
    (tester) async {
      final recovery = _Recovery()
        ..error = const RecoveryFailure('Link expired.', invalidLink: true);
      await _open(
        tester,
        recovery,
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      expect(find.byType(PasswordFormField), findsNothing);
      await tester.tap(find.text('Request a new reset link'));
      await tester.pumpAndSettle();
      expect(find.text('Send reset link'), findsOneWidget);
    },
  );

  testWidgets(
    "Given the password field, when the user leaves and returns, then password visibility resets",
    (tester) async {
      final container = await _open(
        tester,
        _Recovery(),
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      await tester.tap(find.byTooltip('Show new password'));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).obscureText,
        isFalse,
      );
      container.read(appRouterProvider).go(AppRoutes.forgotPasswordPath);
      await tester.pumpAndSettle();
      container
          .read(appRouterProvider)
          .go('/reset-password?mode=resetPassword&oobCode=valid_code');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).obscureText,
        isTrue,
      );
    },
  );

  testWidgets(
    'Recovery accepts the emailed link or its action code and keeps the form behind verification',
    (tester) async {
      final recovery = _Recovery();
      final container = await _open(
        tester,
        recovery,
        AppRoutes.forgotPasswordPath,
      );
      await tester.enterText(find.byType(TextFormField), 'client@example.com');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final useLink = find.text('Use a reset link');
      await tester.ensureVisible(useLink);
      await tester.tap(useLink);
      await tester.pumpAndSettle();

      for (final input in [
        'https://example.com/action?mode=resetPassword&oobCode=valid_code',
        'valid_code',
      ]) {
        expect(find.byType(PasswordFormField), findsNothing);
        await tester.enterText(find.byType(TextField), input);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Create a new password'), findsOneWidget);
        expect(find.byType(PasswordFormField), findsNWidgets(2));
        expect(find.text('At least 9 characters, a number.'), findsOneWidget);
        container.read(appRouterProvider).go(AppRoutes.forgotPasswordPath);
        await tester.pumpAndSettle();
        container.read(appRouterProvider).go(AppRoutes.resetPasswordPath);
        await tester.pumpAndSettle();
      }
      expect(recovery.verifiedCodes, ['valid_code', 'valid_code']);
      expect(recovery.resets, 0);
    },
  );

  testWidgets('A non-recovery deep link never reaches reset verification', (
    tester,
  ) async {
    final recovery = _Recovery();
    await _open(
      tester,
      recovery,
      '/reset-password?mode=verifyEmail&oobCode=valid_code',
    );
    expect(recovery.verifiedCodes, isEmpty);
    expect(find.byType(PasswordFormField), findsNothing);
    expect(
      find.text('Use the password reset link from your email.'),
      findsOneWidget,
    );
    expect(find.text('Request a new reset link'), findsOneWidget);
  });

  testWidgets(
    'Link verification and password updates are retryable after network failures',
    (tester) async {
      const networkError = RecoveryFailure(
        'Check your connection and try again.',
      );
      final recovery = _Recovery()
        ..error = networkError
        ..requirements = null;
      await _open(
        tester,
        recovery,
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      expect(find.byType(PasswordFormField), findsNothing);
      expect(find.text(networkError.message), findsOneWidget);
      recovery.error = null;
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Create a new password'), findsOneWidget);

      recovery.error = networkError;
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'Stronger!12');
      await tester.enterText(fields.last, 'Stronger!12');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text(networkError.message), findsOneWidget);
      expect(find.text('Password updated'), findsNothing);
      expect(
        tester.widget<TextFormField>(fields.first).controller!.text,
        'Stronger!12',
      );
      recovery.error = null;
      final update = find.text('Update password');
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();
      expect(find.text('Password updated'), findsOneWidget);
      expect(recovery.password, 'Stronger!12');
    },
  );

  testWidgets(
    'The reset form preserves focus and accessible feedback in both themes at 320 px',
    (tester) async {
      useReducedMotion(tester);
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final container = await _open(
        tester,
        _Recovery(),
        '/reset-password?mode=resetPassword&oobCode=valid_code',
      );
      expect(
        find.byKey(const ValueKey(AppAssets.himalayaLight)),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('FitNep, Your Health Partner'),
        findsOneWidget,
      );
      final fields = find.byType(TextFormField);
      await tester.ensureVisible(fields.first);
      await tester.enterText(fields.first, 'Stronger!12');
      await tester.ensureVisible(fields.last);
      await tester.enterText(fields.last, 'Stronger!12');
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      await tester.ensureVisible(fields.last);
      final editable = find.byType(EditableText).last;
      final focus = tester.widget<EditableText>(editable).focusNode;
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(AppAssets.himalayaDark)),
        findsOneWidget,
      );
      expect(tester.widget<EditableText>(editable).focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
      expect(
        tester.widget<EditableText>(editable).controller.text,
        'Stronger!12',
      );
      final feedback = find.text('Passwords match');
      await tester.ensureVisible(feedback);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(feedback), isSemantics(isLiveRegion: true));
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    "Given password recovery on a small screen with keyboard and larger text, when it opens, then it stays usable",
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(tester, _Recovery(), AppRoutes.forgotPasswordPath);
      await tester.enterText(find.byType(TextFormField), 'client@example.com');
      await tester.ensureVisible(find.text('Send reset link'));
      await tester.tap(find.text('Send reset link'));
      await tester.pumpAndSettle();
      expect(find.text('Check your email'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
