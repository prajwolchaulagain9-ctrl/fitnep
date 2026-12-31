import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/packages/models/package_models.dart';
import 'package:fitnep/packages/screens/packages_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const basic = PackageOption(
  id: 'basic',
  name: 'Basic',
  durationDays: 30,
  priceNpr: 2000,
  features: ['Personalized nutrition plan', 'Weekly check-ins'],
);
const pending = PackageMembership(
  id: 'membership-a',
  package: basic,
  status: MembershipStatus.pending,
  daysRemaining: 0,
);

class _User extends Fake implements User {
  _User(this.uid);
  @override
  final String uid;
}

class _Repository extends Fake implements PackageRepository {
  List<PackageOption> items = [basic];
  List<PackageMembership> members = [];
  PackageFailure? catalogError;
  PackageFailure? membershipError;
  PackageFailure? selectionError;
  Completer<void>? selecting;
  final requests = <String>[];
  @override
  Future<List<PackageOption>> catalog() async {
    if (catalogError != null) throw catalogError!;
    return items;
  }

  @override
  Future<List<PackageMembership>> memberships() async {
    if (membershipError != null) throw membershipError!;
    return members;
  }

  @override
  Future<PackageMembership> select(
    String packageId,
    String requestId, {
    String? clientId,
  }) async {
    expect(clientId, 'client-a');
    requests.add(requestId);
    if (selecting != null) await selecting!.future;
    if (selectionError != null) throw selectionError!;
    members = [pending];
    return pending;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Repository repository, {
  Stream<User?>? accounts,
  ThemeData? theme,
}) async {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const PackagesPage()),
      GoRoute(
        path: AppRoutes.clientCheckout,
        name: AppRoutes.clientCheckoutName,
        builder: (context, state) => Scaffold(
          body: Text('Checkout ${state.pathParameters['membershipId']}'),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        packageAccountProvider.overrideWith(
          (ref) => accounts ?? Stream.value(_User('client-a')),
        ),
        packageRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Choose Basic'));
  await tester.tap(find.text('Choose Basic'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Confirm selection'));
  await tester.pump();
}

void main() {
  // Choosing a package starts a payment, so impatient taps must not create two
  // memberships.
  testWidgets(
    "Given package catalog fields and confirmation, when the user taps repeatedly, then one saved Pending membership results",
    (tester) async {
      final repository = _Repository()..selecting = Completer<void>();
      await _open(tester, repository);
      expect(find.text('Rs. 2,000'), findsOneWidget);
      expect(find.text('30 days of support'), findsOneWidget);
      expect(find.text('Weekly check-ins'), findsOneWidget);
      await tester.ensureVisible(find.text('Choose Basic'));
      await tester.tap(find.text('Choose Basic'));
      await tester.tap(find.text('Choose Basic'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Confirm selection'), findsOneWidget);
      expect(repository.requests, isEmpty);
      await tester.tap(find.text('Confirm selection'));
      await tester.pump();
      expect(repository.requests, hasLength(1));
      repository.selecting!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Checkout membership-a'), findsOneWidget);
      GoRouter.of(tester.element(find.text('Checkout membership-a'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      expect(
        find.text(
          'Your selection is saved. Your program starts after payment is verified.',
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Awaiting payment verification'));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Awaiting payment verification',
              ),
            )
            .onPressed,
        isNull,
      );
    },
  );
}
