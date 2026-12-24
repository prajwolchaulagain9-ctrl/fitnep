import 'package:fitnep/repo/packages/package_repository.dart';

import '../../support/offline_hosted_session.dart';

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/notifications/pages/notification_destination_page.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/repo/health_assessment/client_intake_repository.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:fitnep/model/notifications/notification_destination_record.dart';
import 'package:fitnep/model/notifications/notification_destination_record_model.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/notifications/notification_model.dart';
import 'package:fitnep/repo/notifications/notification_destination_repository.dart';
import 'package:fitnep/repo/notifications/notification_destination_remote_datasource.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:go_router/go_router.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/notifications/notification_destination_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitnep/view/shared/role_dashboard_app_bar.dart';
import 'package:fitnep/view/staff/pages/staff_home_page.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:intl/intl.dart';

import '../../support/denied_permission_repository.dart';

/// The review screen's plan list and the decision sent from it.
class _ReviewApi extends Fake implements AuthorizationRepository {
  _ReviewApi(this.details, this.plan);

  final _FakeDestinationRepository details;
  final Map<String, dynamic> plan;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    expect(path, 'clients/client-1/diet-plans');
    return [
      {...plan, 'id': 'other', 'title': 'Other plan'},
      plan,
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
    expect(path, 'clients/client-1/diet-plans/record-99');
    expect(method, 'PATCH');
    saved.add(data!);
    plan['status'] = 'published';
    details.planStatus = 'published';
    return {'plan': plan};
  }
}

Future<GoRouter> _openPlanDetails(
  WidgetTester tester,
  _FakeDestinationRepository destination, {
  FitNepRole role = FitNepRole.staff,
  AuthorizationRepository? api,
  ThemeData? theme,
}) async {
  final container = ProviderContainer(
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'viewer',
          role: role,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      notificationDestinationRepositoryProvider.overrideWithValue(destination),
      authorizationRepositoryProvider.overrideWithValue(api ?? _DietPlanApi()),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.goNamed(
    AppRoutes.dietPlanDetailsName,
    pathParameters: const {'id': 'record-99'},
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: theme, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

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

class _StructuredDietPlanApi extends Fake implements AuthorizationRepository {
  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    expect(path, 'diet-plans/plan-77/versions');
    expect(key, 'versions');
    return [
      {
        'version': 2,
        'status': 'draft',
        'previous_version': 1,
        'saved_by_id': 'dietitian-1',
        'saved_by_name': 'Dietitian A',
        'saved_at': '2026-12-02T10:00:00Z',
        'revision_reason': 'Update breakfast time and portion.',
      },
      {
        'version': 1,
        'status': 'published',
        'saved_by_id': 'dietitian-1',
        'saved_by_name': 'Dietitian A',
        'saved_at': '2026-12-01T10:00:00Z',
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
    expect(method, 'GET');
    final version = int.parse(path.split('/').last);
    expect(path, 'diet-plans/plan-77/versions/$version');
    return {
      'diet_plan': {
        'id': 'plan-77',
        'client_id': 'client-1',
        'title': 'Structured meal plan',
        'description': 'Day-wise guidance.',
        'foods': <Map<String, dynamic>>[],
        'status': version == 1 ? 'published' : 'draft',
        'version': version,
        'saved_by_id': 'dietitian-1',
        'saved_by_name': 'Dietitian A',
        'saved_at': version == 1
            ? '2026-12-01T10:00:00Z'
            : '2026-12-02T10:00:00Z',
        'revision_reason': version == 1
            ? null
            : 'Update breakfast time and portion.',
        'days': [
          {
            'day': 1,
            'meals': [
              {
                'title': 'Breakfast',
                'time': version == 1 ? '07:30' : '08:00',
                'items': [
                  {
                    'food_id': 'oats',
                    'name': 'Oats',
                    'amount': version == 1 ? 50 : 60,
                    'unit': 'g',
                  },
                ],
              },
              if (version == 1)
                {
                  'title': 'Lunch',
                  'items': [
                    {
                      'food_id': 'rice',
                      'name': 'Rice',
                      'amount': 1,
                      'unit': 'cup',
                    },
                  ],
                },
              {
                'title': 'Snack',
                'items': [
                  {
                    'food_id': 'apple',
                    'name': 'Apple',
                    'amount': 1,
                    'unit': 'piece',
                  },
                ],
              },
              if (version == 2)
                {
                  'title': 'Dinner',
                  'items': [
                    {
                      'food_id': 'dal',
                      'name': 'Dal',
                      'amount': 1,
                      'unit': 'bowl',
                    },
                  ],
                },
            ],
          },
        ],
      },
    };
  }
}

void main() {
  testWidgets(
    "Given a payment notification, when staff open it, then the requested payment details open",
    (tester) async {
      String? paymentId;
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'admin-1',
              role: FitNepRole.admin,
              auditRead: false,
              paymentsVerify: true,
              plansReview: false,
            ),
          ),
          paymentDetailsProvider.overrideWith((ref, id) async {
            paymentId = id;
            throw const PackageFailure('Test payment response');
          }),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(
        AppRoutes.paymentDetailsName,
        pathParameters: {'id': 'payment-99'},
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(paymentId, 'payment-99');
      expect(find.text('Payment details'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a review submission notification in the dashboard inbox, when staff open it, then the review submission opens",
    (tester) async {
      final submission = NotificationModel.fromJson({
        'id': 'notice-1',
        'recipient_id': 'staff-1',
        'title': 'New Diet Plan Submitted',
        'message':
            'Client: Client A\nDietitian: Dietitian B\nPlan ID: record-99',
        'type': 'diet_plan',
        'reference_id': 'record-99',
        'is_read': false,
        'created_at': '2026-11-30T12:00:00Z',
      });
      final inbox = _SubmissionInbox(submission);
      final destination = _FakeDestinationRepository(includeSubmission: true);
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
          routeSessionProvider.overrideWith(
            (ref) async => (
              uid: 'staff-1',
              role: FitNepRole.staff,
              auditRead: false,
              paymentsVerify: false,
              plansReview: false,
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(inbox),
          notificationDestinationRepositoryProvider.overrideWithValue(
            destination,
          ),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.staffHome);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Staff dashboard'), findsOneWidget);
      // Notifications open from the bell; they are not a staff tab.
      await tester.tap(
        find.byKey(
          RoleDashboardAppBar.notificationsKey(StaffHomePage.keyPrefix),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(submission.message), findsOneWidget);
      expect(
        find.text(
          DateFormat.yMMMd().add_jm().format(submission.createdAt.toLocal()),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(submission.title));
      await tester.pumpAndSettle();

      expect(destination.lastType, NotificationType.dietPlan);
      expect(destination.lastReferenceId, 'record-99');
      expect(inbox.readIds, ['notice-1']);
      expect(find.text('Diet plan details'), findsOneWidget);
      expect(find.text('Submitted for review'), findsOneWidget);
      expect(find.text('Read only'), findsOneWidget);
      expect(find.text('Edit plan'), findsNothing);
      await tester.scrollUntilVisible(find.text('Submission ID'), 200);
      for (final text in [
        'submission-1',
        'record-99',
        'Client A',
        'client-1',
        'Dietitian B',
        'dietitian-1',
        'Draft \u2192 Submitted for review',
        DateFormat.yMMMd().add_jm().format(submission.createdAt.toLocal()),
      ]) {
        expect(find.text(text), findsOneWidget);
      }
    },
  );

  final dayWisePlan = {
    'days': [
      {
        'meals': [
          {'title': 'Breakfast', 'items': <Object>[]},
        ],
      },
    ],
  };
  for (final (layout, content, token) in [
    ('catalogue', <String, dynamic>{}, {'revision': 7}),
    ('day-wise', dayWisePlan, {'version': 2}),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        "Given a $layout plan notification in ${dark ? 'dark' : 'light'} mode at 320 px and 2x text, when staff review the plan, then the review page fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final destination = _FakeDestinationRepository(
            clientId: 'client-1',
            content: content,
          );
          final api = _ReviewApi(destination, {
            'id': 'record-99',
            'title': 'Submitted lunch plan',
            'status': 'submitted',
            'revision': 7,
            'version': 2,
            ...content,
          });
          final router = await _openPlanDetails(
            tester,
            destination,
            api: api,
            theme: dark ? AppTheme.dark : AppTheme.light,
          );
          final review = find.byKey(const Key('review_plan_button'));
          await tester.ensureVisible(review);
          await tester.pumpAndSettle();
          final bounds = tester.getRect(review);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(320));
          await expectLater(tester, meetsGuideline(textContrastGuideline));

          final open = tester.widget<ButtonStyleButton>(review).onPressed!;
          open();
          open();
          await tester.pumpAndSettle();
          expect(
            router.state.uri.toString(),
            '/care/clients/client-1/records?review_plan=record-99',
          );
          expect(find.text('Review diet plan'), findsOneWidget);
          expect(find.text('Other plan'), findsNothing);
          final publish = find.text('Approve and publish');
          await tester.scrollUntilVisible(
            publish,
            150,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(publish);
          await tester.pumpAndSettle();
          await tester.tap(publish);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('publish_plan_confirm')));
          await tester.pumpAndSettle();
          expect(api.saved, [
            {'action': 'publish', ...token},
          ]);

          // One back step returns to the details, which now show the result.
          final loads = destination.requests;
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.text('Diet plan details'), findsOneWidget);
          expect(destination.requests, loads + 1);
          expect(review, findsNothing);
          expect(
            find.text('This plan is not waiting for review.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets(
    "Given a plan review notification, when the user can act on it, then only staff get a review action and only while it applies",
    (tester) async {
      for (final role in [
        FitNepRole.staff,
        FitNepRole.admin,
        FitNepRole.dietitian,
      ]) {
        for (final status in [
          'draft',
          'submitted',
          'returned',
          'approved',
          'published',
        ]) {
          await _openPlanDetails(
            tester,
            _FakeDestinationRepository(
              clientId: 'client-1',
              planStatus: status,
            ),
            role: role,
          );
          final reason = '${role.name}, $status';
          final staff = role == FitNepRole.staff;
          final waiting = status == 'submitted' || status == 'approved';
          expect(
            find.text('Diet plan details'),
            findsOneWidget,
            reason: reason,
          );
          expect(
            find.text('Review this plan'),
            staff && waiting ? findsOneWidget : findsNothing,
            reason: reason,
          );
          expect(
            find.text('This plan is not waiting for review.'),
            staff && !waiting ? findsOneWidget : findsNothing,
            reason: reason,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );

  testWidgets(
    "Given a plan with accepted food warnings, when the reviewer opens plan details, then the warnings are shown",
    (tester) async {
      for (final role in [FitNepRole.staff, FitNepRole.dietitian]) {
        await _openPlanDetails(
          tester,
          _FakeDestinationRepository(
            clientId: 'client-1',
            content: {
              'days': [
                {
                  'day': 1,
                  'meals': [
                    {
                      'type': 'lunch',
                      'time': '',
                      'notes': '',
                      'foods': [
                        {
                          'name': 'Test lunch',
                          'portion': '1 serving',
                          'acknowledgements': [
                            {
                              'conflict': 'allergy:peanut',
                              'reason': 'Checked with the care team.',
                            },
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ),
          role: role,
        );
        final day = find.text('1 meal');
        await tester.scrollUntilVisible(
          day,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(day);
        await tester.pumpAndSettle();
        await tester.tap(day);
        await tester.pumpAndSettle();
        expect(find.textContaining('Test lunch'), findsWidgets);
        expect(
          find.textContaining(
            'Allergy conflict: peanut acknowledged. Checked with the care team.',
          ),
          role == FitNepRole.staff ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    "Given a plan notification where the client is not known, when staff open it, then they get directions",
    (tester) async {
      await _openPlanDetails(tester, _FakeDestinationRepository());
      expect(find.text('Review this plan'), findsNothing);
      expect(
        find.text(
          'To review this plan, open the client from your Clients tab.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "Given a missing or inaccessible plan, when staff open its notification, then no review action is offered",
    (tester) async {
      for (final (failure, title) in [
        (NotificationDestinationFailure.notFound, 'Record not found'),
        (NotificationDestinationFailure.forbidden, 'Access denied'),
      ]) {
        await _openPlanDetails(
          tester,
          _FakeDestinationRepository(
            clientId: 'client-1',
            failure: NotificationDestinationException(failure, 'Unavailable.'),
          ),
        );
        expect(find.text(title), findsOneWidget);
        expect(find.text('Go back'), findsOneWidget);
        expect(find.text('Review this plan'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  final cases = <(String, NotificationType, String)>[
    (
      AppRoutes.dietPlanDetailsName,
      NotificationType.dietPlan,
      'Diet plan details',
    ),
    (AppRoutes.messageThreadName, NotificationType.message, 'Messages'),
    (AppRoutes.taskDetailsName, NotificationType.task, 'Task details'),
  ];

  for (final testCase in cases) {
    testWidgets(
      "Given a registered ${testCase.$2.name} route, when the route opens, then it passes the record ID",
      (tester) async {
        final repository = _FakeDestinationRepository();
        final container = ProviderContainer(
          overrides: [
            offlineHostedSessionOverride,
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
              repository,
            ),
            authorizationRepositoryProvider.overrideWithValue(_DietPlanApi()),
          ],
        );
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);
        router.goNamed(testCase.$1, pathParameters: const {'id': 'record-99'});

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(testCase.$3), findsOneWidget);
        expect(find.text('Reference: record-99'), findsOneWidget);
        expect(repository.lastType, testCase.$2);
        expect(repository.lastReferenceId, 'record-99');
        if (testCase.$2 == NotificationType.dietPlan) {
          expect(find.text('Read only'), findsOneWidget);
          expect(find.text('Submitted for review'), findsOneWidget);
          expect(find.text('Edit plan'), findsNothing);
          expect(find.text('Add meal'), findsNothing);
          await tester.scrollUntilVisible(find.text('Meal 1: Rice'), 150);
          expect(find.text('Meal 1: Rice'), findsOneWidget);
          await tester.tap(find.text('Version history'));
          await tester.pumpAndSettle();
          expect(find.text('Plan version history'), findsOneWidget);
          expect(find.text('Current'), findsOneWidget);
          expect(find.text('Previous version'), findsNWidgets(2));
          expect(find.text('Submitted for review · Read only'), findsOneWidget);
          expect(
            find.textContaining('Returned for changes by Admin Reviewer'),
            findsOneWidget,
          );
          expect(
            find.text('Include a vegetarian lunch option.'),
            findsOneWidget,
          );
          for (final (date, attribution) in [
            ('2026-11-30T12:00:00Z', 'Updated by Dietitian A'),
            ('2026-11-28T12:00:00Z', 'Updated by Dietitian A'),
            ('2026-11-25T12:00:00Z', 'Created by Dietitian B'),
          ]) {
            final savedAt = DateFormat.yMMMd().add_jm().format(
              DateTime.parse(date).toLocal(),
            );
            expect(find.text('$savedAt · $attribution'), findsOneWidget);
          }
          await tester.ensureVisible(find.text('View Version 2'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('View Version 2'));
          await tester.pumpAndSettle();

          expect(find.text('Version 2 – Historical plan'), findsOneWidget);
          expect(find.text('Read only'), findsOneWidget);
          expect(
            find.text('Previous version\nEditing and deletion are disabled.'),
            findsOneWidget,
          );
          expect(find.text('Original lunch plan'), findsOneWidget);
          expect(find.text('Rice and vegetables for lunch.'), findsOneWidget);
          await tester.scrollUntilVisible(find.text('Rice'), 150);
          expect(find.text('Rice'), findsOneWidget);
          expect(find.text('Dietitian A'), findsOneWidget);
          expect(find.textContaining('Nov 28, 2026'), findsOneWidget);
          expect(find.text('Edit plan'), findsNothing);
          expect(find.text('Revise plan'), findsNothing);
          expect(find.text('Delete plan'), findsNothing);
          expect(find.text('Version history'), findsNothing);
          expect(find.text('Restore as new version'), findsNothing);
        }
      },
    );
  }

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

  testWidgets(
    "Given distinct saved versions, when the user compares them, then the differences are shown and a missing version is retried",
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _DietPlanApi()..unavailableVersion = 1;
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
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
            _FakeDestinationRepository(),
          ),
          authorizationRepositoryProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(
        AppRoutes.dietPlanDetailsName,
        pathParameters: {'id': 'record-99'},
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Version history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare versions'));
      await tester.pumpAndSettle();

      final selectors = find.byType(DropdownButton<int>);
      expect(
        tester
            .widget<DropdownButton<int>>(selectors.last)
            .items!
            .map((item) => item.value),
        [3],
      );
      await tester.tap(selectors.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Version 1').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<int>>(selectors.last)
            .items!
            .map((item) => item.value),
        [3, 2],
      );
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      expect(api.requestedVersions, [1, 3]);
      expect(
        find.text('One or both saved versions are unavailable.'),
        findsOneWidget,
      );

      api.unavailableVersion = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(api.requestedVersions, [1, 3, 1, 3]);
      expect(find.text('Plan comparison'), findsOneWidget);
      expect(find.text('Older · Version 1'), findsOneWidget);
      expect(find.text('Newer · Version 3'), findsOneWidget);
      expect(find.text('Nov 25, 2026'), findsOneWidget);
      expect(find.text('Nov 30, 2026'), findsOneWidget);
      expect(find.text('Added items'), findsOneWidget);
      expect(find.text('fruit'), findsOneWidget);
      expect(find.text('Removed items'), findsOneWidget);
      expect(find.text('bread'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Changed items'), 150);
      expect(
        find.text('Before: 2 boiled eggs\nAfter: Oatmeal'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a plan with revision history, when the history opens, then revisions appear in time order with attribution and reviewer details",
    (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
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

      expect(find.text('Revision activity'), findsOneWidget);
      expect(find.text('Audit history from oldest to newest.'), findsOneWidget);
      expect(find.text('Revision to Version 1'), findsOneWidget);
      expect(find.text('Revision to Version 2'), findsOneWidget);
      expect(find.text('Revision to Version 3'), findsOneWidget);
      expect(find.text('New version: Version 1'), findsOneWidget);
      expect(find.text('New version: Version 2'), findsOneWidget);
      expect(find.text('New version: Version 3'), findsOneWidget);
      expect(find.text('Previous version: Version 1'), findsOneWidget);
      expect(find.text('Previous version: Version 2'), findsOneWidget);
      expect(find.textContaining('Recorded at:'), findsNWidgets(3));
      expect(find.text('Dietitian name: Dietitian B'), findsOneWidget);
      expect(find.text('Dietitian name: Dietitian A'), findsNWidgets(2));
      expect(find.text('Dietitian ID: dietitian-1'), findsWidgets);
      expect(
        find.text('Reason for revision: Increase the lunch portion.'),
        findsOneWidget,
      );
      expect(
        find.text('Revision reason: Increase the lunch portion.'),
        findsOneWidget,
      );
      expect(find.text('Submission ID: submission-2'), findsWidgets);
      expect(find.textContaining('Submitted at: Nov 28, 2026'), findsOneWidget);
      expect(find.text('Submitted from: Draft'), findsOneWidget);
      expect(find.text('Submitted by: Dietitian A'), findsOneWidget);
      expect(find.text('Submitted by ID: dietitian-1'), findsOneWidget);
      expect(
        find.text('Reviewer decision: Returned for changes'),
        findsOneWidget,
      );
      expect(find.text('Reviewer name: Admin Reviewer'), findsOneWidget);
      expect(find.text('Reviewer ID: staff-1'), findsWidgets);
      expect(
        find.textContaining('Reviewer decided at: Nov 29, 2026'),
        findsOneWidget,
      );
      expect(
        find.text('Reviewer comments: Include a vegetarian lunch option.'),
        findsOneWidget,
      );

      final first = tester.getTopLeft(find.text('Revision to Version 1'));
      final second = tester.getTopLeft(find.text('Revision to Version 2'));
      final third = tester.getTopLeft(find.text('Revision to Version 3'));
      expect(first.dy, lessThan(second.dy));
      expect(second.dy, lessThan(third.dy));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given structured day-wise versions, when the user compares them, then differences are shown with change labels",
    (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
            authorizationRepositoryProvider.overrideWithValue(
              _StructuredDietPlanApi(),
            ),
          ],
          child: const MaterialApp(
            home: NotificationDestinationPage(
              type: NotificationType.dietPlan,
              referenceId: 'plan-77',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Version history'));
      await tester.pumpAndSettle();

      expect(find.text('Compare versions'), findsOneWidget);
      await tester.tap(find.text('Compare versions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();

      expect(find.text('Plan comparison'), findsOneWidget);
      expect(find.text('Older \u00b7 Version 1'), findsOneWidget);
      expect(find.text('Newer \u00b7 Version 2'), findsOneWidget);
      expect(
        find.text('Reason for revision: Update breakfast time and portion.'),
        findsOneWidget,
      );
      expect(find.text('Added items'), findsOneWidget);
      expect(find.text('Removed items'), findsOneWidget);
      expect(find.text('Changed items'), findsOneWidget);
      expect(find.text('Unchanged items'), findsOneWidget);
      expect(find.text('Added'), findsOneWidget);
      expect(find.text('Removed'), findsOneWidget);
      expect(find.text('Modified'), findsWidgets);
      expect(find.text('Unchanged'), findsOneWidget);
      expect(find.text('Meal time'), findsOneWidget);
      expect(find.text('Portion'), findsOneWidget);
      expect(find.text('Day 1 \u00b7 Dinner'), findsOneWidget);
      expect(find.text('Day 1 \u00b7 Lunch'), findsOneWidget);
      expect(find.text('Before: 07:30\nAfter: 08:00'), findsOneWidget);
      expect(find.text('Before: 50 g\nAfter: 60 g'), findsOneWidget);
      expect(find.text('Dal \u00b7 1 bowl'), findsOneWidget);
      expect(find.text('Rice \u00b7 1 cup'), findsOneWidget);
      expect(find.text('Apple \u00b7 1 piece'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given an assigned dietitian, when the intake opens, then the complete intake is shown with priority health alerts first",
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = ProviderContainer(
        overrides: [
          offlineHostedSessionOverride,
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
            _FakeDestinationRepository(),
          ),
          clientIntakeRepositoryProvider.overrideWithValue(
            _FakeClientIntakeRepository(),
          ),
          authorizationRepositoryProvider.overrideWithValue(_DietPlanApi()),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(
        AppRoutes.dietitianAssignedClientName,
        pathParameters: const {'id': 'client-1'},
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final records = find.text('Records and diet plans');
      expect(records.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(records).dy,
        lessThan(tester.getTopLeft(find.text('Open full intake form')).dy),
      );
      await tester.tap(records);
      await tester.pumpAndSettle();
      expect(find.text('Meal plan management'), findsOneWidget);
      expect(find.text('No diet plans have been assigned.'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();

      expect(find.text('Open full intake form'), findsOneWidget);
      await tester.tap(find.text('Open full intake form'));
      await tester.pumpAndSettle();

      expect(find.text('Client intake form'), findsOneWidget);
      expect(find.text('Allergies'), findsOneWidget);
      expect(find.text('Peanuts'), findsOneWidget);
      expect(find.text('Medical conditions'), findsOneWidget);
      expect(find.text('Type 2 diabetes'), findsOneWidget);
      expect(find.text('Health information'), findsOneWidget);
      expect(find.text('Goals'), findsOneWidget);
      expect(find.text('Restrictions'), findsOneWidget);
      expect(find.text('168 cm'), findsOneWidget);
      expect(find.text('Improve glucose control'), findsOneWidget);
      expect(find.text('Vegetarian'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Allergies')).dy,
        lessThan(tester.getTopLeft(find.text('Health information')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Medical conditions')).dy,
        lessThan(tester.getTopLeft(find.text('Health information')).dy),
      );
    },
  );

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

class _SubmissionInbox extends Fake implements NotificationRepository {
  _SubmissionInbox(this.submission);

  final NotificationEntity submission;
  final readIds = <String>[];

  @override
  Future<List<NotificationEntity>> getNotifications() async => [submission];

  @override
  Future<void> markAsRead(String notificationId) async {
    readIds.add(notificationId);
  }
}

class _FakeDestinationRepository implements NotificationDestinationRepository {
  _FakeDestinationRepository({
    this.includeSubmission = false,
    this.planStatus = 'submitted',
    this.clientId,
    this.content,
    this.failure,
  });

  final String? clientId;
  final Map<String, dynamic>? content;
  final NotificationDestinationException? failure;
  int requests = 0;

  final bool includeSubmission;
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
    if (failure case final failure?) throw failure;
    lastReferenceId = referenceId;
    if (type == NotificationType.dietPlan) {
      return NotificationDestinationRecordModel.fromJson(
        {
          'id': referenceId,
          'title': 'Submitted lunch plan',
          'status': planStatus,
          'revision': 7,
          'client_id': ?clientId,
          ...?content,
          if (includeSubmission)
            'submission': {
              'submission_id': 'submission-1',
              'plan_id': referenceId,
              'client_id': 'client-1',
              'client_name': 'Client A',
              'dietitian_id': 'dietitian-1',
              'dietitian_name': 'Dietitian B',
              'previous_status': 'draft',
              'new_status': 'submitted',
              'submitted_at': '2026-11-30T12:00:00Z',
            },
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

class _FakeClientIntakeRepository implements ClientIntakeRepository {
  @override
  Future<ClientIntake> updateReview({
    required String clientId,
    required ClientIntakeReviewAction action,
    String? note,
    int? expectedVersion,
    int? expectedReviewRevision,
  }) => getAssignedClientIntake(clientId);

  @override
  Future<ClientIntake> getAssignedClientIntake(String clientId) async {
    return ClientIntake(
      clientId: clientId,
      allergies: const ['Peanuts'],
      medicalConditions: const ['Type 2 diabetes'],
      submittedAt: DateTime.parse('2026-11-20T08:00:00.000Z'),
      updatedAt: null,
      sections: const [
        ClientIntakeSection(
          title: 'Health information',
          fields: [ClientIntakeField(label: 'Height', value: '168 cm')],
        ),
        ClientIntakeSection(
          title: 'Goals',
          fields: [
            ClientIntakeField(
              label: 'Primary goal',
              value: 'Improve glucose control',
            ),
          ],
        ),
        ClientIntakeSection(
          title: 'Restrictions',
          fields: [ClientIntakeField(label: 'Dietary', value: 'Vegetarian')],
        ),
      ],
    );
  }
}
