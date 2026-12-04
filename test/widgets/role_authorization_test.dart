import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/viewmodel/authorization/authorization_refresh.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/view/authorization/pages/role_home_page.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/repo/health_assessment/client_intake_remote_datasource.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/empty_notifications.dart';

import 'package:fitnep/viewmodel/packages/membership_controller.dart';

class _EmptyMembership extends MembershipController {
  @override
  MembershipState build() => const MembershipState();
}

class _SavedIntake extends Fake implements IntakeWorkspaceRepository {
  @override
  Future<IntakeFormWorkspace> load(String uid) async =>
      const IntakeFormWorkspace(
        answers: {IntakeField.height: '175'},
        version: 0,
        draftRevision: 1,
        profileReady: true,
      );
}

class _Firestore extends Fake implements FirebaseFirestore {}

class _Identity extends Fake implements User {
  @override
  String get uid => 'account';
  @override
  bool get emailVerified => true;
}

Map<String, dynamic> _data(FitNepRole role) => {
  'id': 'account',
  'full_name': 'Current User',
  'email': 'current@example.test',
  'role': role.name,
  'account_status': 'active',
  'created_at': '2026-11-20T00:00:00Z',
  'updated_at': '2026-11-20T00:00:00Z',
};

class _Repository extends AuthorizationRepository {
  _Repository(FitNepRole role)
    : account = FitNepAccount.fromJson(_data(role)),
      super(Dio(BaseOptions(baseUrl: 'https://fitnep.test/')), _Firestore());
  FitNepAccount account;
  final changes = StreamController<FitNepAccount?>.broadcast();
  final denied = <String>[];
  final updates = <Map<String, dynamic>>[];
  final requestedPaths = <String>[];
  final assignedQueries = <Map<String, dynamic>>[];
  bool includeAssignedClients = false;
  final auditQueries = <Map<String, dynamic>>[];
  bool denyRecords = false;
  int recordRequests = 0;
  @override
  Future<FitNepAccount> current() async => account;
  @override
  Stream<FitNepAccount?> watchAccount(String uid) => changes.stream;
  void changeRole(FitNepRole role) {
    account = FitNepAccount.fromJson(_data(role));
    changes.add(account);
  }

  void changeAuditRead(bool granted) {
    account = FitNepAccount.fromJson({
      ..._data(account.role),
      'audit_read': granted,
    });
    changes.add(account);
  }

  @override
  Future<void> checkPermission(String permission) async {
    if (!AuthorizationService(
      account.role,
      auditRead: account.auditRead,
    ).hasPermission(permission)) {
      denied.add(permission);
      throw const AuthorizationFailure(
        'You do not have permission to access this feature.',
      );
    }
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    requestedPaths.add(path);
    if (path == 'profile/me') {
      return {
        'account': _data(account.role),
        'onboarding': {'status': 'completed'},
      };
    }
    if (path == 'admin/audit-events') {
      final filters = query ?? const <String, dynamic>{};
      auditQueries.add(filters);
      final nextPage = filters['after'] != null;
      return {
        'events': [
          {
            'id': nextPage ? 'event-1' : 'event-2',
            'action': nextPage ? 'plan.created' : 'plan.revised',
            'actor_id': 'dietitian-1',
            'actor_name': 'Synthetic reviewer',
            'actor_role': 'dietitian',
            'outcome': 'succeeded',
            'target_type': 'plan',
            'target_id': 'plan-1',
            'status': 'draft',
            'version': nextPage ? 1 : 2,
            'occurred_at': '2026-11-26T18:15:00Z',
          },
        ],
        'next_cursor': nextPage || filters.containsKey('plan_id')
            ? null
            : 'event-2',
      };
    }
    if (path == 'admin/users' && method == 'GET') {
      return {
        'users': [
          _data(FitNepRole.admin),
          {
            ..._data(FitNepRole.client),
            'id': 'target',
            'full_name': 'Target Client',
            'email': 'target@example.test',
          },
        ],
        'next_cursor': null,
      };
    }
    if (path == 'admin/users/target' && method == 'PATCH') {
      updates.add(data!);
      return {'account': _data(FitNepRole.client)};
    }
    if (path == 'clients/assigned') {
      final filters = query ?? {};
      assignedQueries.add(filters);
      if (includeAssignedClients && filters['search'] != 'No match') {
        const onboarding = {
          'current_step': 'intake',
          'current_step_label': 'Intake Submitted',
          'completed_count': 3,
          'total': 6,
        };
        final asha = <String, dynamic>{
          'id': 'asha',
          'full_name': 'Asha Sharma',
          'email': 'asha@fitnep.test',
          'package_status': 'active',
          'plan_status': 'no_plan',
          'intake_status': 'submitted',
          'last_activity_at': '2026-11-24T14:00:00Z',
          'onboarding': onboarding,
        };
        final hari = <String, dynamic>{
          'id': 'hari',
          'full_name': 'Hari Sharma',
          'email': 'hari@fitnep.test',
          'package_status': 'pending',
          'plan_status': 'published',
          'onboarding': onboarding,
        };
        // The server returns only identity and onboarding progress to staff.
        if (account.role != FitNepRole.dietitian) {
          for (final row in [asha, hari]) {
            row.removeWhere(
              (key, _) => !const {
                'id',
                'full_name',
                'email',
                'onboarding',
              }.contains(key),
            );
          }
        }
        if (filters['after'] == 'asha' ||
            filters['plan_status'] == 'published') {
          return {
            'clients': [hari],
            'next_cursor': null,
          };
        }
        return {
          'clients': [asha],
          'next_cursor': 'asha',
        };
      }
      return {'clients': [], 'next_cursor': null};
    }
    if (path == 'consultations/me' ||
        RegExp(r'^clients/[^/]+/consultations$').hasMatch(path)) {
      return {'consultations': []};
    }
    if (RegExp(r'^clients/[^/]+/onboarding$').hasMatch(path)) {
      return {
        'onboarding': {
          'current_step': 'intake',
          'completed_count': 3,
          'total': 6,
          'steps': [
            for (final (key, label, state) in [
              ('registration', 'Registration', 'completed'),
              ('package', 'Package Selected', 'completed'),
              ('payment', 'Payment Verified', 'completed'),
              ('intake', 'Intake Submitted', 'in_progress'),
              ('consultation', 'Consultation Scheduled', 'not_started'),
              ('plan', 'Plan Published', 'not_started'),
            ])
              {'key': key, 'label': label, 'state': state},
          ],
        },
      };
    }
    if (path.contains('/records/')) {
      recordRequests++;
      if (denyRecords) {
        throw const AuthorizationFailure(
          'You do not have permission to access this feature.',
        );
      }
      return {'records': [], 'next_cursor': null};
    }
    if (path.endsWith('/diet-plans') && method == 'GET') {
      return {'plans': [], 'next_cursor': null};
    }
    if (path.endsWith('/diet-plans') && method == 'POST') {
      updates.add(data!);
      return {
        'plan': {'id': 'plan'},
      };
    }
    throw const AuthorizationFailure('Unavailable in this isolated UI test.');
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Repository repository,
  String path,
) async {
  final container = ProviderContainer(
    overrides: [
      staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
      emptyPackageCatalogOverride,
      intakeWorkspaceRepositoryProvider.overrideWithValue(_SavedIntake()),
      ownClientIntakeProvider.overrideWith(
        (ref, uid) async => throw const ClientIntakeException(
          ClientIntakeFailure.notFound,
          'Intake unavailable.',
        ),
      ),
      offlineHostedSessionOverride,
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      authenticationStateProvider.overrideWith(
        (ref) => Stream.value(_Identity()),
      ),
      authorizationRepositoryProvider.overrideWithValue(repository),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      membershipControllerProvider.overrideWith(_EmptyMembership.new),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await repository.changes.close();
  });
  final router = container.read(appRouterProvider);
  router.go(path);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('My profile opens saved health information without a package', (
    tester,
  ) async {
    await _open(tester, _Repository(FitNepRole.client), AppRoutes.ownProfile);
    expect(find.text('My profile'), findsOneWidget);
    expect(find.text('Date of birth'), findsOneWidget);
    expect(find.byKey(const ValueKey('height_cm')), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Health information'));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(find.text('175'), findsOneWidget);
  });

  testWidgets('the dashboard opens the intake form directly', (tester) async {
    await _open(tester, _Repository(FitNepRole.client), AppRoutes.clientHome);
    final intake = find.text('Health intake');
    await tester.scrollUntilVisible(intake, 200);
    await tester.tap(intake);
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(find.text('175'), findsOneWidget);
  });

  testWidgets(
    'staff audit grants govern navigation, filtering and revocation',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _Repository(FitNepRole.staff);
      await _open(tester, repository, AppRoutes.staffHome);
      expect(find.text('Audit logs'), findsNothing);

      repository.changeAuditRead(true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Audit logs'));
      await tester.pumpAndSettle();
      expect(find.text('Audit log'), findsOneWidget);
      expect(find.byTooltip('Audit history'), findsNothing);
      expect(find.textContaining('27 Nov 2026, 00:00:00 NPT'), findsOneWidget);

      await tester.tap(find.byTooltip('Filter audit events'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Actor ID'),
        'dietitian-1',
      );
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      expect(repository.auditQueries.last, {'actor_id': 'dietitian-1'});
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(repository.auditQueries.last, {
        'actor_id': 'dietitian-1',
        'after': 'event-2',
      });
      expect(find.text('plan.created'), findsOneWidget);

      await tester.tap(find.text('plan.revised'));
      await tester.pumpAndSettle();
      expect(find.text('Version  2'), findsOneWidget);
      await tester.ensureVisible(find.text('View plan timeline'));
      await tester.tap(find.text('View plan timeline'));
      await tester.pumpAndSettle();
      expect(repository.auditQueries.last, {'plan_id': 'plan-1'});
      expect(find.text('Plan timeline'), findsOneWidget);

      repository.changeAuditRead(false);
      await tester.pumpAndSettle();
      expect(find.text('Plan timeline'), findsNothing);
      expect(find.text('plan.revised'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('every role has only its permitted menu items and valid canonical identifiers', () {
    for (final role in FitNepRole.values) {
      final menu = menusForRole(role).map((item) => item.label).toSet();
      expect(menu.contains('Users and roles'), role == FitNepRole.admin);
      expect(
        menu.contains('Assigned clients'),
        role == FitNepRole.staff || role == FitNepRole.dietitian,
      );
      expect(menu.contains('Privacy preferences'), role == FitNepRole.client);
      expect(menu.contains('My profile'), true);
    }
    for (final value in [
      null,
      '',
      'CEO',
      'Client',
      ['client', 'admin'],
    ]) {
      expect(parseRole(value), isNull);
    }
  });
  for (final role in FitNepRole.values) {
    testWidgets(
      '${role.name} login opens its dashboard and rejects restricted navigation',
      (tester) async {
        final repository = _Repository(role);
        final container = await _open(tester, repository, AppRoutes.dashboard);
        expect(
          container
              .read(appRouterProvider)
              .routeInformationProvider
              .value
              .uri
              .path,
          dashboardForRole(role),
        );
        expect(
          find.text(
            role == FitNepRole.client
                ? 'Welcome back'
                : '${role.label} dashboard',
          ),
          findsOneWidget,
        );
        if (role != FitNepRole.admin) {
          container.read(appRouterProvider).go(AppRoutes.adminUsers);
          await tester.pumpAndSettle();
          expect(
            find.text('You do not have permission to access this feature.'),
            findsOneWidget,
          );
          expect(find.text('Users and roles'), findsNothing);
          expect(repository.denied, contains('manage_user_roles'));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('assigned clients use server filters and load subsequent pages', (
    tester,
  ) async {
    final repository = _Repository(FitNepRole.dietitian)
      ..includeAssignedClients = true;
    await _open(tester, repository, AppRoutes.assignedClients);
    expect(find.text('Asha Sharma'), findsOneWidget);
    expect(find.text('Package: Active'), findsOneWidget);
    expect(find.text('Plan: No plan yet'), findsOneWidget);
    expect(find.text('Intake: Submitted'), findsOneWidget);
    expect(find.textContaining('Last activity:'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repository.assignedQueries.last['after'], 'asha');
    expect(find.text('Hari Sharma'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);

    await tester.enterText(find.byType(TextField), ' Sharma ');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(repository.assignedQueries.last['search'], 'Sharma');
    expect(repository.assignedQueries.last.containsKey('after'), false);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repository.assignedQueries.last, {
      'limit': '20',
      'search': 'Sharma',
      'after': 'asha',
    });
    final filter = find.byType(DropdownButtonFormField<String>);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Published').last);
    await tester.pumpAndSettle();
    expect(repository.assignedQueries.last, {
      'limit': '20',
      'search': 'Sharma',
      'plan_status': 'published',
    });
    expect(find.text('Plan: Published'), findsOneWidget);
    expect(find.text('Asha Sharma'), findsNothing);

    await tester.enterText(find.byType(TextField), 'No match');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(
      find.text('No assigned clients match your search and filters.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'assigned clients refresh on resume and show an empty assignment',
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)
        ..includeAssignedClients = true;
      await _open(tester, repository, AppRoutes.assignedClients);
      expect(find.text('Asha Sharma'), findsOneWidget);
      final requestsBeforeResume = repository.assignedQueries.length;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      repository.includeAssignedClients = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(repository.assignedQueries.length, requestsBeforeResume + 1);
      expect(find.text('Asha Sharma'), findsNothing);
      expect(find.text('Load more'), findsNothing);
      expect(
        find.text('No active clients are assigned to you.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an admin client-list entry point remains guarded for every non-admin role',
    (tester) async {
      for (final role in [
        FitNepRole.client,
        FitNepRole.staff,
        FitNepRole.dietitian,
      ]) {
        final repository = _Repository(role);
        await _open(tester, repository, AppRoutes.adminClients);
        expect(
          find.text('You do not have permission to access this feature.'),
          findsOneWidget,
        );
        expect(repository.denied, contains('manage_client_accounts'));
        expect(
          repository.requestedPaths.where(
            (path) => path.startsWith('admin/clients'),
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
  testWidgets(
    'a live role change clears the forbidden page and redirects to the new dashboard',
    (tester) async {
      final repository = _Repository(FitNepRole.admin);
      final container = await _open(tester, repository, AppRoutes.adminUsers);
      expect(find.text('Target Client'), findsOneWidget);
      repository.changeRole(FitNepRole.client);
      await tester.pumpAndSettle();
      expect(
        container
            .read(appRouterProvider)
            .routeInformationProvider
            .value
            .uri
            .path,
        AppRoutes.clientHome,
      );
      expect(find.text('Target Client'), findsNothing);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'admin role selection sends an authenticated backend operation after confirmation',
    (tester) async {
      final repository = _Repository(FitNepRole.admin);
      await _open(tester, repository, AppRoutes.adminUsers);
      final selector = find.byType(DropdownButtonFormField<FitNepRole>).last;
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(repository.updates, [
        {'role': 'staff'},
      ]);
      expect(find.text('Account updated.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('cancelling a role change preserves the displayed server role', (
    tester,
  ) async {
    final repository = _Repository(FitNepRole.admin);
    await _open(tester, repository, AppRoutes.adminUsers);
    final selector = find.byType(DropdownButtonFormField<FitNepRole>).last;
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repository.updates, isEmpty);
    expect(
      tester
          .state<FormFieldState<FitNepRole>>(
            find.byType(DropdownButtonFormField<FitNepRole>).last,
          )
          .value,
      FitNepRole.client,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'role changes close administrative dialogs and remove restricted content',
    (tester) async {
      final repository = _Repository(FitNepRole.admin);
      final container = await _open(tester, repository, AppRoutes.adminUsers);
      final selector = find.byType(DropdownButtonFormField<FitNepRole>).last;
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff').last);
      await tester.pumpAndSettle();
      expect(find.text('Confirm'), findsOneWidget);
      repository.changeRole(FitNepRole.client);
      await tester.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing);
      expect(find.text('Target Client'), findsNothing);
      expect(
        container
            .read(appRouterProvider)
            .routeInformationProvider
            .value
            .uri
            .path,
        AppRoutes.clientHome,
      );
      expect(repository.updates, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'a record denial leaves assigned diet-plan tools usable and does not loop on role refresh',
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)..denyRecords = true;
      final container = await _open(
        tester,
        repository,
        '/care/clients/client/records',
      );
      expect(find.text('Create plan'), findsOneWidget);
      // The consultation panel sits above the record categories.
      await tester.scrollUntilVisible(
        find.text('You do not have permission to access this feature.'),
        200,
      );
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      container.read(authorizationRefreshProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(repository.recordRequests, 1);
      await tester.scrollUntilVisible(find.text('Create plan'), -200);
      await tester.tap(find.text('Create plan'));
      await tester.pumpAndSettle();
      // This scenario covers a legacy-style flat plan; day-wise plans require
      // at least one named meal before they can be saved.
      await tester.tap(find.text('Flat food list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a plan title.'), findsOneWidget);
      expect(find.text('Enter the diet plan.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, 'Weekly plan');
      // The description is the second field; day-wise meal fields follow it.
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Assigned client nutrition plan.',
      );
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(
        repository.updates.single,
        allOf(
          containsPair('title', 'Weekly plan'),
          containsPair('description', 'Assigned client nutrition plan.'),
          containsPair('draft', true),
          contains('request_id'),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'record screens distinguish own-client access from assigned-dietitian access',
    (tester) async {
      for (final role in [
        FitNepRole.client,
        FitNepRole.admin,
        FitNepRole.dietitian,
      ]) {
        final repository = _Repository(role);
        final container = await _open(tester, repository, AppRoutes.dashboard);
        final path = role == FitNepRole.dietitian
            ? AppRoutes.clientRecords
            : '/care/clients/client/records';
        container.read(appRouterProvider).go(path);
        await tester.pumpAndSettle();
        expect(
          find.text('You do not have permission to access this feature.'),
          findsOneWidget,
        );
        expect(find.text('Create plan'), findsNothing);
        expect(repository.recordRequests, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
  testWidgets(
    'staff open read-only assigned records and onboarding but not clinical intake',
    (tester) async {
      final repository = _Repository(FitNepRole.staff);
      final container = await _open(tester, repository, AppRoutes.dashboard);
      container.read(appRouterProvider).go('/care/clients/asha/records');
      await tester.pumpAndSettle();
      expect(find.text('Records and diet plans'), findsOneWidget);
      expect(find.text('Create plan'), findsNothing);
      expect(find.text('Onboarding progress'), findsOneWidget);
      expect(find.text('3 of 6 steps completed.'), findsOneWidget);
      expect(repository.recordRequests, 1);

      container
          .read(appRouterProvider)
          .go('/dietitian/assigned-clients/asha/intake');
      await tester.pumpAndSettle();
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      expect(repository.denied, contains('view_assigned_client_records'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'staff assigned-client cards show onboarding summaries and open read-only records',
    (tester) async {
      final repository = _Repository(FitNepRole.staff)
        ..includeAssignedClients = true;
      await _open(tester, repository, AppRoutes.assignedClients);
      expect(find.text('Asha Sharma'), findsOneWidget);
      expect(find.text('Onboarding: 3 of 6 steps completed'), findsOneWidget);
      expect(find.text('Current step: Intake Submitted'), findsOneWidget);
      expect(find.textContaining('Package:'), findsNothing);

      await tester.tap(find.text('Asha Sharma'));
      await tester.pumpAndSettle();
      expect(find.text('Records and diet plans'), findsOneWidget);
      expect(find.text('Create plan'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
