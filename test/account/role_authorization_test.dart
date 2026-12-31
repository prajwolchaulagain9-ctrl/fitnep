import '../support/weight_sources.dart';
import '../support/empty_package_catalog.dart';

import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/admin/providers/package_management_controller.dart';

import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/authentication/data/registration_privacy.dart';
import 'package:fitnep/follow_ups/follow_up_repository.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/client/data/weight_queue_store.dart';
import 'package:fitnep/client/data/weight_repository.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/shared/widgets/role_menu.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/health_assessment/data/intake_workspace_repository.dart';
import 'package:fitnep/health_assessment/data/client_intake_remote_datasource.dart';
import 'package:fitnep/health_assessment/models/client_intake.dart';
import 'package:fitnep/health_assessment/models/client_intake_form.dart';
import 'package:fitnep/notifications/models/notification_destination_record_model.dart';
import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/notifications/data/notification_destination_repository.dart';
import 'package:fitnep/dietitian/providers/dietitian_escalated_requests_controller.dart';
import 'package:fitnep/health_assessment/providers/client_intake_controller.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:fitnep/notifications/providers/notification_destination_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/empty_notifications.dart';

import 'package:fitnep/packages/providers/membership_controller.dart';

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

Map<String, dynamic> _nutritionPlan(String status) => {
  'id': 'plan-1',
  'title': 'Lunch plan',
  'description': 'Include a fruit serving with lunch.',
  'status': status,
  'version': 2,
  'food_items': [
    {
      'food_id': 'bhat-cooked',
      'name': 'Cooked rice',
      'amount': 150,
      'unit': 'g',
      'slot': {'day': 1, 'meal': 'lunch'},
      'nutrition': {
        'standard_portion_size': 100,
        'calories_kcal': 129,
        'protein_g': 2.5,
        'carbohydrates_g': 29.4,
        'fat_g': 0.17,
      },
    },
  ],
};

const _submittedAt = '2026-11-30T12:34:00Z';

class _SubmittedPlanDetails extends Fake
    implements NotificationDestinationRepository {
  _SubmittedPlanDetails(this.plan);

  final Map<String, dynamic> plan;
  String? requestedId;

  @override
  Future<NotificationDestinationRecordModel> getRecord(
    NotificationType type,
    String referenceId,
  ) async {
    requestedId = referenceId;
    return NotificationDestinationRecordModel.fromJson(
      plan,
      type: type,
      referenceId: referenceId,
    );
  }
}

class _Repository extends AuthorizationRepository {
  _Repository(FitNepRole role)
    : account = FitNepAccount.fromJson(_data(role)),
      super(Dio(BaseOptions(baseUrl: 'https://fitnep.test/')), _Firestore());
  FitNepAccount account;
  final changes = StreamController<FitNepAccount?>.broadcast();
  final denied = <String>[];
  final updates = <Map<String, dynamic>>[];
  final requestedPaths = <String>[];
  final planWritePaths = <String>[];
  final assignedQueries = <Map<String, dynamic>>[];
  bool includeAssignedClients = false;
  bool includeRecordClient = false;
  bool includeClientMeasurements = false;
  String? bmiFirstDueDate;
  final auditQueries = <Map<String, dynamic>>[];
  bool denyRecords = false;
  bool failPlanSave = false;
  bool omitSavedPlanFromListing = false;
  Map<String, dynamic>? savedPlan;
  int recordRequests = 0;
  List<Map<String, dynamic>> foodOptions = [];
  List<Map<String, dynamic>> plans = [];
  final plansByClient = <String, List<Map<String, dynamic>>>{};
  String? submitError;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? submitResponse;
  Future<Map<String, dynamic>> Function()? planStatusResponse;
  @override
  Future<FitNepAccount> current() async => account;
  @override
  Stream<FitNepAccount?> watchAccount(String uid) => changes.stream;
  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async => (
    rows: await all('clients/$clientId/diet-plans', 'plans'),
    sessionId: null,
  );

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
    Map<String, dynamic>? extra,
  }) async {
    requestedPaths.add(path);
    if (path == 'profile/me') {
      return {
        'account': _data(account.role),
        'onboarding': {
          'status': 'completed',
          if (includeClientMeasurements) ...{'heightCm': 175, 'weightKg': 68.4},
        },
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
      return {
        'clients': [
          if (includeRecordClient)
            {
              'id': 'client',
              'full_name': 'Record Client',
              'email': 'client@fitnep.test',
            },
        ],
        'next_cursor': null,
      };
    }
    if (path == 'consultations/me' ||
        RegExp(r'^clients/[^/]+/consultations$').hasMatch(path)) {
      return {'consultations': []};
    }
    if (path == 'onboarding/me' ||
        RegExp(r'^clients/[^/]+/onboarding$').hasMatch(path)) {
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
    if (path == 'clients/account/weight-history') {
      return {
        'records': [
          {
            'id': 'weight-1',
            'recorded_at': '2026-11-23T00:00:00Z',
            'details': {'weight_kg': 68.4},
          },
        ],
        'next_cursor': null,
      };
    }
    if (path == 'clients/account/bmi-check-in-schedule') {
      return {
        'schedule': bmiFirstDueDate == null
            ? null
            : {'every_days': 15, 'first_due_date': bmiFirstDueDate},
        'current_check_in': null,
      };
    }
    if (path.endsWith('/diet-plans/food-options') && method == 'GET') {
      return {'foods': foodOptions, 'next_cursor': null};
    }
    if (path.endsWith('/diet-plans') && method == 'GET') {
      final listed = [...(plansByClient[path.split('/')[1]] ?? plans)];
      if (savedPlan case final plan? when !omitSavedPlanFromListing) {
        listed.removeWhere((entry) => entry['id'] == plan['id']);
        listed.add(plan);
      }
      return {'plans': listed, 'next_cursor': null};
    }
    if (path == 'diet-plans/plan' && method == 'GET') {
      if (planStatusResponse case final respond?) return respond();
      return {'diet_plan': plans.single};
    }
    if ((path.endsWith('/diet-plans') && method == 'POST') ||
        (path == 'clients/client/diet-plans/plan' && method == 'PATCH')) {
      planWritePaths.add(path);
      updates.add(data!);
      if (failPlanSave) {
        throw const AuthorizationFailure('Draft could not be saved.');
      }
      if (data['action'] == 'submit') {
        if (submitResponse case final respond?) return respond(data);
        if (submitError case final failure?) {
          throw AuthorizationFailure(failure);
        }
        final submitted = {
          ...(plans.isEmpty ? (savedPlan ?? {'id': 'plan'}) : plans.single),
          'status': 'submitted',
          'submitted_at': _submittedAt,
          'version': 1,
        };
        plans = [submitted];
        return {'plan': submitted};
      }
      final base = plans.isEmpty ? savedPlan : plans.single;
      savedPlan = {
        ...?base,
        ...data,
        'id': base?['id'] ?? 'plan',
        'version': base?['version'] ?? 1,
        'status': 'draft',
      };
      return {'plan': savedPlan};
    }
    throw const AuthorizationFailure('Unavailable in this isolated UI test.');
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Repository repository,
  String path, {
  ClientIntake? assignedIntake,
  NotificationDestinationRepository? planDetails,
}) async {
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
      if (assignedIntake != null)
        clientIntakeProvider.overrideWith((ref, access) async {
          expect(access.clientId, assignedIntake.clientId);
          expect(access.viewerId, 'account');
          return assignedIntake;
        }),
      offlineHostedSessionOverride,
      followUpsProvider.overrideWith((ref, uid) async => const []),
      dietitianEscalatedRequestsControllerProvider.overrideWith(
        (ref) async => const [],
      ),
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      authenticationStateProvider.overrideWith(
        (ref) => Stream.value(_Identity()),
      ),
      authorizationRepositoryProvider.overrideWithValue(repository),
      notificationControllerProvider.overrideWith(EmptyNotifications.new),
      if (planDetails != null)
        notificationDestinationRepositoryProvider.overrideWithValue(
          planDetails,
        ),
      membershipControllerProvider.overrideWith(_EmptyMembership.new),
      weightRepositoryProvider.overrideWithValue(MemoryWeightRepository()),
      weightQueueStoreProvider.overrideWithValue(MemoryWeightQueueStore()),
      // The admin dashboard reads the payment queue and package catalogue.
      paymentReviewQueueProvider.overrideWith((ref, status) async => const []),
      activePackagesProvider.overrideWith((ref) async => const []),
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

Future<void> _revealPlanAction(WidgetTester tester, Finder action) async {
  await tester.scrollUntilVisible(
    action.hitTestable(),
    100,
    scrollable: find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  // Audit logs name other people's actions, so staff see them only while an
  // admin grants access. Taking the grant away must also clear what is already
  // on screen.
  testWidgets(
    "Given staff audit grants, when navigation, filtering, and revocation run, then the grants govern them",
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
      // The staff Home lists the shortcut below its summary tiles.
      await tester.ensureVisible(find.text('Audit logs'));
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

  // A menu item a role may not open would lead to a refused page and reveal
  // that it exists.
  test("Given every role, when its menu shows, then it has only its permitted menu items and valid canonical identifiers", () {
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

  // A demoted person must not keep reading another client's details on a page
  // they already had open.
  testWidgets(
    "Given a live role change, when it happens, then the forbidden page clears and redirects to the new dashboard",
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
      expect(find.byKey(const Key('client_home_greeting')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  // Assigned staff take the only review decision, so both choices must be on
  // the details page.
  testWidgets(
    "Given staff, when they review a submitted version, then they open its details",
    (tester) async {
      final plan = _nutritionPlan('submitted');
      final repository = _Repository(FitNepRole.staff)..plans = [plan];
      final details = _SubmittedPlanDetails(plan);
      await _open(
        tester,
        repository,
        '/care/clients/client/records',
        planDetails: details,
      );

      expect(find.text('Version 2 • Submitted for review'), findsOneWidget);
      expect(find.text('193.5 kcal'), findsNWidgets(2));
      final open = find.text('View plan details');
      await tester.scrollUntilVisible(open, 180);
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      expect(find.text('Approve and publish'), findsOneWidget);
      expect(find.text('Return for changes'), findsOneWidget);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(details.requestedId, 'plan-1');
      expect(find.text('Diet plan details'), findsOneWidget);
      expect(find.text('Lunch plan'), findsOneWidget);
      expect(find.text('193.5 kcal'), findsNWidgets(2));
      expect(find.text('Version history'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Records and diet plans'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  const draftToSubmit = {
    'id': 'plan',
    'title': 'Lunch plan',
    'status': 'draft',
    'revision': 1,
  };
  final submittedPlan = {
    ...draftToSubmit,
    'status': 'submitted',
    'revision': 2,
    'version': 1,
    'submitted_at': _submittedAt,
  };
  final submitButton = find.widgetWithText(TextButton, 'Submit for review');

  // A repeated submit would use an outdated version or notify the reviewers
  // twice.
  testWidgets(
    "Given plan submission, when the user taps submit rapidly, then only one request is sent and progress shows",
    (tester) async {
      final reply = Completer<Map<String, dynamic>>();
      addTearDown(() {
        if (!reply.isCompleted) reply.complete({});
      });
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [draftToSubmit]
        ..submitResponse = (_) => reply.future;
      await _open(tester, repository, '/care/clients/client/records');
      await _revealPlanAction(tester, submitButton);
      await tester.tap(submitButton);
      await tester.tap(submitButton);
      await tester.pump();
      expect(repository.updates, hasLength(1));
      expect(tester.widget<TextButton>(submitButton).onPressed, isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      repository.plans = [submittedPlan];
      reply.complete({'plan': submittedPlan});
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('Submitted for review'), findsOneWidget);
      expect(submitButton, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
