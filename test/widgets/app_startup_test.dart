import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/main.dart' as app;
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/widgets/app_startup_view.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/signed_out_auth.dart';
import '../support/reduced_motion.dart';
import '../support/auth_ui_capture.dart';

void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('lib/view/assets/fonts/Inter-Variable.ttf'));
    await inter.load();
  });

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

        if (const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
          await tester.runAsync(loadAuthCaptureFonts);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.reset);
        }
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
            child: authCaptureBoundary(await app.prepareApp()),
          ),
        );

        final wordmark = find.byType(FitNepWordmark);
        expect(Theme.of(tester.element(wordmark)).brightness, appBrightness);
        expect(find.byType(AppStartupView), findsOneWidget);
        expect(
          find.descendant(
            of: wordmark,
            matching: find.text(FitNepWordmark.tagline),
          ),
          findsOneWidget,
        );
        await captureAuthUi(
          tester,
          'restoration-loading-${appBrightness.name}',
        );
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
    'Session restoration leaves the welcome screen hidden until identity is known',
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
      expect(find.byType(AppStartupView), findsOneWidget);
      expect(find.text('Learn about FitNep'), findsNothing);
      expect(find.byType(FitNepWordmark), findsOneWidget);
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('Learn about FitNep'), findsOneWidget);
    },
  );

  testWidgets(
    "Given large text and reduced motion on a small screen, welcome scrolls and advances immediately",
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      useReducedMotion(tester);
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
      ready.complete();
      await tester.pumpAndSettle();
      final carousel = find.byKey(const Key('welcome_carousel'));
      expect(
        tester
            .widgetList<Opacity>(
              find.descendant(of: carousel, matching: find.byType(Opacity)),
            )
            .map((widget) => widget.opacity),
        everyElement(1),
      );
      final next = find.byKey(const Key('welcome_next_button'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pump();
      expect(tester.widget<PageView>(carousel).controller!.page, 1);
      final description = find.text(
        'Complete a health intake about your goals, routine, medical history '
        'and food preferences, then meet your dietitian for a consultation.',
      );
      await tester.ensureVisible(description);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(description);
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(568));
      expect(tester.takeException(), isNull);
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
      final next = find.byKey(const Key('welcome_next_button'));
      final footer = find.text('Our dietitians');
      Future<void> tapVisible(Finder target) async {
        if (target.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
        }
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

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
        expect(body.bottom, lessThanOrEqualTo(viewport.bottom));
      }

      expect(find.text('Personal nutrition support'), findsOneWidget);
      expect(find.text('Here’s how it works'), findsOneWidget);
      expectSlide(
        Icons.inventory_2_outlined,
        'Choose a nutrition package',
        'Pick the package that suits your goals and pay in NPR. Our team '
            'verifies your payment before your programme begins.',
      );
      final daylight = _asset(AppAssets.himalayaLight);
      final mountains = tester.getRect(daylight);
      final footerBounds = tester.getRect(footer);
      final pages = tester.widget<PageView>(carousel).controller!;
      final swipe = await tester.startGesture(
        Offset(
          292,
          tester.getCenter(find.byIcon(Icons.inventory_2_outlined)).dy,
        ),
      );
      await swipe.moveBy(
        const Offset(-30, 0),
        timeStamp: const Duration(milliseconds: 20),
      );
      await swipe.moveBy(
        const Offset(-110, 0),
        timeStamp: const Duration(milliseconds: 80),
      );
      await tester.pump();
      expect(pages.page, inExclusiveRange(0, 1));
      expect(tester.getRect(daylight), mountains);
      expect(tester.getRect(footer), footerBounds);
      final beforeReversal = pages.page!;
      final partlyShownIcon = tester.getRect(
        find.byIcon(Icons.assignment_outlined),
      );
      await swipe.moveBy(
        const Offset(50, 0),
        timeStamp: const Duration(milliseconds: 110),
      );
      await tester.pump();
      expect(pages.page, lessThan(beforeReversal));
      final backingIcon = tester.getRect(
        find.byIcon(Icons.assignment_outlined),
      );
      expect(backingIcon.center.dx, greaterThan(partlyShownIcon.center.dx));
      expect(backingIcon.width, lessThan(partlyShownIcon.width));
      expect(tester.getRect(daylight), mountains);
      expect(tester.getRect(footer), footerBounds);
      await swipe.moveBy(
        const Offset(-190, 0),
        timeStamp: const Duration(milliseconds: 160),
      );
      await swipe.up(timeStamp: const Duration(milliseconds: 240));
      await tester.pumpAndSettle();
      expect(pages.page, 1);
      expect(tester.getRect(daylight), mountains);
      expect(tester.getRect(footer), footerBounds);
      await tapVisible(find.byTooltip('Use dark theme'));
      expect(find.byTooltip('Use light theme'), findsOneWidget);
      expect(pages.page, 1);
      expect(tester.getRect(_asset(AppAssets.himalayaDark)), mountains);
      expectSlide(
        Icons.assignment_outlined,
        'Share your health details',
        'Complete a health intake about your goals, routine, medical history '
            'and food preferences, then meet your dietitian for a consultation.',
      );
      await tapVisible(next);
      expectSlide(
        Icons.restaurant_menu_rounded,
        'Get a plan made for you',
        'Your FitNep dietitian prepares a day-by-day meal plan that fits your '
            'life and can revise it as you progress.',
      );
      expect(find.text('Get started'), findsOneWidget);
      await tapVisible(next);
      expect(find.text('Create your account'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Back'));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Get started'), findsOneWidget);
      final lastIcon = find.byIcon(Icons.restaurant_menu_rounded);
      await tester.ensureVisible(lastIcon);
      await tester.dragFrom(tester.getCenter(lastIcon), const Offset(280, 0));
      await tester.pumpAndSettle();
      await tapVisible(find.byKey(const Key('welcome_skip_button')));
      expect(find.text('Create your account'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      useReducedMotion(tester);
      await tapVisible(find.byKey(const Key('welcome_login_button')));
      expect(find.byType(LoginPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Finder _asset(String path) => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      widget.image is AssetImage &&
      (widget.image as AssetImage).assetName == path,
);
