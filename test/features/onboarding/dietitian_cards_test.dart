import 'dart:ui' show SemanticsAction;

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
import '../../support/reduced_motion.dart';
import '../../support/signed_out_auth.dart';

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final (width, scale) in [
      (320.0, 1.0),
      (320.0, 2.0),
      (412.0, 1.0),
      (900.0, 1.0),
    ]) {
      testWidgets(
        'At $width px and $scale text in $mode each card shows its dietitian without overflow',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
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
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          double previousCardBottom = 0;
          for (final dietitian in fitnepDietitians) {
            final card = find.byKey(Key('dietitian_card_${dietitian.id}'));
            final cardRect = tester.getRect(card);
            expect(cardRect.top, greaterThan(previousCardBottom));
            previousCardBottom = cardRect.bottom;
            Finder inCard(Finder finder) =>
                find.descendant(of: card, matching: finder);
            for (final text in [
              dietitian.name,
              dietitian.designation,
              dietitian.highestQualification,
              ...dietitian.expertise.take(3),
              'View profile',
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
            expect(inCard(find.text(dietitian.introduction)), findsNothing);
            expect(inCard(find.text(dietitian.biography)), findsNothing);
            for (final area in dietitian.expertise.skip(3)) {
              expect(inCard(find.text(area)), findsNothing);
            }
          }
          expect(find.text('Profile details coming soon.'), findsNothing);
        },
      );
    }
  }

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'Cards open the correct profile and return to the directory with reduced motion set to $reducedMotion',
      (tester) async {
        if (reducedMotion) useReducedMotion(tester);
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
          final card = find.byKey(Key('dietitian_card_${dietitian.id}'));
          final portrait = find.descendant(
            of: card,
            matching: find.byType(DietitianPhotoView),
          );
          await tester.ensureVisible(portrait);
          await tester.pumpAndSettle();
          final cardSemantics = tester.getSemantics(card).getSemanticsData();
          expect(cardSemantics.label, contains(dietitian.name));
          expect(cardSemantics.label, contains('View profile'));
          expect(cardSemantics.hasAction(SemanticsAction.tap), isTrue);
          final hero = find.byWidgetPredicate(
            (widget) =>
                widget is Hero &&
                widget.tag == 'dietitian-photo-${dietitian.id}',
          );
          expect(hero, reducedMotion ? findsNothing : findsOneWidget);

          final cardTop = tester.getTopLeft(card);
          await tester.tap(portrait);
          if (!reducedMotion) {
            await tester.pump();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 80));
            final movingPortrait = find.byWidgetPredicate(
              (widget) =>
                  widget is Image &&
                  widget.image == AssetImage(dietitian.photo.asset),
            );
            final profileContext = tester.element(
              find.byType(DietitianProfilePage),
            );
            final routeAnimation = ModalRoute.of(profileContext)!.animation!;
            expect(
              find.ancestor(
                of: movingPortrait,
                matching: find.byType(DietitianPhotoView),
              ),
              findsNothing,
              reason:
                  '${dietitian.id} at ${routeAnimation.status} ${routeAnimation.value}',
            );
            final width = tester.getSize(movingPortrait).width;
            // Only the overlay portrait is sized between the two endpoints.
            expect(width, greaterThan(DietitianPhotoView.cardSize));
            expect(width, lessThan(DietitianPhotoView.profileSize));
          }
          await tester.pumpAndSettle();
          final page = find.byType(DietitianProfilePage);
          expect(page, findsOneWidget);
          expect(
            find.descendant(of: page, matching: hero),
            reducedMotion ? findsNothing : findsOneWidget,
          );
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
          expect(tester.getTopLeft(card), cardTop);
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
}
