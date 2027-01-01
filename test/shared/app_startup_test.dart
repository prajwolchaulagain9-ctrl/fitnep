import '../support/offline_hosted_session.dart';

import 'package:fitnep/app.dart';
import 'package:fitnep/authentication/screens/login_page.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/signed_out_auth.dart';

void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await inter.load();
  });

  // The welcome page needs no server, so a visitor must not meet an error page
  // before signing in.
  testWidgets(
    "Given startup fails, when a signed-out visitor opens the welcome screen, then startup failure does not block it",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) async {
              throw StateError('Test connection failure');
            }),
          ],
          child: const FitNepApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t connect.'), findsNothing);
      expect(find.text('Learn about FitNep'), findsOneWidget);

      // Skip is for people who already have an account.
      final skip = find.byKey(const Key('welcome_skip_button'));
      await tester.ensureVisible(skip);
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    },
  );
}
