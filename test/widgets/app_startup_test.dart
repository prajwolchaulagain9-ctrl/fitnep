import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/main.dart' as app;
import 'package:fitnep/view/app.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/signed_out_auth.dart';

void main() {
  for (final (mode, deviceBrightness, appBrightness) in [
    (ThemeMode.dark, Brightness.light, Brightness.dark),
    (ThemeMode.light, Brightness.dark, Brightness.light),
  ]) {
    testWidgets('first startup frame uses saved ${mode.name} mode', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'fitnep_theme_mode': mode.name,
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.platformDispatcher.platformBrightnessTestValue = deviceBrightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      final ready = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
            firebaseInitializationProvider.overrideWith((ref) => ready.future),
          ],
          child: await app.prepareApp(),
        ),
      );

      expect(
        Theme.of(tester.element(find.byType(FitNepWordmark))).brightness,
        appBrightness,
      );
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('Learn about FitNep'), findsOneWidget);
    });
  }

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
      expect(find.text('Learn about FitNep'), findsOneWidget);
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
    expect(find.text('Learn about FitNep'), findsNothing);
    ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('Learn about FitNep'), findsOneWidget);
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
    await tester.ensureVisible(find.text('Learn about FitNep'));
    await tester.tap(find.text('Learn about FitNep'));
    await tester.pumpAndSettle();
    expect(find.text('About FitNep'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Back to welcome'));
    await tester.tap(find.text('Back to welcome'));
    await tester.pumpAndSettle();
    expect(find.text('Learn about FitNep'), findsOneWidget);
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

      expect(find.text('Personal nutrition support'), findsOneWidget);
      expect(find.text('Here’s how it works'), findsOneWidget);
      expectSlide(
        Icons.inventory_2_outlined,
        'Choose a nutrition package',
        'Pick the package that suits your goals and pay in NPR. Our team '
            'verifies your payment before your programme begins.',
      );
      await tester.tap(find.byTooltip('Use dark theme'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Use light theme'), findsOneWidget);
      expectSlide(
        Icons.inventory_2_outlined,
        'Choose a nutrition package',
        'Pick the package that suits your goals and pay in NPR. Our team '
            'verifies your payment before your programme begins.',
      );
      await tester.drag(carousel, const Offset(-280, 0));
      await tester.pumpAndSettle();
      expectSlide(
        Icons.assignment_outlined,
        'Share your health details',
        'Complete a health intake about your goals, routine, medical history '
            'and food preferences, then meet your dietitian for a consultation.',
      );
      await tester.tap(find.byKey(const Key('welcome_next_button')));
      await tester.pumpAndSettle();
      expectSlide(
        Icons.restaurant_menu_rounded,
        'Get a plan made for you',
        'Your FitNep dietitian prepares a day-by-day meal plan that fits your '
            'life and can revise it as you progress.',
      );
      expect(find.text('Get started'), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome_next_button')));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      await tester.ensureVisible(find.text('Back'));
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Get started'), findsOneWidget);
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
