import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/view/nutrition/widgets/diet_plan_days_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    "Given plan day data, when the day view renders, then days, meals, notes, and portions are grouped in order",
    (tester) async {
      final days = [
        const DietPlanDay(
          meals: [
            DietPlanMeal(
              title: 'Early morning',
              note: 'Warm water first',
              foods: [
                DietPlanFood(
                  foodId: 'chiura-taichin',
                  name: 'Chiura',
                  unit: 'g',
                  amountText: '50–60 gms',
                ),
              ],
            ),
            DietPlanMeal(
              title: 'Breakfast',
              foods: [
                DietPlanFood(
                  foodId: 'bhat-cooked',
                  name: 'Bhat',
                  unit: 'g',
                  amount: 150,
                ),
              ],
            ),
          ],
        ),
        const DietPlanDay(meals: [DietPlanMeal(title: 'Lunch')]),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DietPlanDaysView(days: days)),
          ),
        ),
      );

      expect(find.text('Day 1'), findsOneWidget);
      expect(find.text('Day 2'), findsOneWidget);
      expect(find.text('Early morning'), findsOneWidget);
      expect(find.text('Warm water first'), findsOneWidget);
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Chiura'), findsOneWidget);
      expect(find.text('50–60 gms'), findsOneWidget);
      expect(find.text('Bhat'), findsOneWidget);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Food portions'), findsNothing);

      final positions = [
        'Day 1',
        'Early morning',
        'Breakfast',
        'Day 2',
        'Lunch',
      ].map((text) => tester.getTopLeft(find.text(text)).dy).toList();
      expect(positions, orderedEquals([...positions]..sort()));
    },
  );

  testWidgets(
    "Given an empty or legacy plan, when the day view renders, then it renders nothing",
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: DietPlanDaysView(days: [])),
        ),
      );

      expect(find.textContaining('Day '), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
