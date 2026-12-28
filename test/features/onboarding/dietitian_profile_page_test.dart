import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/onboarding/pages/dietitian_profile_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/onboarding/widgets/dietitian_photo.dart';
import 'package:fitnep/view/onboarding/widgets/dietitian_profile_header.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/reduced_motion.dart';
import '../../support/signed_out_auth.dart';

void main() {
  Future<void> tapDisclosure(WidgetTester tester, String label) async {
    final target = find.widgetWithText(TextButton, label);
    await Scrollable.ensureVisible(tester.element(target), alignment: .5);
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final dietitian in fitnepDietitians) {
      testWidgets(
        'Given a small phone with large text in $mode, when the profile of ${dietitian.name} opens, then every part is shown and nothing overflows',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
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
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
                home: DietitianProfilePage(dietitianId: dietitian.id),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text(dietitian.name), findsOneWidget);
          expect(find.text(dietitian.designation), findsOneWidget);
          final header = find.byType(DietitianProfileHeader);
          final workplace = dietitian.currentRole;
          expect(
            find.descendant(of: header, matching: find.byType(Text)),
            findsNWidgets(workplace == null ? 2 : 3),
          );
          if (workplace != null) expect(find.text(workplace), findsOneWidget);
          expect(
            tester
                .widget<DietitianPhotoView>(find.byType(DietitianPhotoView))
                .dietitian,
            same(dietitian),
          );
          await tester.scrollUntilVisible(
            find.text('About'),
            180,
            scrollable: find.byType(Scrollable),
          );
          for (final section in [
            'About',
            'Areas of expertise',
            'Academic qualifications',
            'Professional experience',
            'Training and achievements',
          ]) {
            expect(find.text(section), findsOneWidget);
          }
          final biography = find.text(dietitian.biography);
          expect(tester.widget<Text>(biography).maxLines, 5);
          await tapDisclosure(tester, 'Read more');
          expect(tester.widget<Text>(biography).maxLines, isNull);
          await tapDisclosure(tester, 'Show less');
          expect(tester.widget<Text>(biography).maxLines, 5);

          final trainingToggle = find.text('Show all training');
          if (dietitian.training.length > 2) {
            expect(find.text(dietitian.training.last.title), findsNothing);
            await tapDisclosure(tester, 'Show all training');
          } else {
            expect(trainingToggle, findsNothing);
          }
          for (final text in [
            ...dietitian.expertise,
            for (final entry in [
              ...dietitian.qualifications,
              ...dietitian.experience,
              ...dietitian.training,
            ])
              ...[
                entry.title,
                entry.organisation,
                entry.period,
                entry.detail,
              ].nonNulls,
          ]) {
            expect(find.text(text), findsWidgets);
          }

          final timeline = find.byKey(
            const Key('dietitian_experience_timeline'),
          );
          final lines = find.descendant(
            of: timeline,
            matching: find.byWidgetPredicate(
              (widget) => widget is PositionedDirectional && widget.width == 1,
            ),
          );
          expect(lines, findsNWidgets(dietitian.experience.length));
          for (var index = 1; index < dietitian.experience.length; index++) {
            final previous = tester.getRect(lines.at(index - 1));
            final next = tester.getRect(lines.at(index));
            expect(previous.left, closeTo(next.left, .01));
            expect(previous.bottom, closeTo(next.top, .01));
          }
          if (dietitian.training.length > 2) {
            await tapDisclosure(tester, 'Show less');
            expect(find.text(dietitian.training.last.title), findsNothing);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  Future<ProviderContainer> openApp(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [
        offlineHostedSessionOverride,
        firebaseAuthProvider.overrideWithValue(SignedOutAuth()),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        themeModeProvider.overrideWith(
          () => ThemeModeController(initialMode: ThemeMode.light),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const FitNepApp()),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets(
    'Given a signed-out visitor, when a profile link opens, then the profile is public and back leads to the listing',
    (tester) async {
      final container = await openApp(tester);
      container.read(appRouterProvider).go('/dietitians/karuna-baruwal');
      await tester.pumpAndSettle();
      expect(find.byType(DietitianProfilePage), findsOneWidget);
      expect(find.text('Dt. Karuna Baruwal'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(DietitianProfilePage), findsNothing);
      expect(find.byType(DietitiansPage), findsOneWidget);
    },
  );

  testWidgets(
    'Given an unknown profile address, when it opens, then the page says so and leads to the listing',
    (tester) async {
      final container = await openApp(tester);
      container.read(appRouterProvider).go('/dietitians/unknown');
      await tester.pumpAndSettle();
      expect(find.text('Profile not found'), findsOneWidget);
      await tester.tap(find.text('See our dietitians'));
      await tester.pumpAndSettle();
      expect(find.byType(DietitiansPage), findsOneWidget);
    },
  );

  testWidgets(
    'The tablet profile keeps its navigation and scroll position across a theme switch',
    (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      useReducedMotion(tester);
      final container = await openApp(tester);
      final dietitian = fitnepDietitians.first;
      container.read(appRouterProvider).go('/dietitians/${dietitian.id}');
      await tester.pumpAndSettle();
      final profile = find.byType(DietitianProfilePage);
      Finder inProfile(Finder finder) =>
          find.descendant(of: profile, matching: finder);
      expect(
        inProfile(find.byKey(const ValueKey(AppAssets.himalayaLight))),
        findsOneWidget,
      );

      final scrollable = inProfile(find.byType(Scrollable));
      expect(tester.getSize(scrollable).width, AppLayout.formWidth);
      final nav = find.byType(DietitianProfileBar);
      final compactName = find.descendant(
        of: nav,
        matching: find.text(dietitian.name),
      );
      expect(compactName, findsNothing);

      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(460);
      await tester.pumpAndSettle();
      expect(compactName.hitTestable(), findsOneWidget);
      expect(inProfile(find.byTooltip('Back')).hitTestable(), findsOneWidget);
      expect(inProfile(find.byType(Hero)), findsNothing);

      await tester.tap(inProfile(find.byTooltip('Use dark theme')));
      await tester.pumpAndSettle();
      final themedPosition = tester.state<ScrollableState>(scrollable).position;
      expect(themedPosition.pixels, 460);
      expect(compactName.hitTestable(), findsOneWidget);
      expect(Theme.of(tester.element(nav)).brightness, Brightness.dark);

      themedPosition.jumpTo(0);
      await tester.pumpAndSettle();
      expect(compactName, findsNothing);
      expect(
        inProfile(find.byKey(const ValueKey(AppAssets.himalayaDark))),
        findsOneWidget,
      );
      expect(
        inProfile(find.byKey(const ValueKey(AppAssets.himalayaLight))),
        findsNothing,
      );
      await tester.tap(inProfile(find.byTooltip('Back')));
      await tester.pumpAndSettle();
      expect(find.byType(DietitiansPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
