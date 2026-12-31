import 'dart:convert';

import 'package:fitnep/packages/models/payment_models.dart';
import 'package:dio/dio.dart';

import '../support/admin_local_datasource.dart';

import 'package:fitnep/admin/data/client_assignment_repository.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/admin/screens/package_approvals_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/admin/providers/client_list_controller.dart';
import 'package:fitnep/admin/providers/package_management_controller.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/offline_hosted_session.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;
import 'admin_fakes.dart';

void main() {
  // Payment review needs its own grant: being staff is not enough to see
  // clients' payments.
  testWidgets(
    "Given staff without payment access, when they try to open payment review, then they cannot open it",
    (tester) async {
      final (router, _) = await _pumpRouter(
        tester,
        AdminApi(role: 'staff'),
        AppRoutes.staffHome,
        role: FitNepRole.staff,
      );
      expect(find.text('Payment approvals'), findsNothing);
      router.go(AppRoutes.adminPackageApprovals);
      await tester.pumpAndSettle();
      expect(find.byType(PackageApprovalsPage), findsNothing);
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
    },
  );
}

Future<(GoRouter, ProviderContainer)> _pumpRouter(
  WidgetTester tester,
  AdminApi api,
  String location, {
  FitNepRole role = FitNepRole.admin,
  bool paymentsVerify = false,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  AdminLocalDatasource? clients,
}) async {
  final base = DateTime.utc(2026, 12, 1);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: role == FitNepRole.admin ? 'admin-1' : 'staff-1',
          role: role,
          auditRead: false,
          paymentsVerify: paymentsVerify,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(adminAccount(role)),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      // Assignment changes are not exercised here; the profile only needs
      // the repository to exist.
      clientAssignmentRepositoryProvider.overrideWithValue(
        ClientAssignmentRepository(
          Dio(BaseOptions(baseUrl: 'https://fitnep.test/')),
        ),
      ),
      adminDatasourceProvider.overrideWithValue(
        clients ?? AdminLocalDatasource(),
      ),
      paymentReviewQueueProvider.overrideWith(
        (ref, status) async => status == PaymentStatus.pending
            ? [
                for (var day = 0; day < 7; day++)
                  pendingPayment('p$day', base.add(Duration(days: day))),
              ]
            : const [],
      ),
      paymentDetailsProvider.overrideWith(
        (ref, id) async => (
          payment: pendingPayment(id, base),
          adjustments: const <PaymentAdjustment>[],
        ),
      ),
      paymentProofProvider.overrideWith((ref, id) async => _png),
      activePackagesProvider.overrideWith(
        (ref) async => [activePackage('a'), activePackage('b')],
      ),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(location);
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
  return (router, container);
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);
