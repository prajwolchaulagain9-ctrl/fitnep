import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/view/onboarding/pages/client_onboarding_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets(
    "Given client onboarding, when height and weight are entered, then they are validated and saved before packages open",
    (tester) async {
      final profile = _ProfileApi();
      await _open(tester, profile);
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await _tap(tester, 'Get started');

      expect(find.byType(TextFormField), findsNWidgets(2));
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '10');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '70');
      await _tap(tester, 'Review setup');
      expect(find.text('Enter a value from 30 to 300.'), findsOneWidget);
      expect(profile.writes, isEmpty);

      await tester.enterText(find.byKey(const ValueKey('height_cm')), '175');
      await tester.pump();
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      await _tap(tester, 'Review setup');
      expect(find.text('Step 3 of 3'), findsOneWidget);
      expect(find.text('Package selection'), findsNothing);
      expect(profile.writes.single, {
        'expected_client_id': 'client-1',
        'status': 'draft',
        'heightCm': 175,
        'weightKg': 70,
      });

      profile.failNext = true;
      await _tap(tester, 'Explore packages');
      expect(find.text('Try saving again.'), findsOneWidget);
      expect(find.text('22.9 kg/m²'), findsOneWidget);
      expect(find.text('Package selection'), findsNothing);
      await _tap(tester, 'Explore packages');
      expect(find.text('Package selection'), findsOneWidget);
      expect(profile.saved['status'], 'completed');
    },
  );

  testWidgets(
    "Given the review screen, when the user skips, then measurements are saved and Home opens",
    (tester) async {
      final profile = _ProfileApi();
      await _open(tester, profile);
      await _tap(tester, 'Get started');
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '170');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '61');
      await _tap(tester, 'Review setup');
      expect(find.text('Explore packages'), findsOneWidget);

      await _tap(tester, 'Skip for now');

      expect(find.text('Client Home'), findsOneWidget);
      expect(find.text('Package selection'), findsNothing);
      expect(profile.saved, {
        'status': 'skipped',
        'heightCm': 170,
        'weightKg': 61,
      });
    },
  );

  testWidgets(
    "Given client setup, when feet-and-inches measurements are entered, then they show and save",
    (tester) async {
      final profile = _ProfileApi();
      await _open(tester, profile, theme: AppTheme.dark);
      await _tap(tester, 'Get started');
      await _tap(tester, 'ft and in');

      final feet = find.byKey(const ValueKey('height_feet'));
      final inches = find.byKey(const ValueKey('height_inches'));
      await tester.enterText(feet, '5');
      await tester.enterText(inches, '12');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '65.5');
      await _tap(tester, 'Review setup');
      expect(find.text('Use whole feet and inches under 12.'), findsOneWidget);
      expect(profile.writes, isEmpty);

      await tester.enterText(inches, '7');
      await tester.pumpAndSettle();
      expect(find.text('22.6 kg/m²'), findsOneWidget);
      await _tap(tester, 'cm');
      expect(find.text('170.18'), findsOneWidget);
      await _tap(tester, 'ft and in');
      expect(tester.widget<TextFormField>(inches).controller?.text, '7');
      await _tap(tester, 'Review setup');
      expect(find.text('Height 5 ft 7 in'), findsOneWidget);
      expect(find.text('22.6 kg/m²'), findsOneWidget);
      expect(profile.writes.single, {
        'expected_client_id': 'client-1',
        'status': 'draft',
        'heightCm': 170.18,
        'weightKg': 65.5,
      });

      await _tap(tester, 'Explore packages');
      expect(find.text('Package selection'), findsOneWidget);
      expect(profile.saved['heightCm'], 170.18);
      expect(profile.saved['status'], 'completed');
    },
  );

  testWidgets(
    "Given partial onboarding input, when the user skips and returns later, then setup resumes",
    (tester) async {
      final profile = _ProfileApi();
      await _open(tester, profile);
      await _tap(tester, 'Get started');
      await tester.enterText(find.byKey(const ValueKey('height_cm')), '165.5');
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '0');
      await _tap(tester, 'Skip for now');
      expect(find.text('Client Home'), findsOneWidget);
      expect(profile.saved, {'status': 'skipped', 'heightCm': 165.5});

      await _tap(tester, 'Resume setup');
      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(find.text('165.5'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('weight_kg')), '65');
      await _tap(tester, 'Review setup');
      expect(profile.saved['status'], 'skipped');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await _tap(tester, 'Resume setup');
      final weight = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('weight_kg')),
          matching: find.byType(EditableText),
        ),
      );
      expect(double.tryParse(weight.controller.text), 65);
      await _tap(tester, 'Review setup');
      await _tap(tester, 'Finish setup');
      expect(find.text('Client Home'), findsOneWidget);
      expect(profile.saved['status'], 'completed');
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _ProfileApi profile, {
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(375, 680);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final router = GoRouter(
    initialLocation: AppRoutes.clientOnboarding,
    routes: [
      GoRoute(
        path: AppRoutes.clientOnboarding,
        builder: (_, _) => const ClientOnboardingPage(clientId: 'client-1'),
      ),
      GoRoute(
        path: AppRoutes.clientPackages,
        builder: (_, _) => const Scaffold(body: Text('Package selection')),
      ),
      GoRoute(
        path: AppRoutes.clientHome,
        builder: (context, _) => Consumer(
          builder: (context, ref, _) => Scaffold(
            appBar: AppBar(title: const Text('Client Home')),
            body:
                ref.watch(clientOnboardingStatusProvider('client-1')).value ==
                    ClientOnboardingStatus.skipped
                ? TextButton(
                    onPressed: () => context.push(AppRoutes.clientOnboarding),
                    child: const Text('Resume setup'),
                  )
                : null,
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authorizationRepositoryProvider.overrideWithValue(profile)],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

class _ProfileApi extends Fake implements AuthorizationRepository {
  final saved = <String, dynamic>{'status': 'required'};
  final writes = <Map<String, dynamic>>[];
  bool failNext = false;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (method == 'GET') {
      expect(path, 'profile/me');
    } else {
      expect(path, 'profile/me/onboarding');
      expect(method, 'PUT');
      writes.add(data!);
      if (failNext) {
        failNext = false;
        throw const AuthorizationFailure('Try saving again.');
      }
      saved.addAll({...data}..remove('expected_client_id'));
    }
    return {
      'account': {'id': 'client-1'},
      'onboarding': {...saved},
    };
  }
}
