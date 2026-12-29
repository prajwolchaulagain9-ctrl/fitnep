import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/view/authentication/pages/privacy_policy_page.dart';
import 'package:fitnep/view/onboarding/pages/about_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/onboarding/pages/welcome_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/reduced_motion.dart';
import '../../support/signed_out_auth.dart';

void main() {
  testWidgets('About switches artwork without jumping on a tablet', (
    tester,
  ) async {
    _setScreen(tester, const Size(900, 540));
    await _openAbout(tester);
    await tester.pumpAndSettle();

    final about = find.byType(AboutPage);
    final scrollable = find.descendant(
      of: about,
      matching: find.byType(Scrollable),
    );
    expect(tester.getSize(scrollable).width, AppLayout.formWidth);
    expect(_asset(AppAssets.himalayaLight), findsOneWidget);
    expect(find.byType(FitNepWordmark), findsOneWidget);
    expect(find.text('Your Health Partner'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'View packages'), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, 'Meet our dietitians'),
      findsOneWidget,
    );

    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(12);
    await tester.pump();
    await tester.tap(find.byTooltip('Use dark theme'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(about)).brightness, Brightness.dark);
    expect(_asset(AppAssets.himalayaDark), findsOneWidget);
    expect(_asset(AppAssets.himalayaLight), findsNothing);
    expect(position.pixels, 12);

    await tester.tap(find.byTooltip('Use light theme'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(about)).brightness, Brightness.light);
    expect(_asset(AppAssets.himalayaLight), findsOneWidget);
    expect(position.pixels, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('About actions work on a small phone with 200% text', (
    tester,
  ) async {
    _setScreen(tester, const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    useReducedMotion(tester);
    final container = await _openAbout(tester, mode: ThemeMode.dark);
    final fades = tester.widgetList<Opacity>(
      find.descendant(
        of: find.byType(AboutPage),
        matching: find.byType(Opacity),
      ),
    );
    expect(fades, isNotEmpty);
    expect(fades.map((widget) => widget.opacity), everyElement(1));
    await tester.pumpAndSettle();
    final router = container.read(appRouterProvider);

    for (final (label, destination) in [
      ('View packages', LoginPage),
      ('Meet our dietitians', DietitiansPage),
      ('Privacy preferences', LoginPage),
      ('Privacy Policy', PrivacyPolicyPage),
    ]) {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.byType(destination), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(AboutPage), findsOneWidget);
    }

    final back = find.byTooltip('Back');
    await tester.ensureVisible(back);
    await tester.pumpAndSettle();
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(WelcomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

void _setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<ProviderContainer> _openAbout(
  WidgetTester tester, {
  ThemeMode mode = ThemeMode.light,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        offlineHostedSessionOverride,
        firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        themeModeProvider.overrideWith(
          () => ThemeModeController(initialMode: mode),
        ),
      ],
      child: const FitNepApp(),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(FitNepApp)),
  );
  container.read(appRouterProvider).goNamed(AppRoutes.about);
  await tester.pump();
  return container;
}

Finder _asset(String name) => find.byWidgetPredicate(
  (widget) => widget is Image && widget.image == AssetImage(name),
);
