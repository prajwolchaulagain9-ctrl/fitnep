import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/widgets/client_plan_card.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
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

Future<void> _pumpPage(
  WidgetTester tester,
  List<Map<String, dynamic>> plans, {
  FitNepRole role = FitNepRole.client,
  _PlansApi? api,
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
      ],
      child: const MaterialApp(
        home: ClientRecordsPage(clientId: 'client', plansOnly: true),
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
