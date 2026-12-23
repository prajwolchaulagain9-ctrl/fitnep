import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/signed_out_auth.dart';

void main() {
  test('initials ignore the Dt. title', () {
    expect(fitnepDietitians.map((d) => d.initials), ['PO', 'AG', 'KB']);
    expect(const DietitianProfile(name: 'Dt.  Single').initials, 'S');
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('lists the three dietitians with placeholders ($mode)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
          home: const DietitiansPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      for (final name in [
        'Dt. Pratik Ojha',
        'Dt. Anjana Gautam',
        'Dt. Karuna Baruwal',
      ]) {
        expect(find.text(name), findsOneWidget);
      }
      for (final initials in ['PO', 'AG', 'KB']) {
        expect(find.text(initials), findsOneWidget);
      }
      expect(find.text('Profile details coming soon.'), findsNWidgets(3));
      expect(find.byType(Image), findsNothing);
    });
  }

  testWidgets('signed-out visitors reach the page from the welcome screen', (
    tester,
  ) async {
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
    expect(find.byType(DietitiansPage), findsOneWidget);
    expect(find.text('Dt. Anjana Gautam'), findsOneWidget);
    final back = find.byTooltip('Back');
    expect(
      tester.getCenter(back).dx,
      greaterThan(tester.getSize(find.byType(DietitiansPage)).width / 2),
    );
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome_carousel')), findsOneWidget);
  });
}
