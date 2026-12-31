import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/widgets/food_swap_sheet.dart';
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
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    calls.add(data!);
    return data['action'] == 'confirm'
        ? {'confirmed': true}
        : {
            'original': rice,
            'options': [
              {'token': 'approved', 'replacement': quinoa},
            ],
          };
  }
}

void main() {
  test('the daily view changes only the selected meal and keeps the published plan', () {
    final day = clientMealDayFromJson({
      ...schedule,
      'food_swaps': [
        {'meal_key': 'meal-0', 'index': 0, 'replacement': quinoa},
      ],
    })!;
    expect(day.meals.first.foods.single, (name: 'Quinoa', portion: '215 g'));
    expect(day.meals.last.foods.single.name, 'Bhat');
    expect(day.version, 2);
    expect(
      clientMealDayFromJson(schedule)!.meals.first.foods.single.name,
      'Bhat',
    );
  });

  testWidgets(
    'review compares both servings and sends only the selected token on confirmation',
    (tester) async {
      final api = _Api();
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
      expect(find.text('Confirm swap'), findsNothing);
      await tester.tap(find.text('Quinoa'));
      await tester.pumpAndSettle();
      expect(find.text('200 g'), findsOneWidget);
      expect(find.text('215 g'), findsOneWidget);
      expect(find.text('258.0 kcal'), findsNWidgets(2));
      expect(api.calls.single['action'], 'preview');
      await tester.tap(find.text('Confirm swap'));
      await tester.pumpAndSettle();
      expect(api.calls.last, {
        'action': 'confirm',
        'token': 'approved',
        'meal_key': 'meal-0',
        'index': 0,
        'scheduled_date': '2026-12-31',
        'plan_version': 2,
        'plan_id': 'plan-1',
      });
      expect(find.text('Review swap'), findsNothing);
    },
  );
}
