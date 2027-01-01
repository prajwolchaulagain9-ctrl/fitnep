import '../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/notifications/screens/notification_destination_page.dart';
import 'package:fitnep/shared/data/firebase_providers.dart';
import 'package:fitnep/notifications/models/notification_destination_record.dart';
import 'package:fitnep/notifications/models/notification_destination_record_model.dart';
import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/notifications/data/notification_destination_repository.dart';
import 'package:fitnep/notifications/providers/notification_destination_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';

import '../support/denied_permission_repository.dart';

class _DietPlanApi extends Fake implements AuthorizationRepository {
  int? unavailableVersion;
  int restoreRequests = 0;
  Completer<void>? restoreResponse;
  bool restored = false;
  final requestedVersions = <int>[];

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async =>
      (rows: const <Map<String, dynamic>>[], sessionId: null);

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    if (path == 'clients/client-1/diet-plans' && key == 'plans' ||
        path == 'clients/client-1/records/nutrition-records' &&
            key == 'records') {
      return [];
    }
    expect(path, 'diet-plans/record-99/versions');
    expect(key, 'versions');
    return [
      if (restored)
        {
          'version': 4,
          'status': 'draft',
          'restored_from_version': 1,
          'saved_by_id': 'dietitian-1',
          'saved_by_name': 'Dietitian A',
          'saved_at': '2026-12-03T12:00:00Z',
        },
      {
        'version': 3,
        'status': 'published',
        'previous_version': 2,
        'saved_by_id': 'dietitian-1',
        'saved_by_name': 'Dietitian A',
        'saved_at': '2026-11-30T12:00:00Z',
        'revision_reason': 'Increase the lunch portion.',
      },
      {
        'version': 2,
        'status': 'submitted',
        'previous_version': 1,
        'saved_by_id': 'dietitian-1',
        'saved_by_name': 'Dietitian A',
        'saved_at': '2026-11-28T12:00:00Z',
        'submission': {
          'submission_id': 'submission-2',
          'submitted_at': '2026-11-28T12:05:00Z',
          'previous_status': 'draft',
          'dietitian_id': 'dietitian-1',
          'dietitian_name': 'Dietitian A',
        },
        'review': {
          'status': 'returned',
          'reason': 'Include a vegetarian lunch option.',
          'comments': 'Include a vegetarian lunch option.',
          'decided_by_id': 'staff-1',
          'decided_by_name': 'Admin Reviewer',
          'decided_at': '2026-11-29T12:00:00Z',
        },
      },
      {
        'version': 1,
        'status': 'published',
        'saved_by_id': 'dietitian-2',
        'saved_by_name': 'Dietitian B',
        'saved_at': '2026-11-25T12:00:00Z',
      },
    ];
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (method == 'POST') {
      expect(path, 'diet-plans/record-99/versions/1/restore');
      expect(data, {'revision': 7});
      restoreRequests++;
      await restoreResponse?.future;
      restored = true;
      return {'version': 4};
    }
    final version = int.parse(path.split('/').last);
    expect(path, 'diet-plans/record-99/versions/$version');
    expect(method, 'GET');
    expect(data, isNull);
    requestedVersions.add(version);
    if (version == unavailableVersion) return {};
    return {
      'diet_plan': {
        'id': 'record-99',
        'title': version == 2 ? 'Original lunch plan' : 'Daily meal plan',
        'description': switch (version) {
          1 => 'Breakfast: 2 boiled eggs\nLunch: Rice and chicken\nDinner: Salad and bread',
          2 => 'Rice and vegetables for lunch.',
          3 =>
            'Breakfast: Oatmeal\nLunch: Rice, chicken and fruit\nDinner: Salad',
          _ => throw StateError('Unexpected version $version'),
        },
        'foods': [
          if (version == 2) {'id': 'rice', 'name': 'Rice'},
        ],
        'status': version == 2 ? 'submitted' : 'published',
        'version': version,
        'saved_by_name': 'Dietitian A',
        'saved_at': switch (version) {
          1 => '2026-11-25T12:00:00Z',
          2 => '2026-11-28T12:00:00Z',
          _ => '2026-11-30T12:00:00Z',
        },
      },
    };
  }
}

void main() {
  // A restore adds a new version and keeps the older ones, and it must wait for
  // the confirmation.
  testWidgets(
    "Given historical plan versions, when the user confirms a restore, then the restore runs and version history refreshes",
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _DietPlanApi();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith(
              (ref) async => (
                uid: 'dietitian-1',
                role: FitNepRole.dietitian,
                auditRead: false,
                paymentsVerify: false,
                plansReview: false,
              ),
            ),
            notificationDestinationRepositoryProvider.overrideWithValue(
              _FakeDestinationRepository(planStatus: 'published'),
            ),
            authorizationRepositoryProvider.overrideWithValue(api),
          ],
          child: const MaterialApp(
            home: NotificationDestinationPage(
              type: NotificationType.dietPlan,
              referenceId: 'record-99',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Version history'));
      await tester.pumpAndSettle();
      expect(
        find.text('Reason for revision: Increase the lunch portion.'),
        findsOneWidget,
      );
      expect(find.text('Revised from Version 2'), findsOneWidget);
      await tester.tap(find.text('View Version 3'));
      await tester.pumpAndSettle();
      final restore = find.text('Restore as new version');
      expect(restore, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final originalVersion = find.text('View Version 1');
      await tester.scrollUntilVisible(originalVersion, 120);
      await tester.pumpAndSettle();
      await tester.tap(originalVersion);
      await tester.pumpAndSettle();
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(find.text('Restore Version 1?'), findsOneWidget);
      expect(find.textContaining('Existing versions'), findsOneWidget);
      expect(api.restoreRequests, 0);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.restoreRequests, 0);
      api.restoreResponse = Completer<void>();
      await tester.tap(restore);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm restore'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(api.restoreRequests, 1);
      api.restoreResponse!.completeError(StateError('Server unavailable'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not confirm the restore'),
        findsOneWidget,
      );
      expect(find.text('Version 1 – Historical plan'), findsOneWidget);
      expect(api.restored, isFalse);
      ScaffoldMessenger.of(tester.element(restore)).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      api.restoreResponse = null;
      await tester.tap(restore);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm restore'));
      await tester.pumpAndSettle();

      expect(api.restoreRequests, 2);
      expect(find.text('Plan version history'), findsOneWidget);
      expect(find.text('View Version 4'), findsOneWidget);
      expect(find.text('Restored from Version 1'), findsOneWidget);
      expect(find.textContaining('Restored by Dietitian A'), findsOneWidget);
      expect(find.text('Restored Version 1 as Version 4.'), findsOneWidget);
      await tester.scrollUntilVisible(originalVersion, 120);
      await tester.pumpAndSettle();
      expect(originalVersion, findsOneWidget);
    },
  );

  // A link from a notification is no permission: access is decided by who is
  // signed in at that moment, before the record is loaded.
  testWidgets(
    "Given a direct link, when the user role changes or the user signs out, then the link enforces the change",
    (tester) async {
      final auth = _RouteAuth();
      addTearDown(auth.users.close);
      final repository = _FakeDestinationRepository();
      final sessions = StreamProvider<RouteSession?>(
        (ref) => auth.users.stream.map(
          (user) => user == null
              ? null
              : (
                  uid: user.uid,
                  role: parseRole((user as _RouteUser).role),
                  auditRead: false,
                  paymentsVerify: false,
                  plansReview: false,
                ),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
          firebaseInitializationProvider.overrideWith((ref) async {}),
          firebaseAuthProvider.overrideWithValue(auth),
          authorizationRepositoryProvider.overrideWithValue(
            DeniedPermissionRepository(),
          ),
          routeSessionProvider.overrideWith((ref) async {
            final state = ref.watch(sessions);
            return state.isLoading
                ? await ref.watch(sessions.future)
                : state.requireValue;
          }),
          notificationDestinationRepositoryProvider.overrideWithValue(
            repository,
          ),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(
        AppRoutes.messageThreadName,
        pathParameters: {'id': 'one'},
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      auth.users.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Sign in required'), findsOneWidget);

      auth.users.add(_RouteUser('unassigned'));
      await tester.pumpAndSettle();
      expect(find.text('Access denied'), findsOneWidget);
      expect(repository.lastReferenceId, isNull);

      auth.users.add(_RouteUser('dietitian'));
      await tester.pumpAndSettle();
      expect(find.text('Loaded record'), findsOneWidget);

      for (final path in [
        AppRoutes.adminClients,
        AppRoutes.adminStaffAccounts,
        AppRoutes.adminStaffHistory,
        AppRoutes.adminPackages,
        AppRoutes.adminPackageHistory,
        AppRoutes.adminCreatePackage,
        AppRoutes.adminEditPackage('package-1'),
        AppRoutes.clientPackages,
        AppRoutes.clientMembership,
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(find.text('Access denied'), findsOneWidget, reason: path);
        expect(tester.takeException(), isNull, reason: path);
      }

      auth.users.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Sign in required'), findsOneWidget);
    },
  );
}

class _RouteAuth extends Fake implements FirebaseAuth {
  final users = StreamController<User?>();
  User? _currentUser;

  @override
  User? get currentUser => _currentUser;

  @override
  Stream<User?> idTokenChanges() async* {
    await for (final user in users.stream) {
      _currentUser = user;
      yield user;
    }
  }
}

class _RouteUser extends Fake implements User {
  _RouteUser(this.role);

  final String role;

  @override
  String get uid => 'account-1';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async =>
      _RoleToken(role);
}

class _RoleToken extends Fake implements IdTokenResult {
  _RoleToken(this.role);

  final String role;

  @override
  Map<String, dynamic> get claims => {'role': role};
}

class _FakeDestinationRepository implements NotificationDestinationRepository {
  _FakeDestinationRepository({this.planStatus = 'submitted'});

  int requests = 0;

  String planStatus;
  NotificationType? lastType;
  String? lastReferenceId;

  @override
  Future<NotificationDestinationRecord> getRecord(
    NotificationType type,
    String referenceId,
  ) async {
    lastType = type;
    requests++;
    lastReferenceId = referenceId;
    if (type == NotificationType.dietPlan) {
      return NotificationDestinationRecordModel.fromJson(
        {
          'id': referenceId,
          'title': 'Submitted lunch plan',
          'status': planStatus,
          'revision': 7,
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
        type: type,
        referenceId: referenceId,
      );
    }
    return NotificationDestinationRecord(
      id: referenceId,
      title: 'Loaded record',
      description: null,
      fields: const [],
    );
  }
}
