import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/onboarding/pages/dietitian_profile_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/onboarding/widgets/dietitian_photo.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/signed_out_auth.dart';

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final dietitian in fitnepDietitians) {
      testWidgets(
        'Given a small phone with large text in $mode, when the profile of ${dietitian.name} opens, then every part is shown and nothing overflows',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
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
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text(dietitian.name), findsOneWidget);
          expect(find.text(dietitian.designation), findsOneWidget);
          expect(
            tester
                .widget<DietitianPhotoView>(find.byType(DietitianPhotoView))
                .dietitian,
            same(dietitian),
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
          expect(find.text(dietitian.biography), findsOneWidget);
          for (final text in [
            ...dietitian.expertise,
            for (final entry in [
              ...dietitian.qualifications,
              ...dietitian.experience,
              ...dietitian.training,
            ])
              entry.title,
          ]) {
            expect(find.text(text), findsWidgets);
          }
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
}
