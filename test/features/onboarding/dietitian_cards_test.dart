import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/onboarding/pages/dietitian_profile_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/onboarding/widgets/dietitian_photo.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/signed_out_auth.dart';

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final (width, scale) in [(320.0, 1.0), (320.0, 2.0), (412.0, 1.0)]) {
      testWidgets(
        'Given a $width px phone at $scale text in $mode, when the listing opens, then each card shows its own dietitian and nothing overflows',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const DietitiansPage(),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          for (final dietitian in fitnepDietitians) {
            final card = find.byKey(Key('dietitian_card_${dietitian.id}'));
            Finder inCard(Finder finder) =>
                find.descendant(of: card, matching: finder);
            for (final text in [
              dietitian.name,
              dietitian.designation,
              ?dietitian.currentRole,
              dietitian.highestQualification,
              dietitian.introduction,
              'View Profile',
            ]) {
              expect(inCard(find.text(text)), findsOneWidget);
            }
            expect(
              tester
                  .widget<DietitianPhotoView>(
                    inCard(find.byType(DietitianPhotoView)),
                  )
                  .dietitian,
              same(dietitian),
            );
            // The full history stays on the profile page.
            expect(inCard(find.text(dietitian.biography)), findsNothing);
          }
          expect(find.text('Profile details coming soon.'), findsNothing);
        },
      );
    }
  }

  testWidgets(
    'Given the listing, when each View Profile is tapped, then that dietitian opens and back returns to the listing',
    (tester) async {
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
      final link = find.byKey(const Key('welcome_dietitians_button'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();

      for (final dietitian in fitnepDietitians) {
        final button = find.byKey(
          Key('dietitian_view_profile_${dietitian.id}'),
        );
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        final page = find.byType(DietitianProfilePage);
        expect(page, findsOneWidget);
        expect(
          find.descendant(of: page, matching: find.text(dietitian.name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: page, matching: find.text(dietitian.biography)),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(of: page, matching: find.byTooltip('Back')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DietitianProfilePage), findsNothing);
        expect(find.byType(DietitiansPage), findsOneWidget);
      }

      // The arrow is at the top of the listing, which is scrolled down.
      final back = find.byTooltip('Back');
      await tester.ensureVisible(back);
      await tester.pumpAndSettle();
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('welcome_carousel')), findsOneWidget);
    },
  );
}
