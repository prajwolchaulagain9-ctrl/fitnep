import '../support/weight_sources.dart';
import '../support/empty_package_catalog.dart';

import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/viewmodel/admin/package_management_controller.dart';

import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:fitnep/viewmodel/authorization/authorization_refresh.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/follow_ups.dart';
import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/repo/health_assessment/intake_workspace_repository.dart';
import 'package:fitnep/repo/health_assessment/client_intake_remote_datasource.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/model/notifications/notification_destination_record_model.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/repo/notifications/notification_destination_repository.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_destination_controller.dart';
import 'package:fitnep/view/nutrition/pages/diet_plan_builder_page.dart';
import 'package:fitnep/view/nutrition/widgets/plan_changes_requested.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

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

Map<String, dynamic> _structuredDraft() => {
  'id': 'plan',
  'title': 'Existing 15-day draft',
  'status': 'draft',
  'version': 1,
  'days': List.generate(15, (index) => {'day': index + 1, 'meals': []}),
};

const _submittedAt = '2026-11-30T12:34:00Z';
const _submissionConfirmation =
    'Diet plan successfully submitted for staff review.';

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
  testWidgets(
    "Given the My profile page, when it opens without a package, then saved health information opens",
    (tester) async {
      await _open(tester, _Repository(FitNepRole.client), AppRoutes.ownProfile);
      expect(find.text('My profile'), findsOneWidget);
      expect(find.text('Date of birth'), findsOneWidget);
      expect(find.byKey(const ValueKey('height_cm')), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Health information'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Health information'));
      await tester.pumpAndSettle();
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(find.text('175'), findsOneWidget);
    },
  );

  testWidgets(
    "Given the dashboard, when the user opens the intake form, then it opens directly",
    (tester) async {
      await _open(tester, _Repository(FitNepRole.client), AppRoutes.clientHome);
      final intake = find.text('Health intake');
      await tester.scrollUntilVisible(
        intake.hitTestable(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(intake);
      await tester.pumpAndSettle();
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(find.text('175'), findsOneWidget);
    },
  );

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
  for (final role in FitNepRole.values) {
    testWidgets(
      "Given ${role.name} login, when it succeeds, then its dashboard opens and restricted navigation is rejected",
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
          role == FitNepRole.client
              ? find.byKey(const Key('client_home_greeting'))
              : find.text('${role.label} dashboard'),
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
  testWidgets(
    "Given assigned clients, when the list loads, then it uses server filters and loads subsequent pages",
    (tester) async {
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
    },
  );

  testWidgets(
    "Given assigned clients, when the page resumes, then the list refreshes and shows an empty assignment",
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
    "Given an admin client-list entry point, when a non-admin role tries it, then it remains guarded for every non-admin role",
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
  testWidgets(
    "Given admin role selection, when it is confirmed, then an authenticated backend operation is sent",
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

  testWidgets(
    "Given an admin role change, when it is cancelled, then the displayed server role is preserved",
    (tester) async {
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
    },
  );
  testWidgets(
    "Given a role change, when it happens, then administrative dialogs close and restricted content is removed",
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
    "Given a dietitian, when they plan meals with intake context, copy days, and retry a private draft, then each action works",
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      // New plans start in the Diet Plan Builder; a stored 15-day plan keeps
      // its own editor, with the intake context, food warnings and day copy.
      final repository = _Repository(FitNepRole.dietitian)
        ..denyRecords = true
        ..includeRecordClient = true
        ..plans = [_structuredDraft()];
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
      expect(find.byKey(_newDietPlan), findsOneWidget);
      expect(repository.recordRequests, 0);
      await tester.tap(find.byTooltip('Show records'));
      await tester.pumpAndSettle();
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
      container.read(authorizationRefreshProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(repository.recordRequests, 1);
      await tester.tap(find.byTooltip('Hide records'));
      await tester.pumpAndSettle();
      final editPlan = find.text('Edit plan');
      await tester.scrollUntilVisible(editPlan, 150);
      await tester.pump();
      await tester.tap(editPlan);
      await tester.pumpAndSettle();
      expect(find.text('Edit diet plan'), findsOneWidget);
      final title = find.widgetWithText(TextFormField, 'Plan title');
      await tester.enterText(title, '');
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
      // Meal times are not part of a FitNep plan; only the foods are required.
      expect(find.text('Set a meal time.'), findsNothing);
      expect(find.text('Set meal time'), findsNothing);
      expect(find.text('Enter a food name.'), findsOneWidget);
      expect(find.text('Enter a portion.'), findsOneWidget);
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
      // The retry repeats the same request for the same plan version.
      expect(repository.planWritePaths, everyElement(_structuredPlanPath));
      expect(
        request,
        allOf(
          containsPair('title', 'Training nutrition'),
          containsPair('draft', true),
          containsPair('version', 1),
        ),
      );
      final days = request['days'] as List;
      expect(days, hasLength(15));
      // No meal time is asked for or saved.
      const meal = {
        'type': 'breakfast',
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
      expect(find.text('Draft'), findsOneWidget);
      await tester.ensureVisible(find.text('Edit plan'));
      await tester.pumpAndSettle();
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
    "Given the current plan, when the dietitian revises it, then a draft is saved, not a snapshot",
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [
          {
            'id': 'plan',
            'title': 'Current meal plan',
            'description': 'Current meal plan details.',
            'status': 'published',
            'version': 3,
            'revision': 7,
          },
        ];
      await _open(tester, repository, '/care/clients/client/records');
      await tester.ensureVisible(find.text('Revise plan'));
      await tester.tap(find.text('Revise plan'));
      await tester.pumpAndSettle();
      final reasonDialog = find.byKey(const Key('revision_reason_dialog'));
      await tester.enterText(
        find.descendant(of: reasonDialog, matching: find.byType(TextField)),
        'Update the meal plan',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Revise diet plan'), findsOneWidget);
      expect(
        find.textContaining('Saved versions stay unchanged.'),
        findsOneWidget,
      );
      expect(find.text('Current meal plan details.'), findsWidgets);
      await tester.enterText(
        find.byType(TextFormField).first,
        'Revised meal plan',
      );
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(repository.updates.single, {
        'title': 'Revised meal plan',
        'description': 'Current meal plan details.',
        'food_ids': [],
        'meal_days': List.generate(15, (_) => {'meals': []}),
        'draft': true,
        'revision': 7,
        'revision_reason': 'Update the meal plan',
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final (layout, content, hasNote)
      in <(String, Map<String, dynamic>, bool)>[
        ('catalogue', {}, true),
        (
          'day-wise',
          {
            'days': [
              {
                'meals': [
                  {'title': 'Lunch', 'items': <Map<String, dynamic>>[]},
                ],
              },
            ],
          },
          true,
        ),
        (
          '15-day',
          {
            'days': [
              for (var day = 1; day <= 15; day++)
                {'day': day, 'meals': <Map<String, dynamic>>[]},
            ],
          },
          true,
        ),
        ('unreturned', {}, false),
      ]) {
    testWidgets(
      "Given the $layout plan editor, when it opens, then it shows the correction note: $hasNote",
      (tester) async {
        const note = 'Add a snack on day 2.';
        final repository = _Repository(FitNepRole.dietitian)
          ..plans = [
            {
              'id': 'plan',
              'title': 'Weekly plan',
              'description': 'Lunch plan',
              'status': 'draft',
              'version': 1,
              'revision': 1,
              'return_reason': hasNote ? note : null,
              if (hasNote) 'revision_reason': 'An earlier revision reason',
              ...content,
            },
          ];
        await _open(
          tester,
          repository,
          '/care/clients/client/records',
          assignedIntake: const ClientIntake(
            clientId: 'client',
            allergies: [],
            medicalConditions: [],
            sections: [],
            submittedAt: null,
            updatedAt: null,
          ),
        );
        await tester.ensureVisible(find.text('Edit plan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit plan'));
        await tester.pumpAndSettle();
        expect(find.text('Edit diet plan'), findsOneWidget);
        final panel = find.byKey(const Key('plan_changes_requested'));
        expect(panel, hasNote ? findsOneWidget : findsNothing);
        if (hasNote) {
          expect(
            find.descendant(of: panel, matching: find.text(note)),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    "Given the correction note at a 320 px screen and 2x text, when it shows, then it fits the screen",
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: PlanChangesRequested(
                    plan: {'return_reason': 'Change this meal. ' * 27},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Changes requested'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    "Given the meal plan editor, when a dietitian removes or acknowledges a conflict, then the conflict changes as chosen",
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [
          {
            'id': 'plan',
            'title': 'Weekly plan',
            'description': 'Lunch plan',
            'status': 'draft',
            'revision': 1,
          },
        ]
        ..foodOptions = [
          {
            'id': 'peanut-bar',
            'name': 'Peanut bar',
            'conflicts': ['Peanuts'],
            'restriction_conflicts': ['Dairy-free'],
          },
          {'id': 'rice', 'name': 'Rice', 'conflicts': <String>[]},
        ];
      await _open(tester, repository, '/care/clients/client/records');
      expect(find.text('Meal plan management'), findsOneWidget);
      await tester.ensureVisible(find.text('Edit plan'));
      await tester.tap(find.text('Edit plan'));
      await tester.pumpAndSettle();
      final picker = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(DropdownButton<String>),
      );
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Peanut bar').last);
      await tester.pumpAndSettle();
      expect(
        find.text('Allergy conflict detected: Peanut bar contains Peanuts.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Dietary restriction conflict: Peanut bar conflicts with Dairy-free.',
        ),
        findsOneWidget,
      );
      final removeFood = find.text('Remove food');
      await tester.ensureVisible(removeFood);
      await tester.tap(removeFood);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      expect(find.textContaining('Allergy conflict detected'), findsNothing);
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Peanut bar').last);
      await tester.pumpAndSettle();
      final acknowledge = find.text('Acknowledge');
      await tester.ensureVisible(acknowledge);
      await tester.tap(acknowledge);
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(
        FilledButton,
        'Confirm acknowledgement',
      );
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Reason for keeping this food (required)',
        ),
        'Synthetic test reason',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rice').last);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(2));

      final addMeal = find.text('Add meal');
      await tester.ensureVisible(addMeal);
      await tester.tap(addMeal);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rice').last);
      await tester.pumpAndSettle();

      final dayPicker = find.byType(DropdownButton<int>).first;
      await tester.ensureVisible(dayPicker);
      await tester.tap(dayPicker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day 2 (0 meals)').last);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rice').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Weekly plan');
      await tester.enterText(find.byType(TextFormField).last, 'Lunch plan');
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(repository.updates.single['food_ids'], isEmpty);
      expect(repository.updates.single['meal_days'], [
        {
          'meals': [
            {
              'food_ids': ['peanut-bar', 'rice'],
            },
            {
              'food_ids': ['rice'],
            },
          ],
        },
        {
          'meals': [
            {
              'food_ids': ['rice'],
            },
          ],
        },
        for (var index = 2; index < 15; index++) {'meals': []},
      ]);
      expect(repository.updates.single['food_acknowledgements'], [
        {
          'food_id': 'peanut-bar',
          'allergens': ['Peanuts'],
          'restrictions': ['Dairy-free'],
          'reason': 'Synthetic test reason',
        },
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  // Fix 9: the earliest editor, for stored plans with `foods` / `meal_days`.
  group('earliest plan editor acknowledgements', () {
    const newReason = 'Confirmed again with the doctor.';
    const acknowledgedText = 'Peanut bar: Food warning acknowledged.';
    const pendingText =
        'Peanut bar: Acknowledgement will be recorded when you save the draft.';
    final acknowledge = find.text('Acknowledge');
    final blocked = find.textContaining('Write a new reason before saving');
    const payload = {
      'food_id': 'peanut-bar',
      'allergens': ['Peanuts'],
      'reason': newReason,
    };

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// Opens a saved draft. Each entry of [days] lists that day's meals.
    Future<_Repository> open(
      WidgetTester tester,
      List<List<List<String>>> days, {
      List<String> unscheduled = const [],
      List<String> acknowledged = const ['peanut-bar'],
      String twinName = 'Peanut mix',
    }) async {
      final names = {
        'peanut-bar': 'Peanut bar',
        'peanut-twin': twinName,
        'rice': 'Rice',
      };
      final used = {
        ...unscheduled,
        for (final meals in days)
          for (final meal in meals) ...meal,
      };
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [
          {
            'id': 'plan',
            'title': 'Weekly plan',
            'description': 'Lunch plan',
            'status': 'draft',
            'revision': 1,
            'foods': [
              for (final id in used)
                {
                  'id': id,
                  'name': names[id],
                  if (acknowledged.contains(id))
                    'acknowledgement': {
                      'dietitian_id': 'account',
                      'allergens': ['Peanuts'],
                    },
                },
            ],
            'meal_days': [
              for (final meals in days)
                {
                  'meals': [
                    for (final meal in meals) {'food_ids': meal},
                  ],
                },
            ],
          },
        ]
        ..foodOptions = [
          for (final MapEntry(key: id, value: name) in names.entries)
            {
              'id': id,
              'name': name,
              'conflicts': [if (id != 'rice') 'Peanuts'],
              'restriction_conflicts': <String>[],
            },
        ];
      await _open(tester, repository, '/care/clients/client/records');
      await tap(tester, find.text('Edit plan'));
      return repository;
    }

    Future<void> add(WidgetTester tester, String name) async {
      await tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    Future<void> removeChip(WidgetTester tester, String name) =>
        tap(tester, find.byTooltip('Remove $name').first);

    Future<void> writeReason(
      WidgetTester tester, [
      String reason = newReason,
    ]) async {
      await tap(tester, acknowledge);
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Reason for keeping this food (required)',
        ),
        reason,
      );
      await tester.pump();
      await tap(tester, find.text('Confirm acknowledgement'));
    }

    Future<void> save(WidgetTester tester) =>
        tap(tester, find.text('Save draft'));

    testWidgets(
      "Given an untouched plan, when it is saved, then it saves as before",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
        ]);
        expect(find.text(acknowledgedText), findsOneWidget);
        await save(tester);
        final update = repository.updates.single;
        expect(update.containsKey('food_acknowledgements'), isFalse);
        expect((update['meal_days'] as List).first, {
          'meals': [
            {
              'food_ids': ['peanut-bar', 'rice'],
            },
          ],
        });
      },
    );

    testWidgets(
      "Given a conflict acknowledged on several uses, when one use is removed, then the acknowledgement stays for the others",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
          [
            ['peanut-bar'],
          ],
        ]);
        await removeChip(tester, 'Peanut bar');
        await add(tester, 'Peanut bar');
        expect(find.text(acknowledgedText), findsOneWidget);
        expect(acknowledge, findsNothing);
        await save(tester);
        expect(
          repository.updates.single.containsKey('food_acknowledgements'),
          isFalse,
        );
      },
    );

    testWidgets(
      "Given a new reason, when it is written and one use is removed, then it covers every use and outlives one",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar'],
            ['peanut-bar'],
          ],
        ], acknowledged: const []);
        await writeReason(tester);
        await tap(tester, find.text('Remove meal'));
        expect(find.text(pendingText), findsOneWidget);
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given a food added back after its last use, when it returns, then it needs a new reason",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
        ]);
        await removeChip(tester, 'Peanut bar');
        await add(tester, 'Peanut bar');
        expect(find.text(acknowledgedText), findsNothing);
        expect(acknowledge, findsOneWidget);

        await save(tester);
        expect(repository.updates, isEmpty);
        expect(blocked, findsOneWidget);
        expect(tester.widget<Text>(blocked).data, contains('Peanut bar'));

        await writeReason(tester);
        expect(blocked, findsNothing);
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given an unresolved conflict, when the user tries to save from another day, then saving is blocked",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar'],
          ],
          [
            ['rice'],
          ],
        ]);
        await removeChip(tester, 'Peanut bar');
        await add(tester, 'Peanut bar');
        await tap(tester, find.byType(DropdownButton<int>).first);
        await tester.tap(find.text('Day 2 (1 meals)').last);
        await tester.pumpAndSettle();
        await save(tester);
        expect(repository.updates, isEmpty);
        expect(blocked, findsOneWidget);
      },
    );

    testWidgets(
      "Given a reason written before a food was removed, when the food returns, then the old reason is not reused",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
        ]);
        // Twice: the saved acknowledgement, then the one written here.
        for (final reason in ['First reason', newReason]) {
          await removeChip(tester, 'Peanut bar');
          await add(tester, 'Peanut bar');
          expect(find.text(pendingText), findsNothing);
          await save(tester);
          expect(repository.updates, isEmpty);
          await writeReason(tester, reason);
          expect(find.text(pendingText), findsOneWidget);
        }
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given a meal holding the last use of some foods, when the meal is removed, then foods whose last use it held are cleared",
      (tester) async {
        final repository = await open(
          tester,
          [
            [
              ['peanut-bar', 'peanut-twin'],
              ['peanut-twin'],
            ],
          ],
          acknowledged: ['peanut-bar', 'peanut-twin'],
        );
        await tap(tester, find.text('Remove meal'));
        expect(
          find.text('Peanut mix: Food warning acknowledged.'),
          findsOneWidget,
        );
        await add(tester, 'Peanut bar');
        expect(find.text(acknowledgedText), findsNothing);
        await save(tester);
        expect(repository.updates, isEmpty);
        expect(
          tester.widget<Text>(blocked).data,
          isNot(contains('Peanut mix')),
        );
        await writeReason(tester);
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given a food with the same name, when it has its own acknowledgement, then it keeps its own acknowledgement",
      (tester) async {
        final repository = await open(
          tester,
          [
            [
              ['peanut-bar', 'peanut-twin'],
            ],
          ],
          acknowledged: ['peanut-bar', 'peanut-twin'],
          twinName: 'Peanut bar',
        );
        expect(find.text(acknowledgedText), findsNWidgets(2));
        await removeChip(tester, 'Peanut bar');
        await add(tester, 'Peanut bar');
        expect(find.text(acknowledgedText), findsOneWidget);
        await writeReason(tester);
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given a food removed for good, when it is removed, then it needs no reason",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
        ]);
        await removeChip(tester, 'Peanut bar');
        await save(tester);
        expect(
          repository.updates.single.containsKey('food_acknowledgements'),
          isFalse,
        );
      },
    );

    testWidgets(
      "Given a conflict that ends and returns, when it returns, then it needs a new reason",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar', 'rice'],
          ],
        ]);
        expect(find.text(acknowledgedText), findsOneWidget);
        final conflicting = repository.foodOptions;
        // A failed save reloads the food list, here with the allergy gone and
        // then reported again.
        repository.failPlanSave = true;
        repository.foodOptions = [
          for (final food in conflicting) {...food, 'conflicts': <String>[]},
        ];
        await save(tester);
        expect(find.text('Draft could not be saved.'), findsOneWidget);
        expect(find.text(acknowledgedText), findsNothing);
        expect(acknowledge, findsNothing);
        repository.foodOptions = conflicting;
        await save(tester);
        expect(find.text(acknowledgedText), findsNothing);
        expect(acknowledge, findsOneWidget);

        repository
          ..failPlanSave = false
          ..updates.clear();
        await save(tester);
        expect(repository.updates, isEmpty);
        expect(blocked, findsOneWidget);
        await writeReason(tester);
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
      },
    );

    testWidgets(
      "Given a save is refused, when the user retries, then the written reason is kept for the retry",
      (tester) async {
        final repository = await open(tester, [
          [
            ['peanut-bar'],
          ],
        ], acknowledged: const []);
        await writeReason(tester);
        repository.failPlanSave = true;
        await save(tester);
        expect(find.text('Draft could not be saved.'), findsOneWidget);
        expect(find.text(pendingText), findsOneWidget);
        repository
          ..failPlanSave = false
          ..updates.clear();
        await save(tester);
        expect(repository.updates.single['food_acknowledgements'], [payload]);
        expect(find.text('Save draft'), findsNothing);
      },
    );

    testWidgets(
      "Given an unscheduled food, when it is moved into a meal, then the move is not a removal",
      (tester) async {
        final repository = await open(
          tester,
          const [],
          unscheduled: ['peanut-bar'],
        );
        await add(tester, 'Peanut bar');
        expect(find.text(acknowledgedText), findsOneWidget);
        await save(tester);
        expect(repository.updates.single['food_ids'], isEmpty);
        expect(
          repository.updates.single.containsKey('food_acknowledgements'),
          isFalse,
        );
      },
    );
  });

  testWidgets(
    "Given the meal editor, when tagged foods show, then it warns about them and keeps written reasons",
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _Repository(FitNepRole.dietitian)
        ..includeRecordClient = true
        ..plans = [_structuredDraft()];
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
      // A stored 15-day plan opens its own editor, which keeps the
      // written food warnings.
      final editPlan = find.text('Edit plan');
      await tester.scrollUntilVisible(editPlan, 150);
      await tester.tap(editPlan);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Client meal plan',
      );
      final addMeal = find.text('Add meal');
      await tester.ensureVisible(addMeal);
      await tester.tap(addMeal);
      await tester.pumpAndSettle();
      // No clock-time picker is required for a FitNep meal.
      expect(find.text('Set meal time'), findsNothing);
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
      expect(repository.planWritePaths, [_structuredPlanPath]);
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
    "Given a client, when the My Plan tab opens, then their records and diet plans open",
    (tester) async {
      final repository = _Repository(FitNepRole.client);
      await _open(tester, repository, AppRoutes.dashboard);

      // Nutrition is no longer repeated on Home; My Plan holds it.
      expect(find.text('View nutrition'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('client_tab_plan')));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'My Plan'), findsOneWidget);
      expect(find.text('Published diet plans'), findsOneWidget);
      expect(
        find.textContaining('No published diet plans yet.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('No entries yet for nutrition records.'),
        200,
      );
      expect(
        find.text('No entries yet for nutrition records.'),
        findsOneWidget,
      );
      expect(find.byKey(_newDietPlan), findsNothing);
      expect(find.text('Approve and publish'), findsNothing);
      expect(repository.recordRequests, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    "Given a client, when they open their profile and reach weight history from Home, then both open",
    (tester) async {
      final repository = _Repository(FitNepRole.client)
        ..includeClientMeasurements = true
        ..bmiFirstDueDate = nepalWallClock(DateTime.now())
            .toIso8601String()
            .substring(0, 10);
      final container = await _open(tester, repository, AppRoutes.clientHome);
      // Profile opens from the avatar beside the bell; it is not a tab.
      expect(find.byKey(const ValueKey('client_tab_profile')), findsNothing);
      // It opens the account menu; Profile is its only item.
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProfileAvatarButton.profileItemKey));
      await tester.pumpAndSettle();
      expect(find.text('My profile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('client_tab_home')));
      await tester.pumpAndSettle();

      final weight = find.byKey(const Key('client_home_weight_tile'));
      await tester.scrollUntilVisible(weight.hitTestable(), 180);
      await tester.pumpAndSettle();
      await tester.tap(weight);
      await tester.pumpAndSettle();
      expect(find.byType(ClientWellnessPage), findsOneWidget);
      expect(
        repository.requestedPaths,
        contains('clients/account/weight-history'),
      );
      final checkIn = find.text('Record check-in');
      await tester.scrollUntilVisible(
        checkIn.hitTestable(),
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(checkIn);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'BMI check-in'), findsOneWidget);
      expect(
        find.textContaining('Confirm or update your height'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      final entry = find.widgetWithText(ListTile, 'Weight · 68.4 kg');
      await tester.scrollUntilVisible(entry, 200);
      expect(entry, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    "Given a published plan, when a client views it, then meal and daily totals show",
    (tester) async {
      final repository = _Repository(FitNepRole.client)
        ..plans = [_nutritionPlan('published')];
      await _open(tester, repository, AppRoutes.clientRecords);
      final meals = find.widgetWithText(ChoiceChip, 'Meals');
      await tester.ensureVisible(meals);
      await tester.tap(meals);
      await tester.pumpAndSettle();

      expect(find.text('Version 2 • Published'), findsOneWidget);
      expect(find.text('193.5 kcal'), findsNWidgets(2));
      expect(find.text('3.75 g protein'), findsNWidgets(2));
      expect(find.text('Approve and publish'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    "Given a dietitian, when they start a new plan in the Diet Plan Builder, then the builder opens",
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian);
      await _open(tester, repository, '/care/clients/client/records');
      // One entry point replaces "Create new plan" and "New 15-day plan".
      expect(find.text('New nutrition plan'), findsNothing);
      expect(find.text('New 15-day plan'), findsNothing);
      await tester.ensureVisible(find.byKey(_newDietPlan));
      await tester.tap(find.byKey(_newDietPlan));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plan_start_dialog')), findsOneWidget);
      expect(find.byKey(const Key('plan_start_template')), findsOneWidget);
      await tester.tap(find.byKey(const Key('plan_start_blank')));
      await tester.pumpAndSettle();

      // A blank plan: 15 days, each with the standard meals.
      expect(find.text('New diet plan'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('plan_builder_day_count')),
          matching: find.text('15 days'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('Plan day')), findsOneWidget);
      // The whole day's schedule, one card per meal (Phase 2, 2026-12-18).
      expect(find.byKey(const Key('plan_full_day')), findsOneWidget);
      expect(find.byKey(const ValueKey('plan_meal_card_0')), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Nutrition draft',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'General guidance (optional)'),
        'Meal notes',
      );
      await tester.pumpAndSettle();

      // A failed save keeps the builder open and is retried with the same
      // request ID, so it can never create a second plan.
      repository.failPlanSave = true;
      final save = find.byKey(const Key('plan_builder_save'));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Draft could not be saved.'), findsOneWidget);
      expect(find.byKey(const Key('plan_builder_save')), findsOneWidget);
      repository.failPlanSave = false;
      await tester.tap(save);
      await tester.pumpAndSettle();
      final payload = repository.updates.last;
      expect(repository.updates, [payload, payload]);
      expect(
        repository.planWritePaths,
        everyElement('clients/client/diet-plans'),
      );
      expect(
        payload,
        allOf(
          containsPair('title', 'Nutrition draft'),
          containsPair('description', 'Meal notes'),
          containsPair('draft', true),
          contains('request_id'),
        ),
      );
      final days = payload['days'] as List;
      expect(days, hasLength(15));
      for (final day in days.cast<Map>()) {
        final meals = (day['meals'] as List).cast<Map>();
        expect(meals.map((meal) => meal['title']), [
          'Early Morning',
          'Breakfast',
          'Lunch',
          'Snack',
          'Dinner',
        ]);
        for (final meal in meals) {
          expect(
            meal,
            allOf(
              containsPair('items', isEmpty),
              containsPair(
                'reminder_id',
                matches(r'^meal-[A-Za-z0-9_-]{1,64}$'),
              ),
            ),
          );
        }
      }
      // Back on the client's records, with the new draft listed.
      // Let the saved-draft message time out before the tree is removed.
      await tester.pump(const Duration(seconds: 10));
      expect(find.byKey(const Key('plan_builder_save')), findsNothing);
      await tester.scrollUntilVisible(find.text('Nutrition draft'), 180);
      expect(find.text('Nutrition draft'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    "Given an open client, when a new plan is saved, then it is saved for the open client only",
    (tester) async {
      Map<String, dynamic> previousPlan(String id, String title) => {
        'id': id,
        'title': title,
        'description': 'Previous 15-day plan notes',
        'status': 'published',
        'version': 1,
        'created_at': '2026-11-20T00:00:00Z',
        'days': List.generate(15, (index) => {'day': index + 1, 'meals': []}),
      };
      final repository = _Repository(FitNepRole.dietitian)
        ..includeAssignedClients = true
        ..plansByClient['asha'] = [
          previousPlan('asha-plan', 'Asha’s previous schedule'),
          _nutritionPlan('published'),
        ]
        ..plansByClient['hari'] = [
          previousPlan('hari-plan', 'Hari’s previous schedule'),
        ];
      final container = await _open(
        tester,
        repository,
        '/care/clients/asha/records',
      );
      // The client's earlier plans stay on the records page for reference;
      // another client's never appear.
      await tester.scrollUntilVisible(
        find.text('Asha’s previous schedule'),
        180,
      );
      expect(find.text('Asha’s previous schedule'), findsOneWidget);
      expect(find.text('Hari’s previous schedule'), findsNothing);
      final assignedBefore = repository.assignedQueries.length;
      await tester.scrollUntilVisible(find.byKey(_newDietPlan), -180);
      await tester.tap(find.byKey(_newDietPlan));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan_start_blank')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Asha’s new plan',
      );
      // The duration can change before saving; the default is 15 days.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.ensureVisible(find.byKey(const Key('plan_duration_7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan_duration_7')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('plan_builder_day_count')),
          matching: find.text('7 days'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('plan_duration_15')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('plan_builder_save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan_builder_save')));
      await tester.pumpAndSettle();
      expect(repository.planWritePaths, ['clients/asha/diet-plans']);
      expect(repository.updates.single['title'], 'Asha’s new plan');
      expect(repository.updates.single['days'], hasLength(15));
      // Starting a plan reads no assigned-client list (each read is audited).
      expect(repository.assignedQueries, hasLength(assignedBefore));
      expect(
        container
            .read(appRouterProvider)
            .routeInformationProvider
            .value
            .uri
            .path,
        '/care/clients/asha/records',
      );
      // Let the saved-draft message time out before the tree is removed.
      await tester.pump(const Duration(seconds: 10));
      final newPlan = find.text('Asha’s new plan');
      await tester.scrollUntilVisible(newPlan, 180);
      expect(newPlan, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    "Given Previous Plans, when it opens, then it lists each assigned client and their plans",
    (tester) async {
      Map<String, dynamic> previousPlan(String id, String title) => {
        'id': id,
        'title': title,
        'description': 'Previous plan notes',
        'status': 'published',
        'version': 1,
        'created_at': '2026-11-20T00:00:00Z',
        'days': List.generate(15, (index) => {'day': index + 1, 'meals': []}),
      };
      final hariPlan = {
        ...previousPlan('hari-plan', 'Hari’s published one-day plan'),
        'days': [
          {'day': 1, 'meals': []},
        ],
      };
      final repository = _Repository(FitNepRole.dietitian)
        ..includeAssignedClients = true
        ..plansByClient['asha'] = [
          previousPlan('asha-plan', 'Asha’s previous schedule'),
          {
            ...previousPlan('asha-recent', 'Asha’s latest schedule'),
            'created_at': '2026-11-18T00:00:00Z',
            'published_at': '2026-11-25T00:00:00Z',
          },
          _nutritionPlan('published'),
        ]
        ..plansByClient['hari'] = [];
      final planDetails = _SubmittedPlanDetails(hariPlan);
      final container = await _open(
        tester,
        repository,
        '/care/clients/asha/records',
        planDetails: planDetails,
        assignedIntake: const ClientIntake(
          clientId: 'hari',
          allergies: [],
          medicalConditions: [],
          sections: [],
          submittedAt: null,
          updatedAt: null,
        ),
      );
      await tester.tap(find.text('Previous Plans'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Previous Plans'), findsOneWidget);
      expect(find.text('Plan history'), findsOneWidget);
      expect(repository.assignedQueries.map((query) => query['after']), [
        null,
        'asha',
      ]);
      expect(find.text('Asha Sharma'), findsOneWidget);
      expect(find.text('Asha’s previous schedule'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Asha’s latest schedule'),
          matching: find.textContaining('Active plan'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Active plan'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Asha’s latest schedule')).dy,
        lessThan(tester.getTopLeft(find.text('Asha’s previous schedule')).dy),
      );
      expect(find.text('Lunch plan'), findsOneWidget);

      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hari Sharma').last);
      await tester.pumpAndSettle();
      expect(find.text('Asha’s previous schedule'), findsNothing);
      expect(find.text('Asha’s latest schedule'), findsNothing);
      expect(find.text('Lunch plan'), findsNothing);
      expect(find.text('No plans for this client yet.'), findsOneWidget);
      repository.plansByClient['hari'] = [hariPlan];
      await tester.tap(find.byTooltip('Refresh plan history'));
      await tester.pumpAndSettle();
      expect(find.text('No plans for this client yet.'), findsNothing);
      expect(find.text('Hari’s published one-day plan'), findsOneWidget);
      expect(find.text('Shared meal photos'), findsNothing);
      expect(repository.requestedPaths, contains('clients/hari/diet-plans'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      repository.plansByClient['hari']!.add(
        previousPlan('hari-follow-up', 'Hari’s follow-up plan'),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Hari’s follow-up plan'), findsOneWidget);

      await tester.tap(find.text('Hari’s published one-day plan'));
      await tester.pumpAndSettle();
      expect(planDetails.requestedId, 'hari-plan');
      expect(find.text('Previous plan notes'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Continue to editor starts a new draft for the chosen client in the
      // Diet Plan Builder (Fix 2), checked against that client's intake: the
      // intake override above expects client "hari" and viewer "account".
      await tester.tap(find.text('Continue to editor'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plan_start_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('plan_start_blank')));
      await tester.pumpAndSettle();
      expect(find.text('Create New Plan'), findsNothing);
      var builder = tester.widget<DietPlanBuilderPage>(
        find.byType(DietPlanBuilderPage),
      );
      expect(builder.clientId, 'hari');
      expect(builder.viewerId, 'account');
      expect(builder.plan, isNull);
      expect(find.text('New diet plan'), findsOneWidget);
      expect(
        find.byKey(const Key('plan_builder_checks_unavailable')),
        findsNothing,
      );

      // Closing the builder returns to Previous Plans and saves nothing.
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(DietPlanBuilderPage), findsNothing);
      expect(find.widgetWithText(AppBar, 'Previous Plans'), findsOneWidget);
      expect(repository.planWritePaths, isEmpty);

      await tester.tap(find.text('Continue to editor'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan_start_blank')));
      await tester.pumpAndSettle();
      builder = tester.widget<DietPlanBuilderPage>(
        find.byType(DietPlanBuilderPage),
      );
      expect(builder.clientId, 'hari');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Plan title'),
        'Hari’s new plan',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'General guidance (optional)'),
        'Focus on breakfast consistency.',
      );
      await tester.pumpAndSettle();
      final save = find.byKey(const Key('plan_builder_save'));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.planWritePaths, ['clients/hari/diet-plans']);
      expect(
        repository.requestedPaths.where((path) => path.contains('meal-photos')),
        isEmpty,
      );
      final payload = repository.updates.single;
      expect(
        payload,
        allOf(
          containsPair('title', 'Hari’s new plan'),
          containsPair('description', 'Focus on breakfast consistency.'),
          containsPair('draft', true),
          contains('request_id'),
        ),
      );
      expect(payload.containsKey('food_items'), isFalse);
      expect(payload.containsKey('food_acknowledgements'), isFalse);
      final days = payload['days'] as List;
      expect(days, hasLength(15));
      expect(
        days.map((day) => (day['meals'] as List).map((meal) => meal['title'])),
        everyElement(contains('Breakfast')),
      );
      expect(
        container
            .read(appRouterProvider)
            .routeInformationProvider
            .value
            .uri
            .path,
        '/care/clients/hari/records',
      );
      final newPlan = find.text('Hari’s new plan');
      await tester.scrollUntilVisible(newPlan, 180);
      expect(newPlan, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    "Given an admin, when they open a submitted plan, then they read it without review actions",
    (tester) async {
      final repository = _Repository(FitNepRole.admin)
        ..plans = [_nutritionPlan('submitted')];
      await _open(tester, repository, '${AppRoutes.adminClients}/client/plans');

      expect(find.widgetWithText(AppBar, 'Diet plans'), findsOneWidget);
      expect(find.text('Version 2 • Submitted for review'), findsOneWidget);
      expect(find.text('193.5 kcal'), findsNWidgets(2));
      expect(find.text('44.1 g carbs'), findsNWidgets(2));
      // Only assigned staff decide on a plan.
      expect(find.text('Approve and publish'), findsNothing);
      expect(find.text('Publish plan'), findsNothing);
      expect(find.text('Return for changes'), findsNothing);
      expect(repository.requestedPaths, contains('clients/client/diet-plans'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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

  testWidgets(
    "Given a saved draft, when it opens, then the meal editor opens and can be changed",
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [
          {
            'id': 'plan',
            'title': 'Lunch plan',
            'description': 'Draft notes',
            'status': 'draft',
            'revision': 1,
            'foods': [
              {'id': 'rice', 'name': 'Rice'},
            ],
            'meal_days': [
              {
                'meals': [
                  {
                    'food_ids': ['rice'],
                  },
                ],
              },
            ],
          },
        ];
      await _open(tester, repository, '/care/clients/client/records');
      expect(find.text('Draft'), findsOneWidget);
      final edit = find.text('Edit plan');
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(edit);
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.text('Edit diet plan'), findsOneWidget);
      for (final label in ['Add meal', 'Remove meal']) {
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, label))
              .onPressed,
          isNotNull,
        );
      }
      await tester.enterText(
        find.byType(TextFormField).last,
        'Edited draft notes',
      );
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(
        repository.updates.single,
        containsPair('description', 'Edited draft notes'),
      );
      expect(repository.updates.single, containsPair('draft', true));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  final submissionTime = DateFormat.yMMMd().add_jm().format(
    DateTime.parse(_submittedAt).toLocal(),
  );

  testWidgets(
    "Given plan submission, when validation fails and then succeeds, then validation errors show and the plan becomes read-only on success",
    (tester) async {
      const failure =
          'Add at least one meal to days 2, 15.\n'
          'Allergy conflict detected: Peanut oil contains Peanuts.';
      final repository = _Repository(FitNepRole.dietitian)
        ..submitError = failure
        ..plans = [
          {
            'id': 'plan',
            'title': 'Draft plan',
            'status': 'draft',
            'revision': 1,
          },
        ];
      await _open(tester, repository, '/care/clients/client/records');
      final submit = find.text('Submit for review');
      await _revealPlanAction(tester, submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text(failure), findsOneWidget);
      expect(find.text(_submissionConfirmation), findsNothing);
      expect(find.text('Submitted on $submissionTime'), findsNothing);
      expect(repository.updates.single, {'action': 'submit', 'revision': 1});
      expect(find.text('Draft'), findsOneWidget);
      repository.submitError = null;
      repository.submitResponse = (_) async => {
        'plan': repository.plans.single,
      };
      await _revealPlanAction(tester, submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not confirm the submission.'),
        findsOneWidget,
      );
      expect(find.text(_submissionConfirmation), findsNothing);

      final reply = Completer<Map<String, dynamic>>();
      addTearDown(() {
        if (!reply.isCompleted) reply.complete({});
      });
      repository.submitResponse = (_) => reply.future;
      await _revealPlanAction(tester, submit);
      await tester.tap(submit);
      await tester.pump();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Edit plan'))
            .onPressed,
        isNull,
      );
      expect(find.text(_submissionConfirmation), findsNothing);
      reply.complete({
        'plan': {
          ...repository.plans.single,
          'status': 'submitted',
          'submitted_at': _submittedAt,
          'version': 1,
          'revision': 2,
        },
      });
      await tester.pumpAndSettle();
      expect(find.text(failure), findsNothing);
      expect(find.text(_submissionConfirmation), findsOneWidget);
      expect(
        find.text('Version 1 \u2022 Submitted for review'),
        findsOneWidget,
      );
      expect(find.text('Submitted on $submissionTime'), findsOneWidget);
      expect(find.text('Read only while under review.'), findsOneWidget);
      expect(find.text('View plan details'), findsOneWidget);
      expect(find.text('Draft'), findsNothing);
      expect(find.text('Edit plan'), findsNothing);
      expect(find.text('Revise plan'), findsNothing);
      expect(submit, findsNothing);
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

  testWidgets(
    "Given a fresh app session, when it opens, then the saved confirmation shows and the submitted plan opens",
    (tester) async {
      final repository = _Repository(FitNepRole.dietitian)
        ..plans = [submittedPlan];
      final details = _SubmittedPlanDetails(submittedPlan);
      await _open(
        tester,
        repository,
        '/care/clients/client/records',
        planDetails: details,
      );

      expect(find.text(_submissionConfirmation), findsOneWidget);
      expect(
        find.text('Version 1 \u2022 Submitted for review'),
        findsOneWidget,
      );
      expect(find.text('Submitted on $submissionTime'), findsOneWidget);
      expect(repository.updates, isEmpty);
      final viewPlan = find.text('View plan details');
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(viewPlan);
      await tester.pumpAndSettle();
      await tester.tap(viewPlan);
      await tester.pumpAndSettle();

      expect(details.requestedId, 'plan');
      expect(find.text('Diet plan details'), findsOneWidget);
      expect(find.text('Read only'), findsOneWidget);
      expect(find.text('Submitted for review'), findsOneWidget);
      expect(find.text('Submitted on'), findsOneWidget);
      expect(find.text(submissionTime), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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

  const cases = [
    (
      'disconnection',
      DioExceptionType.connectionError,
      null,
      null,
      'Unable to submit your diet plan. Please check your internet connection and try again.',
    ),
    (
      'timeout',
      DioExceptionType.receiveTimeout,
      null,
      null,
      'The diet plan submission timed out. Please try again.',
    ),
    (
      'server error',
      DioExceptionType.badResponse,
      500,
      null,
      'Unable to submit your diet plan. The server is temporarily unavailable. Please try again.',
    ),
    (
      'database error',
      DioExceptionType.badResponse,
      503,
      'plan-submission-unavailable',
      'Unable to confirm your diet plan submission. The server could not save it or verify the result. Please try again.',
    ),
  ];
  for (final (scenario, type, status, code, message) in cases) {
    testWidgets(
      "Given $scenario, when submit fails, then the draft is preserved and submit is restored for a safe retry",
      (tester) async {
        final repository = _Repository(FitNepRole.dietitian)
          ..plans = [draftToSubmit];
        final transport = AuthorizationRepository(
          repository.dio,
          repository.firestore,
        );
        repository.submitResponse = (data) => transport.request(
          'clients/client/diet-plans/plan',
          method: 'PATCH',
          data: data,
        );
        repository.planStatusResponse = () =>
            transport.request('diet-plans/plan');
        var firstAttempt = true;
        repository.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.method == 'GET') {
                if (type == DioExceptionType.connectionError) {
                  handler.reject(
                    DioException(requestOptions: options, type: type),
                  );
                } else {
                  handler.resolve(
                    Response(
                      requestOptions: options,
                      data: {
                        'data': {
                          'diet_plan': {...draftToSubmit, 'revision': 2},
                        },
                      },
                    ),
                  );
                }
              } else if (firstAttempt) {
                firstAttempt = false;
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: type,
                    response: status == null
                        ? null
                        : Response(
                            requestOptions: options,
                            statusCode: status,
                            data: {'code': code},
                          ),
                  ),
                );
              } else {
                repository.plans = [submittedPlan];
                handler.resolve(
                  Response(
                    requestOptions: options,
                    data: {
                      'data': {'plan': submittedPlan},
                    },
                  ),
                );
              }
            },
          ),
        );

        await _open(tester, repository, '/care/clients/client/records');
        await _revealPlanAction(tester, submitButton);
        await tester.tap(submitButton);
        await tester.pumpAndSettle();
        expect(find.textContaining(message), findsOneWidget);
        expect(find.text('Draft'), findsOneWidget);
        expect(
          repository.requestedPaths.where((path) => path == 'diet-plans/plan'),
          hasLength(1),
        );
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.widget<TextButton>(submitButton).onPressed, isNotNull);
        expect(find.text(_submissionConfirmation), findsNothing);

        await _revealPlanAction(tester, submitButton);
        await tester.tap(submitButton);
        await tester.pumpAndSettle();
        expect(repository.updates, [
          {'action': 'submit', 'revision': 1},
          {
            'action': 'submit',
            'revision': type == DioExceptionType.connectionError ? 1 : 2,
          },
        ]);
        expect(find.textContaining('Submitted for review'), findsOneWidget);
        expect(find.text('Edit plan'), findsNothing);
        expect(submitButton, findsNothing);
        expect(find.text(_submissionConfirmation), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final unavailableChecks in [0, 1, 2]) {
    testWidgets(
      switch (unavailableChecks) {
        0 => 'Given a timeout after commit, when the plan refreshes, then it shows submitted without a second write',
        1 => 'Given an offline status check, when it is retried and a duplicate response arrives, then the plan refreshes',
        _ => 'Given a known duplicate and its status check also fails, when it stays locked, then it remains locked',
      },
      (tester) async {
        final repository = _Repository(FitNepRole.dietitian)
          ..plans = [draftToSubmit];
        final transport = AuthorizationRepository(
          repository.dio,
          repository.firestore,
        );
        repository.submitResponse = (data) => transport.request(
          'clients/client/diet-plans/plan',
          method: 'PATCH',
          data: data,
        );
        var remainingFailures = unavailableChecks;
        repository.planStatusResponse = () async {
          if (remainingFailures > 0) {
            remainingFailures--;
            throw const AuthorizationFailure('No connection.');
          }
          return {'diet_plan': repository.plans.single};
        };
        var firstAttempt = true;
        repository.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (firstAttempt) {
                firstAttempt = false;
                repository.plans = [submittedPlan];
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.receiveTimeout,
                  ),
                );
              } else {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.badResponse,
                    response: Response(
                      requestOptions: options,
                      statusCode: 409,
                      data: {'code': 'plan-already-submitted'},
                    ),
                  ),
                );
              }
            },
          ),
        );

        await _open(tester, repository, '/care/clients/client/records');
        await _revealPlanAction(tester, submitButton);
        await tester.tap(submitButton);
        await tester.pumpAndSettle();
        if (unavailableChecks > 0) {
          expect(
            find.textContaining('Could not verify the current plan status.'),
            findsOneWidget,
          );
          expect(tester.widget<TextButton>(submitButton).onPressed, isNotNull);
          await _revealPlanAction(tester, submitButton);
          await tester.tap(submitButton);
          await tester.pumpAndSettle();
        }
        expect(repository.updates, hasLength(unavailableChecks > 0 ? 2 : 1));
        expect(
          find.textContaining(
            'This diet plan has already been submitted for review.',
          ),
          findsOneWidget,
        );
        if (unavailableChecks == 2) {
          expect(find.text('Status unavailable'), findsOneWidget);
          expect(find.text('Edit plan'), findsNothing);
          expect(submitButton, findsNothing);
          await tester.tap(find.byTooltip('Refresh'));
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('Submitted for review'), findsOneWidget);
        expect(find.text('Edit plan'), findsNothing);
        expect(submitButton, findsNothing);
        expect(find.text(_submissionConfirmation), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    "Given record screens, when access is checked, then own-client access is distinguished from assigned-dietitian access",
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
        expect(find.byKey(_newDietPlan), findsNothing);
        expect(repository.recordRequests, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
  testWidgets(
    "Given staff, when they open assigned records, then they read assigned records and onboarding but not clinical intake",
    (tester) async {
      final repository = _Repository(FitNepRole.staff);
      final container = await _open(tester, repository, AppRoutes.dashboard);
      container.read(appRouterProvider).go('/care/clients/asha/records');
      await tester.pumpAndSettle();
      expect(find.text('Records and diet plans'), findsOneWidget);
      expect(find.byKey(_newDietPlan), findsNothing);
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
    "Given staff assigned-client cards, when they show, then onboarding summaries show and read-only records open",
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
      expect(find.byKey(_newDietPlan), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

const _newDietPlan = Key('records_new_diet_plan');
const _structuredPlanPath = 'clients/client/diet-plans/plan';
