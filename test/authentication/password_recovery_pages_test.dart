import '../support/offline_hosted_session.dart';

import 'package:fitnep/authentication/data/registration_privacy.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/app.dart';
import 'package:fitnep/authentication/screens/login_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/authentication/data/password_recovery_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

  // Spaces are part of a password, so it is sent exactly as typed. The fields
  // are cleared so that it does not stay on screen.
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
}
