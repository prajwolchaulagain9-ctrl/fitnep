import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/widgets/client_plan_card.dart';
import 'package:fitnep/view/authorization/widgets/diet_plan_meal_widgets.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/health_assessment/client_intake_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _PlansApi extends Fake implements AuthorizationRepository {
  _PlansApi(this.plans);

  final List<Map<String, dynamic>> plans;
  final actions = <String>[];
  final reviewRequests = <Map<String, dynamic>>[];
  final planUpdates = <Map<String, dynamic>>[];
  Map<String, dynamic>? detailOverride;

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async {
    expect(clientId, 'client');
    return (rows: plans, sessionId: null);
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    final plan = plans.single;
    if (method == 'GET') {
      if (path == 'diet-plans/${plan['id']}') {
        return {'diet_plan': detailOverride ?? plan};
      }
      if (path == 'clients/client/profile') {
        return {
          'client': {
            'id': 'client',
            'full_name': 'Record Client',
            'email': 'client@fitnep.test',
          },
        };
      }
    }
    expect(path, 'clients/client/diet-plans/${plan['id']}');
    expect(method, 'PATCH');
    final action = data!['action'] as String?;
    if (action == null) {
      planUpdates.add(data);
      plan.addAll(data);
      plan['status'] = 'draft';
      return {'plan': plan};
    }
    expect(data['revision'], plan['revision']);
    actions.add(action);
    reviewRequests.add(data);
    plan['status'] = switch (action) {
      'return' => 'returned',
      _ => 'published',
    };
    if (action == 'return') plan['return_reason'] = data['reason'];
    plan['revision'] = (plan['revision'] as int) + 1;
    return {'plan': plan};
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    expect(key, 'plans');
    expect(path, 'clients/client/diet-plans');
    return plans;
  }
}

/// Records exactly what is sent when a plan is published, and can refuse it.
class _PublishApi extends _PlansApi {
  _PublishApi(super.plans, {this.failure});

  final AuthorizationRequestFailure? failure;
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    final plan = plans.single;
    expect(path, 'clients/client/diet-plans/${plan['id']}');
    expect(method, 'PATCH');
    requests.add(data!);
    if (failure case final failure?) throw failure;
    plan['status'] = 'published';
    return {'plan': plan};
  }
}

/// Holds the request open so taps made meanwhile can be checked.
class _HeldPublishApi extends _PublishApi {
  _HeldPublishApi(super.plans);

  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    requests.add(data!);
    await release.future;
    plans.single['status'] = switch (data['action']) {
      'return' => 'returned',
      _ => 'published',
    };
    return {'plan': plans.single};
  }

  // No expect() here: it is not allowed while the tester is pumping when the
  // button was pressed directly instead of through tester.tap.
  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => plans;
}

/// Refuses the plan list until [available] is set.
class _UnavailablePlansApi extends _PlansApi {
  _UnavailablePlansApi(super.plans);

  bool available = false;

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => available
      ? plans
      : throw AuthorizationRequestFailure(
          'This record is unavailable.',
          host: 'api.example.test',
          type: DioExceptionType.badResponse,
          statusCode: 403,
        );
}

/// A 15-day plan with a food warning the dietitian accepted.
final _warnedDays = [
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
];
const _warningNote =
    'Allergy conflict: peanut acknowledged. Checked with the care team.';

const _publishDialog = Key('publish_plan_dialog');
const _publishCancel = Key('publish_plan_cancel');
const _publishConfirm = Key('publish_plan_confirm');

List<Map<String, dynamic>> _approvedPlans({String title = 'Week one'}) => [
  {
    'id': 'approved-plan',
    'title': title,
    'status': 'approved',
    'revision': 5,
    'version': 2,
  },
];

List<Map<String, dynamic>> _submittedPlans() => [
  {..._approvedPlans().single, 'status': 'submitted'},
];

Future<void> _pumpPage(
  WidgetTester tester,
  List<Map<String, dynamic>> plans, {
  FitNepRole role = FitNepRole.client,
  _PlansApi? api,
  ThemeData? theme,
  String? reviewPlanId,
  ClientIntake? assignedIntake,
  bool plansOnly = true,
  String? initialCategory,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authorizationRepositoryProvider.overrideWithValue(
          api ?? _PlansApi(plans),
        ),
        routeSessionProvider.overrideWith(
          (_) async => (
            uid: 'client',
            role: role,
            auditRead: false,
            paymentsVerify: false,
            plansReview: false,
          ),
        ),
        if (assignedIntake != null)
          clientIntakeProvider.overrideWith(
            (ref, access) async => assignedIntake,
          ),
      ],
      child: MaterialApp(
        theme: theme,
        home: ClientRecordsPage(
          clientId: 'client',
          plansOnly: plansOnly,
          initialCategory: initialCategory,
          reviewPlanId: reviewPlanId,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (role, offered) in [
    (FitNepRole.admin, false),
    (FitNepRole.staff, true),
    (FitNepRole.dietitian, true),
    (FitNepRole.client, true),
  ]) {
    testWidgets(
      "Given a ${role.name}, when they choose a record category, then Device activity is offered: $offered",
      (tester) async {
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _pumpPage(
          tester,
          const [],
          role: role,
          plansOnly: false,
          // A link to the category does not bring it back either.
          initialCategory: 'activity-data',
        );
        final show = find.byTooltip('Show records');
        if (show.evaluate().isNotEmpty) {
          await tester.tap(show);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        expect(find.text('Nutrition records'), findsWidgets);
        expect(
          find.text('Device activity'),
          offered ? findsWidgets : findsNothing,
        );
      },
    );
  }

  testWidgets(
    "Given a submitted plan, when staff approve and publish it, then both actions complete in one step",
    (tester) async {
      final plans = _submittedPlans();
      final api = _PlansApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
      expect(find.text('Approve plan'), findsNothing);

      await tester.tap(find.text('Approve and publish'));
      await tester.pumpAndSettle();
      expect(find.text('Approve and publish this plan?'), findsOneWidget);
      expect(api.actions, isEmpty);
      await tester.tap(find.byKey(_publishConfirm));
      await tester.pumpAndSettle();

      expect(api.reviewRequests, [
        {'action': 'publish', 'revision': 5},
      ]);
      expect(find.text('Version 2 • Published'), findsOneWidget);
      expect(find.text('Diet plan published to the client.'), findsOneWidget);
      expect(find.text('Approve and publish'), findsNothing);
      expect(find.text('Return for changes'), findsNothing);
    },
  );

  testWidgets(
    "Given an approved plan, when a dietitian opens it, then they see it without a publish action",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'approved-plan',
          'title': 'Week one',
          'status': 'approved',
          'version': 1,
        },
      ], role: FitNepRole.dietitian);

      expect(find.text('Version 1 • Approved'), findsOneWidget);
      expect(find.text('Publish plan'), findsNothing);
    },
  );

  testWidgets(
    "Given a returned plan, when the dietitian revises it, then reviewer comments are shown and a draft is saved",
    (tester) async {
      const note = 'Add a vegetarian dinner on day 3.';
      final plans = <Map<String, dynamic>>[
        {
          'id': 'returned-plan',
          'title': 'Returned plan',
          'description': 'A plan with requested changes.',
          'status': 'returned',
          'version': 2,
          'revision': 4,
          'return_reason': note,
          'returned_by_name': 'Stale Reviewer',
          'returned_at': '2026-12-10T10:00:00Z',
          'dietitian_name': 'Dietitian A',
          'days': [
            for (var day = 1; day <= 15; day++)
              {
                'day': day,
                'meals': day == 3
                    ? [
                        {
                          'type': 'dinner',
                          'foods': [
                            {'name': 'Dal', 'portion': '1 bowl'},
                          ],
                        },
                      ]
                    : <Map<String, dynamic>>[],
              },
          ],
        },
      ];
      final api = _PlansApi(plans);
      // The editor must read the latest note and reviewer from Firestore, not
      // rely on an older list copy.
      api.detailOverride = {
        ...plans.single,
        'returned_by_name': 'Fresh Reviewer',
        'returned_at': '2026-12-11T09:00:00Z',
      };
      await _pumpPage(
        tester,
        plans,
        role: FitNepRole.dietitian,
        api: api,
        assignedIntake: const ClientIntake(
          clientId: 'client',
          allergies: [],
          medicalConditions: [],
          sections: [],
          submittedAt: null,
          updatedAt: null,
        ),
      );

      await tester.scrollUntilVisible(
        find.text('Revise plan'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Revise plan'));
      await tester.pumpAndSettle();
      final reasonDialog = find.byKey(const Key('revision_reason_dialog'));
      await tester.enterText(
        find.descendant(of: reasonDialog, matching: find.byType(TextField)),
        'Address the reviewer feedback',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      final context = find.byKey(const Key('plan_changes_requested'));
      expect(context, findsOneWidget);
      expect(
        find.descendant(
          of: context,
          matching: find.textContaining('Record Client'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: context, matching: find.text('Returned plan')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: context, matching: find.text('Returned')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: context, matching: find.text('Returned on')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: context, matching: find.text(note)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: context, matching: find.text('Reviewer comments')),
        findsOneWidget,
      );
      expect(find.textContaining('Fresh Reviewer'), findsOneWidget);
      expect(find.textContaining('Stale Reviewer'), findsNothing);
      expect(find.textContaining('is not published'), findsOneWidget);

      await tester.enterText(
        find.byType(TextFormField).first,
        'Revised returned plan',
      );
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();

      expect(api.planUpdates, hasLength(1));
      expect(
        api.planUpdates.single['revision_reason'],
        'Address the reviewer feedback',
      );
      expect(api.planUpdates.single['version'], 2);
      expect(api.planUpdates.single['draft'], true);
      expect(plans.single['status'], 'draft');
      expect(plans.single['return_reason'], note);
      expect(find.text('Changes requested: $note'), findsOneWidget);
      expect(api.actions, isEmpty);
    },
  );

  testWidgets(
    "Given a submitted plan, when the user is not staff, then review and publishing are not offered",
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
          await tester.pumpWidget(const SizedBox.shrink());
          await _pumpPage(tester, [
            {
              'id': 'plan-$status',
              'title': 'Week one',
              'status': status,
              'revision': 1,
              'version': 1,
            },
          ], role: role);

          final reason = '${role.name}, $status';
          final staff = role == FitNepRole.staff;
          for (final (action, offered) in [
            ('Approve and publish', staff && status == 'submitted'),
            ('Return for changes', staff && status == 'submitted'),
            // Plans approved before the one-step workflow can still go out.
            ('Publish plan', staff && status == 'approved'),
            ('Approve plan', false),
          ]) {
            expect(
              find.text(action),
              offered ? findsOneWidget : findsNothing,
              reason: '$reason, $action',
            );
          }
          if (role == FitNepRole.admin) {
            expect(find.byType(TextButton), findsNothing, reason: reason);
            expect(find.byType(OutlinedButton), findsNothing, reason: reason);
            expect(find.byType(FilledButton), findsNothing, reason: reason);
          }
          expect(
            find.text('View plan details'),
            role == FitNepRole.admin ? findsNothing : findsOneWidget,
            reason: reason,
          );
          if (role == FitNepRole.staff) {
            for (final action in [
              'Edit plan',
              'Continue editing',
              'Revise plan',
              'Submit for review',
            ]) {
              expect(find.text(action), findsNothing, reason: reason);
            }
            // This confirmation is for the dietitian who submitted the plan.
            expect(find.textContaining('successfully submitted'), findsNothing);
          }
        }
      }
    },
  );

  for (final (name, theme) in [
    ('light', () => AppTheme.light),
    ('dark', () => AppTheme.dark),
  ]) {
    testWidgets(
      "Given accepted food warnings in $name mode at 320 px and 2x text, when staff read them before publishing, then the content fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        for (final reviewPlanId in [null, 'approved-plan']) {
          await tester.pumpWidget(const SizedBox.shrink());
          await _pumpPage(
            tester,
            [
              {..._submittedPlans().single, 'days': _warnedDays},
            ],
            role: FitNepRole.staff,
            theme: theme(),
            reviewPlanId: reviewPlanId,
          );
          for (final tile in ['15-day meal schedule', 'Day 1']) {
            await tester.ensureVisible(find.text(tile));
            await tester.pumpAndSettle();
            await tester.tap(find.text(tile));
            await tester.pumpAndSettle();
          }
          final warning = find.textContaining(_warningNote);
          await tester.ensureVisible(warning);
          await tester.pumpAndSettle();
          final bounds = tester.getRect(warning);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(320));
          expect(find.text('Approve and publish'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets(
    "Given accepted food warnings on a plan, when a client opens the plan, then the client never sees the warnings",
    (tester) async {
      await _pumpPage(tester, [
        {
          ..._submittedPlans().single,
          'description': 'General guidance.',
          'status': 'published',
          'days': _warnedDays,
        },
      ]);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Test lunch'), findsWidgets);
      expect(find.textContaining('acknowledged'), findsNothing);
    },
  );

  testWidgets(
    "Given a submitted plan, when staff return it, then a reason is required",
    (tester) async {
      final plans = _submittedPlans();
      final api = _PlansApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
      final confirm = find.widgetWithText(FilledButton, 'Return plan');

      await tester.tap(find.text('Return for changes'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.reviewRequests, isEmpty);
      expect(find.text('Version 2 • Submitted for review'), findsOneWidget);

      await tester.tap(find.text('Return for changes'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), ' Add a snack. ');
      await tester.pump();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(api.reviewRequests, [
        {'action': 'return', 'revision': 5, 'reason': 'Add a snack.'},
      ]);
      expect(find.text('Version 2 • Returned'), findsOneWidget);
      expect(find.text('Changes requested: Add a snack.'), findsOneWidget);
      expect(find.text('Diet plan returned to the dietitian.'), findsOneWidget);
      expect(find.text('Approve and publish'), findsNothing);
    },
  );

  testWidgets(
    "Given the return form, when staff tap fast, then one request is sent",
    (tester) async {
      final plans = _submittedPlans();
      final api = _HeldPublishApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
      final open = tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Return for changes'),
          )
          .onPressed!;
      open();
      open();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Add a snack.');
      await tester.pump();
      final confirm = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Return plan'),
          )
          .onPressed!;
      confirm();
      confirm();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(ClientRecordsPage), findsOneWidget);
      expect(find.bySemanticsLabel('Saving diet plan'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Approve and publish'),
            )
            .onPressed,
        isNull,
      );
      api.release.complete();
      await tester.pumpAndSettle();
      expect(api.requests, [
        {'action': 'return', 'revision': 5, 'reason': 'Add a snack.'},
      ]);
      expect(find.bySemanticsLabel('Saving diet plan'), findsNothing);
      expect(find.text('Version 2 • Returned'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a notification review, when it opens, then only the requested plan is shown",
    (tester) async {
      final plans = [
        ..._submittedPlans(),
        {..._submittedPlans().single, 'id': 'other', 'title': 'Other plan'},
      ];
      await _pumpPage(
        tester,
        plans,
        role: FitNepRole.staff,
        reviewPlanId: 'approved-plan',
      );
      expect(find.text('Review diet plan'), findsOneWidget);
      expect(find.text('Week one'), findsOneWidget);
      expect(find.text('Other plan'), findsNothing);
      expect(find.text('Approve and publish'), findsOneWidget);
      expect(find.text('Return for changes'), findsOneWidget);
      expect(find.text('View plan details'), findsNothing);
      expect(find.text('This plan is not waiting for review.'), findsNothing);
    },
  );

  testWidgets(
    "Given missing or outdated plan data, when a notification review opens, then it explains the problem",
    (tester) async {
      await _pumpPage(
        tester,
        _submittedPlans(),
        role: FitNepRole.staff,
        reviewPlanId: 'deleted-plan',
      );
      expect(
        find.text('This plan is no longer available to review.'),
        findsOneWidget,
      );
      expect(find.text('Approve and publish'), findsNothing);

      for (final status in ['draft', 'returned', 'published']) {
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpPage(
          tester,
          [
            {..._submittedPlans().single, 'status': status},
          ],
          role: FitNepRole.staff,
          reviewPlanId: 'approved-plan',
        );
        expect(
          find.text('This plan is not waiting for review.'),
          findsOneWidget,
          reason: status,
        );
        expect(find.byType(FilledButton), findsNothing, reason: status);
      }
    },
  );

  testWidgets(
    "Given a notification review loses access, when the user retries, then the review can retry",
    (tester) async {
      final api = _UnavailablePlansApi(_submittedPlans());
      await _pumpPage(
        tester,
        api.plans,
        role: FitNepRole.staff,
        api: api,
        reviewPlanId: 'approved-plan',
      );
      expect(find.text('Could not load diet plans'), findsOneWidget);
      expect(find.text('This record is unavailable.'), findsOneWidget);
      expect(find.textContaining('no longer available'), findsNothing);
      expect(find.text('Approve and publish'), findsNothing);

      api.available = true;
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.text('Approve and publish'), findsOneWidget);
    },
  );

  for (final (name, theme) in [
    ('light', () => AppTheme.light),
    ('dark', () => AppTheme.dark),
  ]) {
    testWidgets(
      "Given the staff review page in $name mode at 320 px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final plans = _submittedPlans();
        final api = _PlansApi(plans);
        await _pumpPage(
          tester,
          plans,
          role: FitNepRole.staff,
          api: api,
          theme: theme(),
        );
        for (final action in [
          'View plan details',
          'Approve and publish',
          'Return for changes',
        ]) {
          final button = find.ancestor(
            of: find.text(action),
            matching: find.bySubtype<ButtonStyleButton>(),
          );
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          expect(button.hitTestable(), findsOneWidget, reason: action);
          final bounds = tester.getRect(button);
          expect(bounds.left, greaterThanOrEqualTo(0), reason: action);
          expect(bounds.right, lessThanOrEqualTo(320), reason: action);
        }
        await tester.tap(find.text('Return for changes'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Add a snack.');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.widgetWithText(FilledButton, 'Return plan'));
        await tester.pumpAndSettle();
        expect(api.actions, ['return']);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given a plan publishing request, when it is sent, then it includes the plan revision and no start date",
    (tester) async {
      for (final (content, expected) in [
        (<String, dynamic>{}, {'action': 'publish', 'revision': 5}),
        (
          <String, dynamic>{
            'days': [
              {
                'meals': [
                  {'title': 'Breakfast', 'note': 'Test meal'},
                ],
              },
            ],
          },
          {'action': 'publish', 'version': 2},
        ),
      ]) {
        final plans = [
          <String, dynamic>{
            'id': 'approved-plan',
            'title': 'Week one',
            'status': 'approved',
            'revision': 5,
            'version': 2,
            ...content,
          },
        ];
        final api = _PublishApi(plans);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
        await tester.ensureVisible(find.text('Publish plan'));
        await tester.tap(find.text('Publish plan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_publishConfirm));
        await tester.pumpAndSettle();

        expect(api.requests, [expected]);
        expect(find.text('Diet plan published to the client.'), findsOneWidget);
      }
    },
  );

  testWidgets(
    "Given the server refuses a publication, when the refusal returns, then the plan stays under review",
    (tester) async {
      const message = 'This plan status changed. Refresh before continuing.';
      final plans = [
        <String, dynamic>{
          'id': 'approved-plan',
          'title': 'Week one',
          'status': 'submitted',
          'revision': 5,
          'version': 2,
        },
      ];
      final api = _PublishApi(
        plans,
        failure: AuthorizationRequestFailure(
          message,
          host: 'api.example.test',
          type: DioExceptionType.badResponse,
          statusCode: 400,
        ),
      );
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
      await tester.tap(find.text('Approve and publish'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_publishConfirm));
      await tester.pumpAndSettle();

      expect(api.requests, hasLength(1));
      expect(find.text(message), findsOneWidget);
      expect(find.text('Version 2 • Submitted for review'), findsOneWidget);
      expect(find.text('Approve and publish'), findsOneWidget);
      expect(find.text('Diet plan published to the client.'), findsNothing);
    },
  );

  testWidgets(
    "Given published plans, when they are shown, then each shows its version and date",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'plan-a',
          'title': 'Plan A',
          'status': 'published',
          'version': 3,
          'published_at': '2026-12-04T12:00:00Z',
        },
        {
          'id': 'plan-b',
          'title': 'Plan B',
          'status': 'published',
          'version': 1,
          'published_at': '2026-12-08T12:00:00Z',
        },
      ]);

      for (final (id, title, details) in [
        ('plan-a', 'Plan A', 'Version 3 • Published Dec 4, 2026'),
        ('plan-b', 'Plan B', 'Version 1 • Published Dec 8, 2026'),
      ]) {
        final card = find.byKey(ValueKey(id));
        expect(card, findsOneWidget);
        for (final text in [title, details]) {
          expect(
            find.descendant(of: card, matching: find.text(text)),
            findsOneWidget,
          );
        }
      }
      expect(find.text('Publish plan'), findsNothing);
    },
  );

  testWidgets(
    "Given the publish confirmation, when it opens, then it explains the plan, version, and Day 1",
    (tester) async {
      final plans = _approvedPlans();
      final api = _PublishApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);
      await tester.tap(find.text('Publish plan'));
      await tester.pumpAndSettle();

      for (final text in [
        'Publish this plan?',
        'Week one',
        'Version 2',
        'The client will be able to see this plan, and today becomes Day 1.',
        'Cancel',
        'Publish',
      ]) {
        expect(
          find.descendant(
            of: find.byKey(_publishDialog),
            matching: find.text(text),
          ),
          findsOneWidget,
          reason: text,
        );
      }
      expect(api.requests, isEmpty);
    },
  );

  testWidgets(
    "Given the publish confirmation, when the user cancels, then nothing is sent and the plan is kept",
    (tester) async {
      final plans = _approvedPlans();
      final api = _PublishApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);

      for (final dismiss in [
        () => tester.tap(find.byKey(_publishCancel)),
        // Tapping outside and the system back button also cancel.
        () => tester.tapAt(const Offset(5, 5)),
        () => tester.binding.handlePopRoute(),
      ]) {
        await tester.tap(find.text('Publish plan'));
        await tester.pumpAndSettle();
        expect(find.byKey(_publishDialog), findsOneWidget);
        await dismiss();
        await tester.pumpAndSettle();

        expect(find.byKey(_publishDialog), findsNothing);
        expect(api.requests, isEmpty);
        expect(plans, _approvedPlans());
        expect(find.text('Version 2 • Approved'), findsOneWidget);
        expect(find.text('Publish plan'), findsOneWidget);
      }
    },
  );

  testWidgets(
    "Given the publish confirmation, when the user taps fast, then one request is sent",
    (tester) async {
      final plans = _approvedPlans();
      final api = _HeldPublishApi(plans);
      await _pumpPage(tester, plans, role: FitNepRole.staff, api: api);

      // Flutter drops a second touch in the same frame, but not a second
      // keyboard or screen-reader activation, so press the buttons directly.
      final publish = find.text('Publish plan');
      final open = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Publish plan'),
          )
          .onPressed!;
      open();
      open();
      await tester.pumpAndSettle();
      expect(find.byKey(_publishDialog), findsOneWidget);
      expect(api.requests, isEmpty);

      final confirm = tester
          .widget<FilledButton>(find.byKey(_publishConfirm))
          .onPressed!;
      confirm();
      confirm();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(_publishDialog), findsNothing);
      expect(find.byType(ClientRecordsPage), findsOneWidget);
      expect(api.requests, [
        {'action': 'publish', 'revision': 5},
      ]);

      // While the request is running the action is unavailable.
      await tester.tap(publish, warnIfMissed: false);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(_publishDialog), findsNothing);

      api.release.complete();
      await tester.pumpAndSettle();
      expect(api.requests, hasLength(1));
      expect(find.text('Version 2 • Published'), findsOneWidget);
      expect(find.text('Diet plan published to the client.'), findsOneWidget);
      expect(find.text('Publish plan'), findsNothing);
    },
  );

  for (final (name, theme) in [
    ('light', () => AppTheme.light),
    ('dark', () => AppTheme.dark),
  ]) {
    testWidgets(
      "Given the publish confirmation in $name mode at 320 px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final plans = [
          {
            ..._submittedPlans().single,
            'title': 'Fifteen-day vegetarian plan with a long descriptive name',
          },
        ];
        final api = _PublishApi(plans);
        await _pumpPage(
          tester,
          plans,
          role: FitNepRole.staff,
          api: api,
          theme: theme(),
        );
        await tester.scrollUntilVisible(
          find.text('Approve and publish'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Approve and publish'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve and publish'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final dialog = find.byKey(_publishDialog);
        expect(Theme.of(tester.element(dialog)).brightness.name, name);
        for (final key in [_publishCancel, _publishConfirm]) {
          final button = find.byKey(key);
          expect(button.hitTestable(), findsOneWidget);
          final bounds = tester.getRect(button);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(320));
          expect(bounds.bottom, lessThanOrEqualTo(568));
        }
        // The explanation can be scrolled into view above the buttons.
        final explanation = find.textContaining('today becomes Day 1');
        await tester.ensureVisible(explanation);
        await tester.pumpAndSettle();
        expect(explanation.hitTestable(), findsOneWidget);
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await tester.tap(find.byKey(_publishConfirm));
        await tester.pumpAndSettle();
        expect(api.requests, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given a published 15-day schedule, when the client opens My Plan, then any day of the schedule opens",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'plan-1',
          'title': '15-day plan',
          'description': 'General dietary guidance.',
          'status': 'published',
          'version': 1,
          'days': [
            {
              'meals': [
                {
                  'title': 'Early morning',
                  'note': 'Warm water first',
                  'items': [
                    {
                      'food_id': 'chiura-taichin',
                      'name': 'Chiura',
                      'unit': 'g',
                      'amount_text': '50–60 gms',
                    },
                  ],
                },
                {
                  'title': 'Breakfast',
                  'items': [
                    {
                      'food_id': 'bhat-cooked',
                      'name': 'Bhat',
                      'unit': 'g',
                      'amount': 150,
                    },
                  ],
                },
              ],
            },
            {
              'meals': [
                {
                  'title': 'Lunch',
                  'items': [
                    {
                      'food_id': 'dudh-cow',
                      'name': 'Dudh',
                      'unit': 'g',
                      'amount_text': '1 glass',
                    },
                  ],
                },
              ],
            },
            for (var day = 3; day < 15; day++) {'meals': []},
            {
              'meals': [
                {'title': 'Dinner', 'note': 'Use the saved portions.'},
              ],
            },
          ],
        },
      ]);

      expect(find.text('Your meal plan is ready'), findsOneWidget);
      await _openMeals(tester);
      expect(find.text('15-day plan'), findsOneWidget);
      expect(find.text('Day 1'), findsOneWidget);
      expect(find.text('Early morning'), findsOneWidget);
      expect(find.text('Warm water first'), findsOneWidget);
      expect(find.text('Chiura'), findsOneWidget);
      expect(find.text('50–60 gms'), findsOneWidget);
      expect(find.text('Bhat'), findsOneWidget);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('Lunch'), findsNothing);
      expect(find.text('Food portions'), findsNothing);
      expect(find.text('Edit plan'), findsNothing);

      await _selectDay(tester, 2);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('1 glass'), findsOneWidget);
      expect(find.text('Breakfast'), findsNothing);

      await _selectDay(tester, 3);
      expect(find.text('No meals planned for this day.'), findsOneWidget);

      await _selectDay(tester, 15);
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('Use the saved portions.'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Overview'));
      await tester.pumpAndSettle();
      expect(find.text('15 days planned'), findsOneWidget);
      await _openMeals(tester);
      expect(find.text('Day 15'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a flat plan without days, when it is shown, then the flat plan card stays unchanged",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'plan-legacy',
          'title': 'Flat plan',
          'description': 'Legacy layout.',
          'status': 'published',
          'version': 1,
          'food_items': [
            {
              'food_id': 'bhat-cooked',
              'name': 'Bhat',
              'unit': 'g',
              'amount': 150,
            },
            {
              'food_id': 'dudh-cow',
              'name': 'Dudh',
              'unit': 'g',
              'amount_text': '1 glass',
            },
          ],
        },
      ]);

      expect(find.text('Legacy layout.'), findsOneWidget);
      await _openMeals(tester);
      expect(find.text('Flat plan'), findsOneWidget);
      expect(find.text('Food portions'), findsOneWidget);
      expect(find.text('Bhat'), findsOneWidget);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('Dudh'), findsOneWidget);
      expect(find.text('1 glass'), findsOneWidget);
      expect(find.text('Day 1'), findsNothing);
    },
  );

  testWidgets(
    "Given several publications, when My Plan opens, then only visible publications are ordered by their dates",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'a-legacy',
          'title': 'Legacy plan',
          'created_at': '2026-12-02T00:00:00Z',
        },
        {
          'id': 'b-older',
          'title': 'Older publication',
          'status': 'published',
          'version': 6,
          'created_at': '2026-12-01T00:00:00Z',
          'published_at': '2026-12-04T00:00:00Z',
        },
        {'id': 'c-approved', 'title': 'Approved only', 'status': 'approved'},
        {
          'id': 'd-locked',
          'title': 'Locked plan',
          'status': 'published',
          'publication_locked': true,
        },
        {
          'id': 'e-current',
          'title': 'Latest publication',
          'status': 'published',
          'version': 2,
          'created_at': '2026-11-30T00:00:00Z',
          'published_at': '2026-12-08T00:00:00Z',
        },
      ]);

      final cards = tester.widgetList<ClientPlanCard>(
        find.byType(ClientPlanCard),
      );
      expect(cards.map((card) => card.plan.id), [
        'e-current',
        'b-older',
        'a-legacy',
      ]);
      expect(cards.first.plan.version, 2);
      expect(cards.first.plan.publishedAt, DateTime.utc(2026, 12, 8));
      expect(cards.last.plan.publishedAt, isNull);
      expect(cards.last.plan.version, 1);
    },
  );

  testWidgets(
    "Given older structured meals without a clock time, when My Plan shows them, then they appear without a clock time",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'structured-plan',
          'status': 'published',
          'days': [
            {
              'day': 1,
              'meals': [
                {
                  'type': 'breakfast',
                  'foods': [
                    {'name': 'Oats', 'portion': '1 cup'},
                  ],
                  'notes': 'Soak overnight.',
                },
              ],
            },
          ],
        },
      ]);

      await _openMeals(tester);
      expect(find.text('Breakfast'), findsOneWidget);
      final details = find.byType(DietPlanMealDetails);
      expect(details, findsOneWidget);
      // Verify all displayed lines so a fabricated meal time cannot slip in.
      final lines = tester.widgetList<Text>(
        find.descendant(of: details, matching: find.byType(Text)),
      );
      expect(lines.map((text) => text.data), [
        'Oats · 1 cup',
        'Find alternatives',
        'Soak overnight.',
      ]);
    },
  );

  testWidgets(
    "Given older schedule days, when the client selects them, then older days open and general portions stay visible",
    (tester) async {
      await _pumpPage(tester, [
        {
          'id': 'legacy-schedule',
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
            {'meals': []},
          ],
          'food_items': [
            {
              'food_id': 'oats',
              'name': 'Oats',
              'unit': 'g',
              'amount_text': '1 cup',
              'slot': {'day': 2, 'meal': 'breakfast'},
            },
            {'food_id': 'milk', 'name': 'Milk', 'unit': 'ml', 'amount': 200},
          ],
        },
      ]);

      await _openMeals(tester);
      expect(find.text('Meal 1: Rice'), findsOneWidget);
      expect(find.text('Oats'), findsNothing);
      expect(find.text('200 ml'), findsOneWidget);

      await _selectDay(tester, 2);
      expect(find.text('Meal 1: Rice'), findsNothing);
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Oats'), findsOneWidget);
      expect(find.text('1 cup'), findsOneWidget);
      expect(find.text('200 ml'), findsOneWidget);
    },
  );

  testWidgets(
    "Given a plan before publication, when My Plan opens, then a useful message is shown",
    (tester) async {
      await _pumpPage(tester, []);

      expect(
        find.textContaining('No published diet plans yet.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('once the FitNep team publishes it'),
        findsOneWidget,
      );
      expect(find.byType(ClientPlanCard), findsNothing);
    },
  );
}

Future<void> _openMeals(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
  await tester.pumpAndSettle();
}

Future<void> _selectDay(WidgetTester tester, int day) async {
  final selector = find.byKey(const Key('client_plan_day_selector'));
  await tester.ensureVisible(selector);
  await tester.tap(selector);
  await tester.pumpAndSettle();
  final option = find.text('Day $day').hitTestable();
  await tester.scrollUntilVisible(
    option,
    180,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(option);
  await tester.pumpAndSettle();
}
