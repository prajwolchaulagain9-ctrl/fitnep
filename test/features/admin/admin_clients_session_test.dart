import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/admin/client_entity.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/packages/payment_models.dart';

import '../../support/admin_local_datasource.dart';

import 'package:fitnep/repo/admin/client_assignment_repository.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/admin/pages/client_list_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/admin/client_list_controller.dart';
import 'package:fitnep/viewmodel/admin/package_management_controller.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/reduced_motion.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;
import 'admin_fakes.dart';

void main() {
  testWidgets(
    "Given an admin signs out and back in, when the Clients page opens again, then it loads",
    (tester) async {
      final identities = StreamController<User?>();
      final accounts = StreamController<FitNepAccount?>();
      final clients = _CountingClients();
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          offlineHostedSessionOverride,
          authenticationStateProvider.overrideWith((ref) => identities.stream),
          staffPasswordChangeRequiredProvider.overrideWith(
            (ref) async => false,
          ),
          accountSessionProvider.overrideWith((ref) => accounts.stream),
          authorizationRepositoryProvider.overrideWithValue(AdminApi()),
          notificationRepositoryProvider.overrideWithValue(NoNotifications()),
          clientAssignmentRepositoryProvider.overrideWithValue(
            ClientAssignmentRepository(
              Dio(BaseOptions(baseUrl: 'https://fitnep.test/')),
            ),
          ),
          adminDatasourceProvider.overrideWithValue(clients),
          paymentReviewQueueProvider.overrideWith(
            (ref, status) async => const <PackagePayment>[],
          ),
          activePackagesProvider.overrideWith((ref) async => const []),
        ],
      );
      container.listen(authenticationStateProvider, (_, _) {});
      addTearDown(() async {
        container.dispose();
        await identities.close();
        await accounts.close();
      });

      Future<void> signIn() async {
        identities.add(_AdminIdentity());
        accounts.add(adminAccount());
        await tester.pumpAndSettle();
      }

      final router = container.read(appRouterProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await signIn();

      Future<void> expectClientsLoaded() async {
        router.go(AppRoutes.adminClients);
        await tester.pumpAndSettle();
        expect(find.byType(ClientListPage), findsOneWidget);
        expect(find.byType(ErrorWidget), findsNothing);
        expect(tester.takeException(), isNull);
        final state = container.read(clientListControllerProvider);
        expect(state.errorMessage, isNull);
        expect(state.isLoading, isFalse);
        expect(state.allClients, isNotEmpty);
        expect(find.text(state.allClients.first.name), findsWidgets);
      }

      // First visit builds the (kept-alive) client list controller.
      await expectClientsLoaded();
      expect(clients.loads, 1);

      // Signing out leaves the admin pages and resets admin data.
      useReducedMotion(tester);
      identities.add(null);
      accounts.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(ClientListPage), findsNothing);

      // Signing back in and reopening Clients rebuilds the same controller;
      // before the fix this showed a red ProviderException screen.
      await signIn();
      await expectClientsLoaded();
      expect(clients.loads, greaterThanOrEqualTo(2));
    },
  );
}

class _AdminIdentity extends Fake implements User {
  @override
  String get uid => 'admin-1';
  @override
  bool get emailVerified => true;
}

class _CountingClients extends AdminLocalDatasource {
  int loads = 0;

  @override
  Future<List<ClientEntity>> getAllClients() {
    loads++;
    return super.getAllClients();
  }
}
