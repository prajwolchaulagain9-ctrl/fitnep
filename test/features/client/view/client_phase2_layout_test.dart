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

/// Phase 2 client screens must survive 320 px width at 2x text in light and
/// dark mode.
void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('plan card tabs fit at 320px and 2x text ($mode)', (
      tester,
    ) async {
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
      expect(find.text('Version 3 • Published'), findsOneWidget);
      expect(find.text('Light dinners.'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Meals'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Food portions'), findsOneWidget);
      expect(find.text('Light dinners.'), findsNothing);

      final tips = find.widgetWithText(ChoiceChip, 'Tips');
      await tester.ensureVisible(tips);
      await tester.tap(tips);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Follow the portions'), findsOneWidget);
    });

    testWidgets('consultations page fits at 320px and 2x text ($mode)', (
      tester,
    ) async {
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
    });

    testWidgets('bottom navigation fits five tabs at 320px ($mode)', (
      tester,
    ) async {
      _narrow(tester);
      await tester.pumpWidget(
        ProviderScope(
          // A large unread count must still fit beside the other tabs.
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
      expect(find.text('99+'), findsOneWidget);
    });
  }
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
  'food_items': [
    {'food_id': 'bhat-cooked', 'name': 'Bhat', 'unit': 'g', 'amount': 150},
  ],
};

class _Api extends Fake implements AuthorizationRepository {
  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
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
