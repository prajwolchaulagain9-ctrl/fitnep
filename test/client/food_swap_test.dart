import 'dart:async';

import 'package:fitnep/client/models/client_meals.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/client/widgets/food_swap_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const rice = {
  'food_id': 'bhat-cooked',
  'name': 'Bhat',
  'unit': 'g',
  'amount': 200,
  'kcal': 258,
};
const quinoa = {
  'food_id': 'quinoa-cooked',
  'name': 'Quinoa',
  'unit': 'g',
  'amount': 215,
  'kcal': 258,
};
const schedule = <String, dynamic>{
  'plan': {
    'id': 'plan-1',
    'version': 2,
    'days': [
      {
        'day': 1,
        'meals': [
          {
            'title': 'Lunch',
            'items': [rice],
          },
          {
            'title': 'Dinner',
            'items': [rice],
          },
        ],
      },
    ],
  },
  'day': 1,
  'scheduled_date': '2026-12-31',
  'statuses': <String, dynamic>{},
};

class _Api extends Fake implements AuthorizationRepository {
  final calls = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? confirmation;
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'clients/client/daily-meals/swaps');
    expect(method, 'POST');
    calls.add(data!);
    if (data['action'] == 'confirm') {
      if (confirmation case final pending?) return pending.future;
      return {'confirmed': true};
    }
    return {
      'original': rice,
      'options': [
        {'token': 'approved', 'replacement': quinoa},
      ],
    };
  }
}

void main() {
  Future<void> openSwap(WidgetTester tester, _Api api) async {
    final day = clientMealDayFromJson(schedule)!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: Scaffold(
            body: FoodSwapButton(
              clientId: 'client',
              day: day,
              meal: day.meals.first,
              index: 0,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Swap food'));
    await tester.pumpAndSettle();
  }

  test('the daily view changes only the selected meal and keeps the published plan', () {
    final day = clientMealDayFromJson({
      ...schedule,
      'food_swaps': [
        {'meal_key': 'meal-0', 'index': 0, 'replacement': quinoa},
      ],
    })!;
    expect(day.meals.first.foods.single, (
      name: 'Quinoa',
      portion: '215 g',
      foodId: 'quinoa-cooked',
    ));
    expect(day.meals.last.foods.single.name, 'Bhat');
    expect(day.version, 2);
    expect(
      clientMealDayFromJson(schedule)!.meals.first.foods.single.name,
      'Bhat',
    );
  });

  // Legacy IDs belong to another catalogue, so sending one could look up the
  // wrong food's alternatives.
  test('only nutrition catalogue foods carry an ID for alternatives', () {
    final day = clientMealDayFromJson({
      ...schedule,
      'plan': {
        'id': 'plan-1',
        'version': 2,
        'status': 'published',
        'created_at': '2026-12-01T00:00:00Z',
        'food_items': [
          {
            'food_id': 'milk',
            'name': 'Milk',
            'unit': 'ml',
            'amount': 200,
            'slot': {'day': 2, 'meal': 'snack'},
          },
        ],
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
    })!;
    expect(day.meals.single.foods.single, (
      name: 'Rice',
      portion: null,
      foodId: null,
    ));
    expect(
      clientMealDayFromJson(schedule)!.meals.first.foods.single.foodId,
      'bhat-cooked',
    );
  });

  testWidgets(
    'review compares both servings and sends only the selected token on confirmation',
    (tester) async {
      final api = _Api();
      await openSwap(tester, api);
      expect(find.text('Confirm swap'), findsNothing);
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      expect(find.text('200 g'), findsOneWidget);
      expect(find.text('215 g'), findsOneWidget);
      expect(find.text('258.0 kcal'), findsNWidgets(2));
      expect(api.calls.single['action'], 'preview');
      final pending = api.confirmation = Completer();
      await tester.tap(find.text('Confirm swap'));
      await tester.pumpAndSettle();
      final saving = find.widgetWithText(FilledButton, 'Saving…');
      expect(tester.widget<FilledButton>(saving).onPressed, isNull);
      await tester.tap(saving, warnIfMissed: false);
      expect(api.calls, hasLength(2));
      expect(api.calls.last, {
        'action': 'confirm',
        'token': 'approved',
        'meal_key': 'meal-0',
        'index': 0,
        'scheduled_date': '2026-12-31',
        'plan_version': 2,
        'plan_id': 'plan-1',
      });
      pending.completeError(StateError('Approval changed'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm swap'), findsNothing);
      api.confirmation = null;
      await tester.tap(find.text('Reload options'));
      await tester.pumpAndSettle();
      expect(api.calls.last['action'], 'preview');
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm swap'));
      await tester.pumpAndSettle();
      expect(find.text('Review swap'), findsNothing);
    },
  );

  testWidgets('confirmation completing during dismissal leaves meals open', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final api = _Api()..confirmation = pending;
    await openSwap(tester, api);
    await tester.tap(find.text('Quinoa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm swap'));
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    pending.complete({'confirmed': true});
    await tester.pumpAndSettle();
    expect(find.byType(FoodSwapButton), findsOneWidget);
    expect(find.text('Review swap'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
