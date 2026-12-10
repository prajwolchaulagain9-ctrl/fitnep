import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/widgets/client_plan_card.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _PlansApi extends Fake implements AuthorizationRepository {
  _PlansApi(this.plans);

  final List<Map<String, dynamic>> plans;
  final actions = <String>[];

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
  }) async {
    final plan = plans.single;
    expect(path, 'clients/client/diet-plans/${plan['id']}');
    expect(method, 'PATCH');
    final action = data!['action'] as String;
    expect(data['revision'], plan['revision']);
    actions.add(action);
    plan['status'] = action == 'approve' ? 'approved' : 'published';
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

/// Holds the publish request open so taps made meanwhile can be checked.
class _HeldPublishApi extends _PublishApi {
  _HeldPublishApi(super.plans);

  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    requests.add(data!);
    await release.future;
    plans.single['status'] = 'published';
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

Future<void> _pumpPage(
  WidgetTester tester,
  List<Map<String, dynamic>> plans, {
  FitNepRole role = FitNepRole.client,
  _PlansApi? api,
  ThemeData? theme,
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
          ),
        ),
      ],
      child: MaterialApp(
        theme: theme,
        home: const ClientRecordsPage(clientId: 'client', plansOnly: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('admin publishes a plan only after approving it', (tester) async {
    final plans = [
      <String, dynamic>{
        'id': 'plan-approval',
        'title': 'Week one',
        'status': 'submitted',
        'revision': 3,
        'version': 1,
      },
    ];
    final api = _PlansApi(plans);
    await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);

    expect(find.text('Publish plan'), findsNothing);
    await tester.tap(find.text('Approve plan'));
    await tester.pumpAndSettle();
    expect(api.actions, ['approve']);
    expect(find.text('Publish plan'), findsOneWidget);
    expect(find.text('Approve plan'), findsNothing);

    await tester.tap(find.text('Publish plan'));
    await tester.pumpAndSettle();
    expect(api.actions, ['approve']);
    await tester.tap(find.byKey(_publishConfirm));
    await tester.pumpAndSettle();
    expect(api.actions, ['approve', 'publish']);
    expect(find.text('Version 1 • Published'), findsOneWidget);
    expect(find.text('Publish plan'), findsNothing);
  });

  testWidgets('dietitian sees an approved plan without a publish action', (
    tester,
  ) async {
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
  });

  testWidgets('US32 offers publishing only to an admin on an approved plan', (
    tester,
  ) async {
    for (final role in [
      FitNepRole.admin,
      FitNepRole.dietitian,
      FitNepRole.staff,
    ]) {
      for (final (status, label) in [
        ('draft', 'Draft'),
        ('submitted', 'Version 1 • Submitted for review'),
        ('returned', 'Version 1 • Returned'),
        ('approved', 'Version 1 • Approved'),
        ('published', 'Version 1 • Published'),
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
        expect(find.text(label), findsOneWidget, reason: reason);
        expect(
          find.text('Publish plan'),
          role == FitNepRole.admin && status == 'approved'
              ? findsOneWidget
              : findsNothing,
          reason: reason,
        );
      }
    }
  });

  testWidgets('US32 publishing sends the plan revision and no start date', (
    tester,
  ) async {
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
      await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);
      await tester.ensureVisible(find.text('Publish plan'));
      await tester.tap(find.text('Publish plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_publishConfirm));
      await tester.pumpAndSettle();

      expect(api.requests, [expected]);
      expect(find.text('Diet plan published to the client.'), findsOneWidget);
    }
  });

  testWidgets('US32 a refused publication keeps the plan approved', (
    tester,
  ) async {
    const message = 'This plan status changed. Refresh before continuing.';
    final plans = [
      <String, dynamic>{
        'id': 'approved-plan',
        'title': 'Week one',
        'status': 'approved',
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
    await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);
    await tester.tap(find.text('Publish plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_publishConfirm));
    await tester.pumpAndSettle();

    expect(api.requests, hasLength(1));
    expect(find.text(message), findsOneWidget);
    expect(find.text('Version 2 • Approved'), findsOneWidget);
    expect(find.text('Publish plan'), findsOneWidget);
    expect(find.text('Diet plan published to the client.'), findsNothing);
  });

  testWidgets('US32 each published plan shows its version and date', (
    tester,
  ) async {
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
  });

  testWidgets('publish confirmation explains the plan, version and Day 1', (
    tester,
  ) async {
    final plans = _approvedPlans();
    final api = _PublishApi(plans);
    await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);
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
  });

  testWidgets('cancelling publication sends nothing and keeps the plan', (
    tester,
  ) async {
    final plans = _approvedPlans();
    final api = _PublishApi(plans);
    await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);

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
  });

  testWidgets('confirming publication sends one request despite fast taps', (
    tester,
  ) async {
    final plans = _approvedPlans();
    final api = _HeldPublishApi(plans);
    await _pumpPage(tester, plans, role: FitNepRole.admin, api: api);

    // Flutter drops a second touch in the same frame, but not a second
    // keyboard or screen-reader activation, so press the buttons directly.
    final publish = find.text('Publish plan');
    final open = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Publish plan'))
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
  });

  for (final (name, theme) in [
    ('light', () => AppTheme.light),
    ('dark', () => AppTheme.dark),
  ]) {
    testWidgets('publish confirmation fits 320 px at 2x text in $name mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final plans = _approvedPlans(
        title: 'Fifteen-day vegetarian plan with a long descriptive name',
      );
      final api = _PublishApi(plans);
      await _pumpPage(
        tester,
        plans,
        role: FitNepRole.admin,
        api: api,
        theme: theme(),
      );
      await tester.scrollUntilVisible(
        find.text('Publish plan'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Publish plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publish plan'));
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
    });
  }

  testWidgets('My Plan opens any day of the published 15-day schedule', (
    tester,
  ) async {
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
  });

  testWidgets('keeps the flat plan card unchanged when days are absent', (
    tester,
  ) async {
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
  });

  testWidgets('My Plan orders only visible publications by their dates', (
    tester,
  ) async {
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
  });

  testWidgets('shows older structured meals without a clock time', (
    tester,
  ) async {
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
    expect(find.text('Oats · 1 cup\nSoak overnight.'), findsOneWidget);
  });

  testWidgets(
    'selects older schedule days and keeps general portions visible',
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

  testWidgets('shows a useful message before the plan is published', (
    tester,
  ) async {
    await _pumpPage(tester, []);

    expect(find.textContaining('No published diet plans yet.'), findsOneWidget);
    expect(
      find.textContaining('once the FitNep team publishes it'),
      findsOneWidget,
    );
    expect(find.byType(ClientPlanCard), findsNothing);
  });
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
