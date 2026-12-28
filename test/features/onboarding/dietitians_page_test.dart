import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/signed_out_auth.dart';

void main() {
  testWidgets(
    'A signed-out visitor can open the directory, switch themes, and return to Welcome',
    (tester) async {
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
          child: const FitNepApp(),
        ),
      );
      await tester.pumpAndSettle();
      final link = find.byKey(const Key('welcome_dietitians_button'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(DietitiansPage), findsOneWidget);
      expect(find.text('Meet our dietitians'), findsOneWidget);
      expect(
        find.text('Explore the nutrition team behind FitNep.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your dietitian is assigned after your package payment is verified.',
        ),
        findsOneWidget,
      );
      final lightArtwork = find.byKey(const ValueKey(AppAssets.himalayaLight));
      final darkArtwork = find.byKey(const ValueKey(AppAssets.himalayaDark));
      final back = find.byTooltip('Back');
      final toggle = find.byTooltip('Use dark theme');
      expect(tester.getCenter(back).dx, lessThan(tester.getCenter(toggle).dx));
      expect(lightArtwork, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(darkArtwork, findsOneWidget);
      expect(lightArtwork, findsNothing);
      await tester.tap(find.byTooltip('Use light theme'));
      await tester.pumpAndSettle();
      expect(lightArtwork, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('welcome_carousel')), findsOneWidget);
    },
  );
}
