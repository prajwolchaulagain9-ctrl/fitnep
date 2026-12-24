import 'package:fitnep/model/client/published_diet_plan.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/authorization/widgets/client_plan_card.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/consultations/pages/client_consultations_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

/// Phase 2 client screens must survive 320 px width at 2x text in light and
/// dark mode.
void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given plan card tabs in $mode at 320px and 2x text, when they open, then they fit the screen",
      (tester) async {
        _narrow(tester);
        await tester.pumpWidget(
          _app(
            mode,
            SingleChildScrollView(
              child: Column(
                children: [
                  const PlanReadyHero(),
                  ClientPlanCard(plan: PublishedDietPlan.fromJson(_plan)!),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Your meal plan is ready'), findsOneWidget);
        expect(find.text('Simple plan'), findsOneWidget);
        final published = DateTime.parse(_plan['published_at'] as String);
        final date = DateFormat.yMMMd().format(published.toLocal());
        expect(find.text('Version 3 • Published $date'), findsOneWidget);
        expect(find.text('Light dinners.'), findsOneWidget);

        await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Plan day'), findsOneWidget);
        expect(find.text('Breakfast'), findsOneWidget);
        expect(find.text('150 g'), findsOneWidget);
        expect(find.text('Daily nutrition'), findsOneWidget);
        expect(find.text('Meal nutrition'), findsNWidgets(2));
        expect(find.text('240 kcal'), findsOneWidget);
        expect(find.text('8 g protein'), findsOneWidget);
        expect(find.text('36 g carbs'), findsOneWidget);
        expect(find.text('4 g fat'), findsOneWidget);
        expect(find.text('180 kcal'), findsOneWidget);
        expect(find.text('60 kcal'), findsOneWidget);
        expect(find.text('1 portion excluded'), findsNWidgets(2));
        expect(find.text('Light dinners.'), findsNothing);

        final daySelector = find.byKey(const Key('client_plan_day_selector'));
        await tester.ensureVisible(daySelector);
        await tester.tap(daySelector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Day 2').last);
        await tester.pumpAndSettle();
        expect(find.text('Dinner'), findsOneWidget);
        expect(find.text('Breakfast'), findsNothing);
        expect(find.text('Nutrition totals unavailable'), findsNWidgets(2));
        expect(find.text('240 kcal'), findsNothing);
        expect(find.text('180 kcal'), findsNothing);
        expect(tester.takeException(), isNull);

        final tips = find.widgetWithText(ChoiceChip, 'Tips');
        await tester.ensureVisible(tips);
        await tester.tap(tips);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Follow the portions'), findsOneWidget);
      },
    );

    testWidgets(
      "Given the consultations page in $mode at 320px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        _narrow(tester);
        await tester.pumpWidget(
          ProviderScope(
            retry: (_, _) => null,
            overrides: [
              authorizationRepositoryProvider.overrideWithValue(_Api()),
            ],
            child: _app(
              mode,
              const ClientConsultationsPage(clientId: 'layout-client'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Payment verified'), findsOneWidget);
        expect(find.text('No consultations yet'), findsOneWidget);
      },
    );

    testWidgets(
      "Given the bottom navigation in $mode at 320px, when it opens, then it fits four tabs",
      (tester) async {
        _narrow(tester);
        await tester.pumpWidget(
          ProviderScope(
            // Unread notifications show on the Home bell, never on the bar.
            overrides: [unreadNotificationCountProvider.overrideWithValue(120)],
            child: _app(
              mode,
              const ClientTabScaffold(
                current: ClientTab.consultations,
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final tab in ClientTab.values) {
          final rect = tester.getRect(
            find.byKey(ValueKey('client_tab_${tab.name}')),
          );
          expect(rect.width, greaterThan(48), reason: tab.label);
          expect(rect.right, lessThanOrEqualTo(320));
        }
        expect(ClientTab.values.map((tab) => tab.label), [
          'Home',
          'My Plan',
          'Support Chat',
          'Consultation',
        ]);
        expect(
          find.byKey(const ValueKey('client_tab_notifications')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('client_tab_profile')), findsNothing);
        expect(find.text('99+'), findsNothing);
      },
    );
  }

  testWidgets(
    "Given My Plan with scheduled and unscheduled legacy portions, when it opens, then it separates them",
    (tester) async {
      final plan = PublishedDietPlan.fromJson({
        'id': 'older-plan',
        'food_items': [
          {
            ..._rice,
            'amount': 100,
            'slot': {'day': 1, 'meal': 'breakfast'},
          },
          {
            ..._rice,
            'amount': 50,
            'slot': {'day': 1, 'meal': 'lunch'},
          },
          {..._rice, 'name': 'Extra rice', 'amount': 100},
        ],
      })!;
      await tester.pumpWidget(
        _app(
          ThemeMode.light,
          SingleChildScrollView(child: ClientPlanCard(plan: plan)),
        ),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
      await tester.pumpAndSettle();

      expect(find.text('Daily nutrition'), findsOneWidget);
      expect(find.text('180 kcal'), findsOneWidget);
      expect(find.text('120 kcal'), findsOneWidget);
      expect(find.text('60 kcal'), findsOneWidget);
      expect(find.text('Extra rice'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given My Plan with older text-only meals, when it opens, then it keeps them and marks totals unavailable",
    (tester) async {
      final plan = PublishedDietPlan.fromJson({
        'id': 'text-plan',
        'days': [
          {
            'day': 1,
            'meals': [
              {
                'type': 'lunch',
                'foods': [
                  {'name': 'Dal', 'portion': '1 bowl'},
                ],
              },
            ],
          },
        ],
      })!;
      await tester.pumpWidget(_app(ThemeMode.dark, ClientPlanCard(plan: plan)));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
      await tester.pumpAndSettle();

      expect(find.text('Daily nutrition'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Dal · 1 bowl'), findsOneWidget);
      expect(find.text('Nutrition totals unavailable'), findsNWidgets(2));
      expect(find.text('0 kcal'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(ThemeMode mode, Widget home) => MaterialApp(
  theme: AppTheme.light,
  darkTheme: AppTheme.dark,
  themeMode: mode,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: const TextScaler.linear(2)),
    child: child!,
  ),
  home: Scaffold(body: home),
);

const _plan = <String, dynamic>{
  'id': 'plan-layout',
  'title': 'Simple plan',
  'description': 'Light dinners.',
  'status': 'published',
  'version': 3,
  'published_at': '2026-12-08T12:00:00Z',
  'days': [
    {
      'meals': [
        {
          'title': 'Breakfast',
          'items': [
            {..._rice, 'amount': 150},
            {'food_id': 'pickle', 'name': 'Pickle', 'unit': 'g', 'amount': 20},
          ],
        },
        {
          'title': 'Lunch',
          'items': [
            {..._rice, 'amount': 50},
          ],
        },
      ],
    },
    {
      'meals': [
        {'title': 'Dinner', 'note': 'Serve warm.'},
      ],
    },
  ],
};

const _rice = {
  'food_id': 'bhat-cooked',
  'name': 'Bhat',
  'unit': 'g',
  'nutrition': {
    'standard_portion_size': 100,
    'calories_kcal': 120,
    'protein_g': 4,
    'carbohydrates_g': 18,
    'fat_g': 2,
  },
};

class _Api extends Fake implements AuthorizationRepository {
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async => switch (path) {
    'consultations/me' => {'consultations': const []},
    'onboarding/me' => {
      'onboarding': {
        'steps': [
          {'key': 'payment', 'label': 'Payment', 'state': 'completed'},
          {'key': 'consultation', 'label': 'Consultation', 'state': 'locked'},
        ],
        'current_step': 'intake',
        'completed_count': 1,
        'total': 2,
      },
    },
    _ => throw StateError('Unexpected $path'),
  };
}
