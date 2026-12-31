import 'package:fitnep/model/authorization/diet_plan.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Given daily meals, when they load, then they use the server-selected day and keep the saved status by meal key", () {
    final plan = {
      'days': [
        DietPlanDay(1, [_breakfast('Oats')]).toJson(),
        DietPlanDay(2, [_breakfast('Chiura')]).toJson(),
        const DietPlanDay(3).toJson(),
      ],
    };
    final today = _readPlan(plan, 2, statuses: {'meal-0': 'logged'});
    final meal = today.meals.single;
    expect(meal.foods.single.name, 'Chiura');
    expect(today.statuses[meal.key], ClientMealStatus.logged);
    expect(_readPlan(plan, 3).meals, isEmpty);
    expect(_readPlan(plan, 20).meals, isEmpty);
    expect(clientMealDayFromJson({'plan': null}), isNull);
  });

  test("Given the older API omits the plan period, when today's meals load, then today's meals are kept", () {
    const date = '2026-12-07';
    final schedule = clientMealScheduleFromJson({
      'plan': {
        'id': 'plan-1',
        'version': 1,
        'days': [
          DietPlanDay(1, [_breakfast('Oats')]).toJson(),
        ],
      },
      'scheduled_date': date,
      'day': 1,
      'statuses': {'meal-0': 'logged'},
    });
    expect(schedule.date, date);
    expect(schedule.today, date);
    expect(schedule.period, isNull);
    expect(schedule.planDay, 1);
    expect(schedule.day?.statuses['meal-0'], ClientMealStatus.logged);
    expect(clientMealScheduleFromJson({'plan': null}).day, isNull);
  });

  test("Given an incomplete response or invalid calendar date, when meals load, then the response is rejected", () {
    for (final response in <Map<String, dynamic>>[
      {},
      {'plan': null, 'scheduled_date': '2026-02-29'},
      {'plan': null, 'today': '2026-12-32'},
      {
        'plan': null,
        'plan_period': {'start': '2026-12-08', 'end': '2026-12-07'},
      },
      {'plan': null, 'day': 0},
    ]) {
      expect(() => clientMealScheduleFromJson(response), throwsFormatException);
    }
    final empty = clientMealScheduleFromJson({
      'scheduled_date': '2028-02-29',
      'today': '2028-02-29',
      'plan': null,
    });
    expect(empty.date, '2028-02-29');
    expect(empty.day, isNull);
  });

  test("Given catalog foods without a scheduled time, when meals load, then quantities are kept without inventing a time", () {
    final plan = {
      'status': 'published',
      'created_at': '2026-12-01T00:00:00Z',
      'days': [
        {
          'meals': [
            {
              'title': 'Lunch',
              'items': [
                {'food_id': 'rice', 'name': 'Rice', 'unit': 'g', 'amount': 150},
                {
                  'food_id': 'dal',
                  'name': 'Dal',
                  'unit': 'g',
                  'amount_text': '1 bowl',
                },
              ],
            },
          ],
        },
      ],
    };

    final meal = _readPlan(plan, 1).meals.single;
    expect(meal.name, 'Lunch');
    expect(meal.time, isNull);
    expect(meal.foods, [
      (name: 'Rice', portion: '150 g', foodId: 'rice'),
      (name: 'Dal', portion: '1 bowl', foodId: 'dal'),
    ]);
  });

  test("Given legacy foods, when the selected day is loaded, then only foods assigned to that day are used", () {
    final plan = {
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
        {'food_id': 'dal', 'name': 'Dal', 'unit': 'g', 'amount': 100},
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
    };

    final firstDay = _readPlan(plan, 1).meals.single;
    expect(firstDay.key, 'meal-0');
    expect(firstDay.foods.single, (name: 'Rice', portion: null, foodId: null));
    final secondDay = _readPlan(plan, 2).meals.single;
    expect(secondDay.key, 'slot-snack');
    expect(secondDay.name, 'Snack');
    expect(secondDay.foods.single, (
      name: 'Milk',
      portion: '200 ml',
      foodId: 'milk',
    ));
  });
}

ClientMealDay _readPlan(
  Map<String, dynamic> plan,
  int day, {
  Map<String, dynamic> statuses = const {},
}) => clientMealDayFromJson({
  'plan': {'id': 'plan-1', 'version': 1, ...plan},
  'day': day,
  'scheduled_date': '2026-12-07',
  'statuses': statuses,
})!;

DietPlanMeal _breakfast(String name) => DietPlanMeal(
  type: DietMealType.breakfast,
  time: '07:30',
  foods: [DietPlanFood(name: name, portion: '1 bowl')],
  notes: '',
);
