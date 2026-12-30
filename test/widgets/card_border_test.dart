import 'package:fitnep/model/nutrition/diet_plan_day.dart';
import 'package:fitnep/model/nutrition/diet_plan_food.dart' show DietPlanFood;
import 'package:fitnep/repo/follow_ups.dart';
import 'package:fitnep/view/follow_up_dashboard.dart';
import 'package:fitnep/view/nutrition/widgets/diet_plan_days_editor.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/each_case.dart';

// The card border and the colour that every other divider, chip and track
// keeps. In light mode both are the same.
const _colors = {
  Brightness.light: (card: Color(0xFFDADDCF), other: Color(0xFFDADDCF)),
  Brightness.dark: (card: Color(0xFF313540), other: Color(0xFF2E323A)),
};

BorderSide _cardSide(WidgetTester tester, Finder card) {
  final material = tester.widget<Material>(
    find.descendant(of: card, matching: find.byType(Material)).first,
  );
  return (material.shape! as RoundedRectangleBorder).side;
}

ThemeData _theme(Brightness brightness) =>
    brightness == Brightness.dark ? AppTheme.dark : AppTheme.light;

void main() {
  testWidgetsForEach(
    'Given the shared cards in both modes, then all have the same thin card border',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ListView(
              children: [
                const FitCard(child: Text('Card')),
                FitActionCard(icon: Icons.abc, title: 'Action', onTap: () {}),
                const StatTile(
                  icon: Icons.abc,
                  label: 'Weight',
                  value: '60 kg',
                ),
                const FitSection(title: 'Section', children: [Text('Row')]),
                const FitSettingsGroup(
                  title: 'Settings',
                  children: [FitSettingsTile(icon: Icons.abc, title: 'Row')],
                ),
              ],
            ),
          ),
        ),
      );
      final cards = find.byType(FitCard);
      expect(cards, findsNWidgets(5));
      for (var index = 0; index < 5; index++) {
        expect(
          _cardSide(tester, cards.at(index)),
          BorderSide(color: expected.card),
        );
      }
    },
  );

  testWidgetsForEach(
    'Given the follow-up panel in both modes, then its own corners keep the card border',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith(
              (ref) async => (
                uid: 'staff',
                role: FitNepRole.staff,
                auditRead: false,
                paymentsVerify: false,
                plansReview: false,
              ),
            ),
            followUpsProvider('staff').overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: SingleChildScrollView(child: FollowUpDashboard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        _cardSide(tester, find.byType(FitCard).first),
        BorderSide(color: expected.card),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgetsForEach(
    'Given the meals of a plan in both modes, then a filled meal has the card border and an empty one stays marked',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: DietPlanDaysEditor(
                  planTools: true,
                  initialDays: [
                    DietPlanDay(
                      meals: [
                        DietPlanMeal(
                          title: 'Lunch',
                          foods: [
                            DietPlanFood(
                              foodId: 'rice',
                              name: 'Rice',
                              unit: 'g',
                              amount: 150,
                            ),
                          ],
                        ),
                        DietPlanMeal(title: 'Dinner', foods: []),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      BorderSide side(int index) {
        final card = tester.widget<Container>(
          find.byKey(ValueKey('plan_meal_card_$index')),
        );
        return ((card.decoration! as BoxDecoration).border! as Border).top;
      }

      expect(side(0), BorderSide(color: expected.card));
      expect(side(1), BorderSide(color: theme.colorScheme.outline, width: 1.5));
    },
  );

  testWidgetsForEach(
    'Given both modes, then chips, dividers, tracks, messages and headers keep their colour',
    _colors.entries,
    (tester, entry) async {
      final brightness = entry.key;
      final expected = entry.value;
      final theme = _theme(entry.key);
      expect(theme.colorScheme.outlineVariant, expected.other);
      expect(theme.dividerTheme.color, expected.other);
      expect(
        (theme.chipTheme.side! as WidgetStateBorderSide).resolve({})!.color,
        expected.other,
      );
      if (brightness == Brightness.dark) {
        expect(theme.chipTheme.backgroundColor, expected.other);
        expect(theme.progressIndicatorTheme.linearTrackColor, expected.other);
        expect(theme.colorScheme.inverseSurface, expected.other);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const GradientHeader(child: Text('Header')),
        ),
      );
      final header = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(GradientHeader),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        ((header.decoration as BoxDecoration).border! as Border).top.color,
        expected.other,
      );
    },
  );
}
