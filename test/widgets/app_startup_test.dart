import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/view/app.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/signed_out_auth.dart';

void main() {
  testWidgets(
    'startup failure stays retryable and opens the app after recovery',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) async {
              attempts++;
              if (attempts == 1) throw StateError('Test connection failure');
            }),
          ],
          child: const FitNepApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t connect.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Learn about FitNEP'), findsOneWidget);
      expect(attempts, 2);
    },
  );

  testWidgets('startup does not expose app routes before Firebase is ready', (
    tester,
  ) async {
    final ready = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          offlineHostedSessionOverride,
          firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
          firebaseInitializationProvider.overrideWith((ref) => ready.future),
        ],
        child: const FitNepApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byType(FitNepWordmark), findsOneWidget);
    final logo = tester.widget<Image>(find.byType(Image));
    expect((logo.image as AssetImage).assetName, FitNepWordmark.assetPath);
    expect(logo.width! / logo.height!, closeTo(641 / 615, 0.001));
    expect(find.text('Learn about FitNEP'), findsNothing);
    ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('Learn about FitNEP'), findsOneWidget);
  });

  testWidgets('branded startup fits a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final ready = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          offlineHostedSessionOverride,
          firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
          firebaseInitializationProvider.overrideWith((ref) => ready.future),
        ],
        child: const FitNepApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(FitNepWordmark), findsOneWidget);
    expect(tester.takeException(), isNull);
    ready.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('welcome navigation works on a small screen with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          offlineHostedSessionOverride,
          firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
          firebaseInitializationProvider.overrideWith((ref) async {}),
        ],
        child: const FitNepApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Learn about FitNEP'));
    await tester.tap(find.text('Learn about FitNEP'));
    await tester.pumpAndSettle();
    expect(find.text('About FitNEP'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Back to welcome'));
    await tester.tap(find.text('Back to welcome'));
    await tester.pumpAndSettle();
    expect(find.text('Learn about FitNEP'), findsOneWidget);
  });

  testWidgets(
    'welcome swipes, advances, and opens signup and login with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) async {}),
          ],
          child: const FitNepApp(),
        ),
      );
      await tester.pumpAndSettle();
      final carousel = find.byKey(const Key('welcome_carousel'));
      void expectSlide(IconData icon, String title, String description) {
        final viewport = tester.getRect(carousel);
        final illustration = tester.getRect(find.byIcon(icon));
        final headline = tester.getRect(find.text(title));
        final body = tester.getRect(find.text(description));

        expect(illustration.bottom, lessThan(headline.top));
        expect(headline.bottom, lessThan(body.top));
        for (final rect in [illustration, headline, body]) {
          expect(rect.left, greaterThan(viewport.left));
          expect(rect.right, lessThan(viewport.right));
        }
      }

      expect(find.text('1:1 NUTRITION SUPPORT'), findsOneWidget);
      expect(find.text('HERE’S HOW IT WORKS'), findsOneWidget);
      expectSlide(
        Icons.assignment_outlined,
        'FILL OUT A NO-PRESSURE APPLICATION',
        'Share a bit about your goals, challenges, lifestyle, and what you’re looking for in a coach.',
      );
      await tester.tap(find.byTooltip('Use dark theme'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Use light theme'), findsOneWidget);
      expectSlide(
        Icons.assignment_outlined,
        'FILL OUT A NO-PRESSURE APPLICATION',
        'Share a bit about your goals, challenges, lifestyle, and what you’re looking for in a coach.',
      );
      await tester.drag(carousel, const Offset(-280, 0));
      await tester.pumpAndSettle();
      expectSlide(
        Icons.handshake_outlined,
        'GET MATCHED WITH THE RIGHT COACH',
        'Choose a coach — or Kate will help match you based on your needs, communication style, and season of life.',
      );
      await tester.tap(find.byKey(const Key('welcome_next_button')));
      await tester.pumpAndSettle();
      expectSlide(
        Icons.route_outlined,
        'WE BUILD AN APPROACH THAT FITS YOUR REAL LIFE',
        'Once we kick things off, your coach gets to know you as an individual, builds your custom nutrition roadmap, and coaching begins.',
      );
      expect(find.text('APPLY FOR COACHING'), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome_next_button')));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      await tester.ensureVisible(find.text('Back'));
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('APPLY FOR COACHING'), findsOneWidget);
      await tester.drag(carousel, const Offset(280, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('welcome_skip_button')));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('welcome_login_button')));
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
