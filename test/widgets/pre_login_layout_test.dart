import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/widgets/auth_hero.dart';
import 'package:fitnep/view/onboarding/pages/about_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/auth_ui_capture.dart';
import '../support/offline_hosted_session.dart';
import '../support/signed_out_auth.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const viewports = [
    (Size(320, 568), 2.0),
    (Size(360, 640), 1.5),
    (Size(360, 800), 1.3),
    (Size(375, 812), 1.15),
    (Size(390, 844), 1.0),
    (Size(393, 852), 2.0),
    (Size(412, 915), 1.5),
    (Size(430, 932), 1.3),
    (Size(768, 1024), 1.15),
    (Size(800, 1280), 1.0),
    (Size(1024, 1366), 2.0),
    (Size(844, 390), 2.0),
  ];

  for (final (size, scale) in viewports) {
    testWidgets(
      'Public entry screens fit $size at ${(scale * 100).round()}% text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        if (const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
          await tester.runAsync(loadAuthCaptureFonts);
        }
        final container = await _open(tester);
        final router = container.read(appRouterProvider);
        final theme = container.read(themeModeProvider.notifier);

        final capture =
            size == const Size(390, 844) || size == const Size(320, 568);
        final viewport = '${size.width.toInt()}';
        if (capture && const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) {
          await tester.runAsync(() async {
            final context = tester.element(find.byType(Scaffold));
            for (final dietitian in fitnepDietitians) {
              await precacheImage(AssetImage(dietitian.photo.asset), context);
            }
          });
        }

        for (final (path, name, content) in [
          (AppRoutes.welcomePath, 'welcome', 'Personal nutrition support'),
          (AppRoutes.loginPath, 'login', 'Log in'),
          (AppRoutes.signupPath, 'signup', 'Create your account'),
          (AppRoutes.forgotPasswordPath, 'forgot', 'Forgot your password?'),
          (AppRoutes.resetPasswordPath, 'reset-link', 'Use your reset link'),
          (AppRoutes.aboutPath, 'about', 'About FitNep'),
          (AppRoutes.dietitiansPath, 'directory', 'Meet our dietitians'),
          for (final dietitian in fitnepDietitians)
            (
              '${AppRoutes.dietitiansPath}/${dietitian.id}',
              dietitian.id,
              dietitian.name,
            ),
          (AppRoutes.termsPath, 'terms', 'Terms and Conditions'),
          (AppRoutes.privacyPolicyPath, 'privacy', 'Privacy Policy'),
        ]) {
          router.go(path);
          await _finishTransition(tester);
          for (final mode in [ThemeMode.light, ThemeMode.dark]) {
            theme.select(mode);
            await _finishTransition(tester);
            final target = find.text(content).first;
            expect(target, findsOneWidget, reason: '$name in ${mode.name}');
            final hero = find.byType(AuthHero);
            if (['login', 'signup', 'forgot', 'reset-link'].contains(name)) {
              final wordmark = find.descendant(
                of: hero,
                matching: find.byType(FitNepWordmark),
              );
              final tagline = find.descendant(
                of: wordmark,
                matching: find.text('Your Health Partner'),
              );
              final paragraph = tester.renderObject<RenderParagraph>(tagline);
              final heroBounds = tester.getRect(hero);
              final taglineBounds = tester.getRect(tagline);
              expect(
                find.bySemanticsLabel('FitNep, Your Health Partner'),
                findsOneWidget,
              );
              expect(
                taglineBounds.center.dx,
                closeTo(heroBounds.center.dx, .1),
              );
              expect(
                taglineBounds.bottom,
                lessThanOrEqualTo(heroBounds.bottom),
              );
              expect(paragraph.didExceedMaxLines, isFalse);
              expect(
                paragraph.textScaler,
                MediaQuery.textScalerOf(tester.element(tagline)),
              );
              expect(
                tester.widget<Text>(tagline).style?.color,
                Theme.of(tester.element(hero)).colorScheme.primary,
              );
            }
            if (capture) {
              await _captureTop(tester, 'audit-$name-$viewport-${mode.name}');
            }
            if (target.hitTestable().evaluate().isEmpty) {
              await tester.ensureVisible(target);
              await tester.pump();
            }
            expect(
              target.hitTestable(),
              findsOneWidget,
              reason: '$name in ${mode.name}',
            );
            if (name == 'reset-link' && scale >= 1.75) {
              final label = find.text('Reset link or code');
              await tester.ensureVisible(label);
              await tester.pump();
              expect(label.hitTestable(), findsOneWidget);
              expect(
                tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
                isFalse,
              );
            }
            expect(
              Theme.of(tester.element(target)).brightness,
              mode == ThemeMode.light ? Brightness.light : Brightness.dark,
              reason: '$name in ${mode.name}',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$name in ${mode.name}',
            );
          }
        }

        router.go(AppRoutes.welcomePath);
        await _finishTransition(tester);
        final pageView = find.byKey(const Key('welcome_carousel'));
        final pages = tester.widget<PageView>(pageView).controller!;
        for (final (index, icon, title, description) in const [
          (
            0,
            Icons.inventory_2_outlined,
            'Choose a nutrition package',
            'Pick the package that suits your goals and pay in NPR. Our team '
                'verifies your payment before your programme begins.',
          ),
          (
            1,
            Icons.assignment_outlined,
            'Share your health details',
            'Complete a health intake about your goals, routine, medical history '
                'and food preferences, then meet your dietitian for a consultation.',
          ),
          (
            2,
            Icons.restaurant_menu_rounded,
            'Get a plan made for you',
            'Your FitNep dietitian prepares a day-by-day meal plan that fits your '
                'life and can revise it as you progress.',
          ),
        ]) {
          pages.jumpToPage(index);
          await tester.pump();
          for (final mode in [ThemeMode.dark, ThemeMode.light]) {
            theme.select(mode);
            await _finishTransition(tester);
            expect(pages.page, index);
            expect(find.byIcon(icon), findsOneWidget);
            expect(find.text(title), findsOneWidget);
            expect(find.text('Here’s how it works'), findsOneWidget);
            final copy = find.text(description);
            if (capture) {
              await _captureTop(
                tester,
                'audit-slide-${index + 1}-$viewport-${mode.name}',
              );
            }
            if (copy.hitTestable().evaluate().isEmpty) {
              await tester.ensureVisible(copy);
              await tester.pump();
            }
            expect(copy.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Rapid repeated taps open About once', (tester) async {
    final container = await _open(tester);
    final link = find.text('Learn about FitNep');
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.tap(link);
    await _finishTransition(tester);
    expect(find.byType(AboutPage), findsOneWidget);
    container.read(appRouterProvider).pop();
    await _finishTransition(tester);
    expect(link, findsOneWidget);
    expect(find.byType(AboutPage), findsNothing);

    await tester.ensureVisible(link);
    await tester.tap(link);
    await _finishTransition(tester);
    final backToWelcome = find.text('Back to welcome');
    await tester.ensureVisible(backToWelcome);
    await tester.tap(backToWelcome);
    await _finishTransition(tester);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await _finishTransition(tester);
    expect(find.byType(AboutPage), findsOneWidget);
  });
}

Future<void> _captureTop(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) return;
  final positions = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .map((state) => state.position)
      .where(
        (position) =>
            axisDirectionToAxis(position.axisDirection) == Axis.vertical,
      );
  for (final position in positions) {
    position.jumpTo(position.minScrollExtent);
  }
  await tester.pump();
  await captureAuthUi(tester, name);
}

Future<void> _finishTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(AppMotion.entrance + AppMotion.screen);
  await tester.pump(AppMotion.theme);
  await tester.pump();
}

Future<ProviderContainer> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        offlineHostedSessionOverride,
        firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        themeModeProvider.overrideWith(
          () => ThemeModeController(initialMode: ThemeMode.light),
        ),
      ],
      child: authCaptureBoundary(const FitNepApp()),
    ),
  );
  await _finishTransition(tester);
  return ProviderScope.containerOf(tester.element(find.byType(FitNepApp)));
}
