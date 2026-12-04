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
import 'package:fitnep/model/health_assessment/client_intake.dart';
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
  _SavedIntake(this.profile, {this.submitted = false});

  final _Repository profile;
  final bool submitted;

  @override
  Future<IntakeFormWorkspace> load(String uid) async => IntakeFormWorkspace(
    answers: {
      IntakeField.height: '175',
      if (submitted) ...{
        IntakeField.weight: '70',
        IntakeField.goals: 'Stay active',
        IntakeField.foodPreferences: 'Dal bhat',
      },
    },
    version: submitted ? 1 : 0,
    draftRevision: submitted ? 0 : 1,
    profileReady: !profile.requireBirthDate || profile.dateOfBirth != null,
    latest: submitted
        ? ClientIntake(
            clientId: uid,
            allergies: [],
            medicalConditions: [],
            sections: [],
            submittedAt: null,
            updatedAt: null,
          )
        : null,
  );

  @override
  Future<IntakeFormWorkspace> saveDraft(
    String uid,
    IntakeFormChange change,
  ) async => IntakeFormWorkspace(
    answers: change.answers,
    version: change.version,
    draftRevision: change.draftRevision + 1,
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
  bool requireBirthDate = false;
  String? dateOfBirth;
  final changes = StreamController<FitNepAccount?>.broadcast();
  final denied = <String>[];
  final updates = <Map<String, dynamic>>[];
  final requestedPaths = <String>[];
  final assignedQueries = <Map<String, dynamic>>[];
  bool includeAssignedClients = false;
  final auditQueries = <Map<String, dynamic>>[];
  bool denyRecords = false;
  bool failPlanSave = false;
  Map<String, dynamic>? savedPlan;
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
      if (method == 'PATCH' && data?['date_of_birth'] is String) {
        expect(data?['expected_client_id'], 'account');
        dateOfBirth = data!['date_of_birth'] as String;
      }
      return {
        'account': {..._data(account.role), 'date_of_birth': dateOfBirth},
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
        const asha = {
          'id': 'asha',
          'full_name': 'Asha Sharma',
          'email': 'asha@fitnep.test',
          'package_status': 'active',
          'plan_status': 'no_plan',
          'intake_status': 'submitted',
          'last_activity_at': '2026-11-24T14:00:00Z',
        };
        const hari = {
          'id': 'hari',
          'full_name': 'Hari Sharma',
          'email': 'hari@fitnep.test',
          'package_status': 'pending',
          'plan_status': 'published',
        };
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
      return {
        'plans': [?savedPlan],
        'next_cursor': null,
      };
    }
    if (path.endsWith('/diet-plans') && method == 'POST') {
      updates.add(data!);
      if (failPlanSave) {
        throw const AuthorizationFailure('Draft could not be saved.');
      }
      savedPlan = {...data, 'id': 'plan', 'version': 1, 'status': 'draft'};
      return {'plan': savedPlan};
    }
    throw const AuthorizationFailure('Unavailable in this isolated UI test.');
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Repository repository,
  String path, {
  bool submittedIntake = false,
  ClientIntake? assignedIntake,
}) async {
  final container = ProviderContainer(
    overrides: [
      staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
      emptyPackageCatalogOverride,
      intakeWorkspaceRepositoryProvider.overrideWithValue(
        _SavedIntake(repository, submitted: submittedIntake),
      ),
      ownClientIntakeProvider.overrideWith(
        (ref, uid) async => throw const ClientIntakeException(
          ClientIntakeFailure.notFound,
          'Intake unavailable.',
        ),
      ),
      if (assignedIntake != null)
        clientIntakeProvider.overrideWith((ref, access) async {
          expect(access.clientId, assignedIntake.clientId);
          expect(access.viewerId, 'account');
          return assignedIntake;
        }),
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
  testWidgets('My profile includes saved measurements without a package', (
    tester,
  ) async {
    await _open(tester, _Repository(FitNepRole.client), AppRoutes.ownProfile);
    expect(find.text('My profile'), findsOneWidget);
    expect(find.text('Date of birth'), findsOneWidget);
    expect(find.byKey(const ValueKey('height_cm')), findsOneWidget);
    expect(find.text('175'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
  });

  testWidgets('My profile saves personal and health fields on the same page', (
    tester,
  ) async {
    final repository = _Repository(FitNepRole.client)..requireBirthDate = true;
    await _open(tester, repository, AppRoutes.ownProfile);
    final birth = find.widgetWithText(TextFormField, 'Date of birth');
    await tester.enterText(birth, '2000-05-14');
    final save = find.text('Save profile');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repository.dateOfBirth, '2000-05-14');
    expect(tester.widget<TextFormField>(birth).controller?.text, '2000-05-14');
    expect(find.text('My profile'), findsOneWidget);
    expect(find.byKey(const ValueKey('height_cm')), findsOneWidget);
  });

  testWidgets('the dashboard opens the onboarding journey', (tester) async {
    await _open(tester, _Repository(FitNepRole.client), AppRoutes.clientHome);
    final entry = find.text('Continue your onboarding');
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 1 of 6'), findsOneWidget);
    expect(find.text('A little about you'), findsOneWidget);
  });

  testWidgets('legacy intake edit links open the complete prefilled profile', (
    tester,
  ) async {
    await _open(
      tester,
      _Repository(FitNepRole.client),
      AppRoutes.intakeEditor,
      submittedIntake: true,
    );
    expect(find.text('My profile'), findsOneWidget);
    expect(find.text('175'), findsOneWidget);
    expect(find.text('Stay active'), findsOneWidget);
    expect(find.text('Dal bhat'), findsOneWidget);
    expect(find.text('Save profile'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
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
      expect(find.text('Your plan today'), findsOneWidget);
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
    'dietitian plans meals with intake context, copies days, and retries a private draft',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _Repository(FitNepRole.dietitian)..denyRecords = true;
      final container = await _open(
        tester,
        repository,
        '/care/clients/client/records',
        assignedIntake: const ClientIntake(
          clientId: 'client',
          allergies: ['Peanuts'],
          medicalConditions: [],
          sections: [
            ClientIntakeSection(
              title: 'Restrictions',
              fields: [
                ClientIntakeField(
                  label: 'Dietary restrictions',
                  value: 'Vegetarian',
                ),
              ],
            ),
            ClientIntakeSection(
              title: 'Additional information',
              fields: [
                ClientIntakeField(label: 'Food preferences', value: 'Dal bhat'),
              ],
            ),
            ClientIntakeSection(
              title: 'Goals',
              fields: [
                ClientIntakeField(
                  label: 'Fitness goals',
                  value: 'Maintain energy during training',
                ),
              ],
            ),
          ],
          submittedAt: null,
          updatedAt: null,
        ),
      );
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      expect(find.text('Create plan'), findsOneWidget);
      container.read(authorizationRefreshProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(repository.recordRequests, 1);
      await tester.tap(find.text('Create plan'));
      await tester.pumpAndSettle();
      final title = find.widgetWithText(TextFormField, 'Plan title');
      expect(find.text('Peanuts'), findsOneWidget);
      expect(find.text('Vegetarian'), findsOneWidget);
      expect(find.text('Dal bhat'), findsOneWidget);
      expect(find.text('Maintain energy during training'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Allergies')).dx,
        greaterThan(tester.getTopLeft(title).dx),
      );
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a plan title.'), findsOneWidget);
      expect(find.text('Add at least one meal before saving.'), findsOneWidget);
      await tester.enterText(title, 'Training nutrition');

      await tester.tap(find.text('Add meal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save meal'));
      await tester.pumpAndSettle();
      expect(find.text('Set a meal time.'), findsOneWidget);
      expect(find.text('Enter a food name.'), findsOneWidget);
      expect(find.text('Enter a portion.'), findsOneWidget);
      await tester.tap(find.text('Set meal time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Food name'),
        'Oats',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Portion'),
        '1 cup',
      );
      await tester.tap(find.text('Add food'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Food name').last,
        'Banana',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Portion').last,
        '1 small',
      );
      final notes = find.widgetWithText(
        TextFormField,
        'Special notes (optional)',
      );
      await tester.ensureVisible(notes);
      await tester.enterText(notes, 'Serve warm.');
      await tester.tap(find.text('Save meal'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Copy day'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Day 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Day 15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy meals'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next day'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Banana · 1 small'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit breakfast'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Portion').first,
        '2 cups',
      );
      await tester.tap(find.text('Save meal'));
      await tester.pumpAndSettle();

      await tester.binding.setSurfaceSize(const Size(390, 760));
      await tester.pumpAndSettle();
      expect(find.text('Client intake'), findsOneWidget);
      expect(find.text('Peanuts'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Client intake')).dy,
        greaterThan(tester.getTopLeft(title).dy),
      );
      await tester.tap(find.text('Client intake'));
      await tester.pumpAndSettle();
      expect(find.text('Peanuts'), findsNothing);
      expect(find.textContaining('Oats · 2 cups'), findsOneWidget);
      repository.failPlanSave = true;
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(find.text('Draft could not be saved.'), findsOneWidget);
      expect(find.textContaining('Oats · 2 cups'), findsOneWidget);
      repository.failPlanSave = false;
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      final request = repository.updates.last;
      expect(repository.updates, [request, request]);
      expect(
        request,
        allOf(
          containsPair('title', 'Training nutrition'),
          containsPair('draft', true),
          contains('request_id'),
        ),
      );
      final days = request['days'] as List;
      expect(days, hasLength(15));
      const meal = {
        'type': 'breakfast',
        'time': '08:00',
        'foods': [
          {'name': 'Oats', 'portion': '1 cup'},
          {'name': 'Banana', 'portion': '1 small'},
        ],
        'notes': 'Serve warm.',
      };
      expect(days.first, {
        'day': 1,
        'meals': [meal],
      });
      expect(days.last, {
        'day': 15,
        'meals': [meal],
      });
      expect(days[1]['meals'][0]['foods'][0]['portion'], '2 cups');
      expect(days[2], {'day': 3, 'meals': []});
      expect(find.textContaining('Version 1 • Draft'), findsOneWidget);
      await tester.tap(find.text('Edit plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Client intake'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Oats · 1 cup'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'meal editor warns about tagged foods and retains written reasons',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _Repository(FitNepRole.dietitian);
      await _open(
        tester,
        repository,
        '/care/clients/client/records',
        assignedIntake: const ClientIntake(
          clientId: 'client',
          allergies: ['Groundnuts'],
          medicalConditions: [],
          sections: [
            ClientIntakeSection(
              title: 'Restrictions',
              fields: [
                ClientIntakeField(
                  label: 'Dietary restrictions',
                  value: 'Vegan',
                ),
              ],
            ),
          ],
          submittedAt: null,
          updatedAt: null,
        ),
      );
      await tester.tap(find.text('Create plan'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Client meal plan',
      );
      final addMeal = find.text('Add meal');
      await tester.ensureVisible(addMeal);
      await tester.tap(addMeal);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set meal time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final name = find.widgetWithText(TextFormField, 'Food name');
      final portion = find.widgetWithText(TextFormField, 'Portion');
      final tags = find.widgetWithText(
        TextFormField,
        'Ingredient and allergen tags',
      );
      await tester.ensureVisible(name);
      await tester.enterText(name, 'Test lunch');
      await tester.ensureVisible(portion);
      await tester.enterText(portion, '1 serving');
      await tester.ensureVisible(tags);
      await tester.enterText(tags, 'Peanuts, Milk');
      await tester.pumpAndSettle();
      expect(find.text('Allergy conflict: peanut'), findsOneWidget);
      expect(
        find.text("Conflicts with the client's vegan diet"),
        findsOneWidget,
      );

      final reasons = find.widgetWithText(
        TextFormField,
        'Acknowledgement reason',
      );
      await tester.ensureVisible(reasons.first);
      await tester.enterText(reasons.first, 'Checked the recorded allergy.');
      await tester.tap(find.text('Save meal'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unacknowledged food warnings'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.byTooltip('Edit breakfast'));
      await tester.tap(find.byTooltip('Edit breakfast'));
      await tester.pumpAndSettle();
      expect(find.text('Checked the recorded allergy.'), findsOneWidget);
      await tester.ensureVisible(reasons.last);
      await tester.enterText(reasons.last, 'Reviewed the ingredient label.');
      await tester.tap(find.text('Save meal'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unacknowledged food warnings'), findsNothing);
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      final firstDay = (repository.updates.single['days'] as List).first as Map;
      final food = firstDay['meals'][0]['foods'][0];
      expect(food['allergen_tags'], ['Peanuts', 'Milk']);
      expect(food['acknowledgements'], [
        {
          'conflict': 'allergy:peanut',
          'reason': 'Checked the recorded allergy.',
        },
        {
          'conflict': 'restriction:vegan',
          'reason': 'Reviewed the ingredient label.',
        },
      ]);
    },
  );

  testWidgets(
    'the client dashboard nutrition action opens their records and diet plans',
    (tester) async {
      final repository = _Repository(FitNepRole.client);
      await _open(tester, repository, AppRoutes.dashboard);

      final nutrition = find.text('View nutrition');
      await tester.scrollUntilVisible(nutrition, 180);
      await tester.tap(nutrition);
      await tester.pumpAndSettle();

      expect(find.text('Records and diet plans'), findsOneWidget);
      expect(find.text('Create plan'), findsNothing);
      expect(repository.recordRequests, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'record screens distinguish own-client access from assigned-dietitian access',
    (tester) async {
      for (final role in [
        FitNepRole.client,
        FitNepRole.staff,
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
}
