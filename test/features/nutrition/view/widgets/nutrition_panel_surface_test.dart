import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/model/nutrition/food_nutrition_reference.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_days_view.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_nutrition_summary.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Fictional foods only.
final _day = DietPlanDay(
  meals: [
    DietPlanMeal(
      title: 'Lunch',
      foods: [
        DietPlanFood(
          foodId: 'rice',
          name: 'Rice',
          unit: 'g',
          amount: 150,
          nutrition: FoodNutritionReference.fromJson(const {
            'standard_portion_size': 100,
            'calories_kcal': 130,
            'protein_g': 2.7,
            'carbohydrates_g': 28,
            'fat_g': .3,
          }),
        ),
        const DietPlanFood(foodId: 'dal', name: 'Dal', unit: 'g', amount: 100),
      ],
    ),
  ],
);

/// The colours of the card, the meal panel and the green daily panel.
typedef _Surfaces = ({Color card, Color meal, Color daily});

const Map<Brightness, _Surfaces> _surfaces = {
  Brightness.light: (
    card: Color(0xFFFBFAF5),
    meal: Color(0xFFF5F5EC),
    daily: Color(0xFFE9EDDC),
  ),
  Brightness.dark: (
    card: Color(0xFF17191E),
    meal: Color(0xFF22252C),
    daily: Color(0xFF25302C),
  ),
};

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Finder _panel(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(DietPlanNutritionSummary),
);

Color _panelColor(WidgetTester tester, String title) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(of: _panel(title), matching: find.byType(DecoratedBox))
        .first,
  );
  return (box.decoration as BoxDecoration).color!;
}

void main() {
  for (final MapEntry(key: brightness, value: expected) in _surfaces.entries) {
    testWidgets(
      'Given a plan day in ${brightness.name} mode, then its nutrition panels stand out from the card and stay readable',
      (tester) async {
        // The smallest supported phone with the largest text.
        tester.view.physicalSize = const Size(320, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.dark
                ? AppTheme.dark
                : AppTheme.light,
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: 2,
              maxScaleFactor: 2,
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(child: DietPlanDayView(day: _day)),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        final card = tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(FitCard),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color;
        final meal = _panelColor(tester, 'Meal nutrition');
        final daily = _panelColor(tester, 'Daily nutrition');
        expect(card, expected.card);
        expect(meal, expected.meal);
        expect(daily, expected.daily);
        expect({card, meal, daily}, hasLength(3));

        for (final (title, background) in [
          ('Meal nutrition', meal),
          ('Daily nutrition', daily),
        ]) {
          expect(
            find.descendant(of: _panel(title), matching: find.text('195 kcal')),
            findsOneWidget,
          );
          final texts = tester.renderObjectList<RenderParagraph>(
            find.descendant(of: _panel(title), matching: find.byType(RichText)),
          );
          // The title, four values and the note about the uncounted food.
          expect(texts, hasLength(6));
          for (final text in texts) {
            expect(
              _contrast(text.text.style!.color!, background),
              greaterThanOrEqualTo(4.5),
              reason: text.text.toPlainText(),
            );
          }
        }
      },
    );
  }
}
