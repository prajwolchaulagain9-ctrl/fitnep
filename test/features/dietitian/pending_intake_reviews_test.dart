import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/view/dietitian/pages/pending_intake_reviews_page.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_dashboard_summary_controller.dart';
import 'package:fitnep/viewmodel/dietitian/pending_intake_reviews_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'dietitian_fakes.dart';

const _path = 'dietitian/pending-intake-reviews';

Map<String, dynamic> _review(String id, {String? name, int version = 1}) => {
  'client_id': id,
  'client_name': name ?? 'Client $id',
  'submitted_at': '2026-12-08T04:00:00.000Z',
  'version': version,
};

Finder _row(String id) => find.byKey(Key('pending_intake_reviews_$id'));

Future<ProviderContainer> _pump(
  WidgetTester tester,
  DietitianApi api, {
  FitNepRole role = FitNepRole.dietitian,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      authorizationRepositoryProvider.overrideWithValue(api),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(dietitianAccount(role)),
      ),
    ],
  );
  addTearDown(container.dispose);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const PendingIntakeReviewsPage()),
      GoRoute(
        path: AppRoutes.dietitianClientIntake,
        name: AppRoutes.dietitianClientIntakeName,
        builder: (_, state) =>
            Scaffold(body: Text('Intake of ${state.pathParameters['id']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  test('the list route needs the assigned client records permission', () {
    expect(
      permissionForRoute(AppRoutes.dietitianIntakeReviews),
      'view_assigned_client_records',
    );
  });

  testWidgets('lists the server order and opens the intake review', (
    tester,
  ) async {
    final api = DietitianApi()
      ..reviewPages = [
        [_review('b'), _review('a', version: 3)],
      ];
    await _pump(tester, api);
    expect(find.text('Client b'), findsOneWidget);
    expect(find.textContaining('Submitted Dec 8, 2026'), findsOneWidget);
    expect(find.textContaining('Updated Dec 8, 2026'), findsOneWidget);
    expect(
      tester.getTopLeft(_row('b')).dy,
      lessThan(tester.getTopLeft(_row('a')).dy),
    );
    await tester.tap(_row('a'));
    await tester.pumpAndSettle();
    expect(find.text('Intake of a'), findsOneWidget);
  });

  testWidgets('a saved review reloads the open list and the Home count', (
    tester,
  ) async {
    final api = DietitianApi()
      ..reviewPages = [
        [_review('a'), _review('b')],
      ];
    final container = await _pump(tester, api);
    container.listen(dietitianDashboardSummaryProvider, (_, _) {});
    await tester.pumpAndSettle();
    api.reviewPages = [
      [_review('b')],
    ];
    refreshPendingIntakeReviews(container);
    await tester.pumpAndSettle();
    expect(_row('a'), findsNothing);
    expect(_row('b'), findsOneWidget);
    expect(
      api.paths.where((path) => path == 'dietitian/dashboard-summary'),
      hasLength(2),
    );
  });

  testWidgets('loads more on request, and a failure keeps the list', (
    tester,
  ) async {
    final api = DietitianApi()
      ..reviewPages = [
        [_review('a')],
        [_review('b')],
      ];
    await _pump(tester, api);
    final more = find.byKey(const Key('pending_intake_reviews_more'));
    api.failedReviewLoads = 1;
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(_row('a'), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(_row('a'), findsOneWidget);
    expect(_row('b'), findsOneWidget);
    expect(more, findsNothing);
  });

  testWidgets('empty, failed and refused states never look alike', (
    tester,
  ) async {
    await _pump(tester, DietitianApi());
    expect(find.text('No intake forms to review'), findsOneWidget);

    final api = DietitianApi()
      ..failedReviewLoads = 1
      ..reviewPages = [
        [_review('a')],
      ];
    await _pump(tester, api);
    expect(
      find.byKey(const Key('pending_intake_reviews_error')),
      findsOneWidget,
    );
    expect(find.text('No intake forms to review'), findsNothing);
    await tester.tap(find.byKey(const Key('fit_error_retry')));
    await tester.pumpAndSettle();
    expect(_row('a'), findsOneWidget);

    // A failed refresh hides the names it can no longer confirm.
    api.failedReviewLoads = 1;
    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(_row('a'), findsNothing);
    expect(find.byType(FitErrorState), findsOneWidget);

    final other = DietitianApi(role: 'staff');
    await _pump(tester, other, role: FitNepRole.staff);
    expect(other.paths, isNot(contains(_path)));
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('fits 320 px at 2x text (${mode.name})', (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(
        tester,
        DietitianApi()
          ..reviewPages = [
            [_review('a', name: 'Asha Sharma Thapa Magar Bhandari')],
            [_review('b')],
          ],
        mode: mode,
        textScale: 2,
      );
      expect(_row('a'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
