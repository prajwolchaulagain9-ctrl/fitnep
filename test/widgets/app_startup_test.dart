import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/main.dart' as app;
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/signed_out_auth.dart';
import '../support/reduced_motion.dart';

void main() {
  for (final (mode, deviceBrightness, appBrightness) in [
    (ThemeMode.dark, Brightness.light, Brightness.dark),
    (ThemeMode.light, Brightness.dark, Brightness.light),
  ]) {
    testWidgets(
      "Given saved ${mode.name} mode, when the first startup frame shows, then it uses the saved mode",
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'fitnep_theme_mode': mode.name,
        });
        addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
        tester.platformDispatcher.platformBrightnessTestValue =
            deviceBrightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

        final ready = Completer<void>();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              offlineHostedSessionOverride,
              firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
              firebaseInitializationProvider.overrideWith(
                (ref) => ready.future,
              ),
            ],
            child: await app.prepareApp(),
          ),
        );

        final wordmark = find.byType(FitNepWordmark);
        expect(Theme.of(tester.element(wordmark)).brightness, appBrightness);
        final badge = find.descendant(
          of: wordmark,
          matching: find.byType(ColoredBox),
        );
        expect(
          tester.widget<ColoredBox>(badge).color,
          appBrightness == Brightness.dark
              ? AppColors.darkLogoBackground
              : AppColors.logoBackground,
        );
        final reveal = find.descendant(
          of: wordmark,
          matching: find.byType(Opacity),
        );
        expect(tester.widget<Opacity>(reveal).opacity, lessThan(1));
        await tester.pump(AppMotion.medium);
        expect(tester.widget<Opacity>(reveal).opacity, 1);
        ready.complete();
        await tester.pumpAndSettle();
        expect(find.text('Learn about FitNep'), findsOneWidget);
      },
    );
  }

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
    },
  );

  testWidgets(
    "Given a signed-out startup, when it runs before Firebase is ready, then the welcome screen shows",
    (tester) async {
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
      expect(find.text('Learn about FitNep'), findsOneWidget);
      expect(find.byType(FitNepWordmark), findsOneWidget);
      final logo = tester.widget<Image>(find.byType(Image));
      expect((logo.image as AssetImage).assetName, FitNepWordmark.assetPath);
      expect(logo.width! / logo.height!, closeTo(641 / 615, 0.001));
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('Learn about FitNep'), findsOneWidget);
    },
  );

  testWidgets(
    "Given large text and reduced motion on a small screen, startup fits without animating the logo",
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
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
      final wordmark = find.byType(FitNepWordmark);
      expect(wordmark, findsOneWidget);
      expect(
        find.descendant(of: wordmark, matching: find.byType(Opacity)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      ready.complete();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    "Given a small screen with larger text, when welcome navigation runs, then it works",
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
      await tester.ensureVisible(find.text('Learn about FitNep'));
      await tester.tap(find.text('Learn about FitNep'));
      await tester.pumpAndSettle();
      expect(find.text('About FitNep'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Back to welcome'));
      await tester.tap(find.text('Back to welcome'));
      await tester.pumpAndSettle();
      expect(find.text('Learn about FitNep'), findsOneWidget);
    },
  );

  testWidgets(
    "Given welcome with larger text, when the user swipes, advances, and opens signup and login, then each action works",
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
      await tester.ensureVisible(find.byTooltip('Back'));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Get started'), findsOneWidget);
      await tester.drag(carousel, const Offset(280, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('welcome_skip_button')));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      useReducedMotion(tester);
      await tester.tap(find.byKey(const Key('welcome_login_button')));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
