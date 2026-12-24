import 'package:fitnep/view/authorization/pages/new_fifteen_day_plan_page.dart';
import 'package:fitnep/view/nutrition/pages/diet_plan_builder_page.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Previous Plans opens the Diet Plan Builder for a chosen client only for
/// the dietitian it was opened for (Fix 2): other accounts and roles get the
/// refusal and no way to start or save a plan.
void main() {
  for (final (uid, role) in [
    ('another-dietitian', FitNepRole.dietitian),
    ('dietitian', FitNepRole.staff),
    ('dietitian', FitNepRole.admin),
    ('dietitian', FitNepRole.client),
  ]) {
    testWidgets(
      "Given ${role.name} \\\"$uid\\\", when they open Previous Plans, then they cannot start a plan from it",
      (tester) async {
        var saves = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              routeSessionProvider.overrideWith(
                (ref) async => (
                  uid: uid,
                  role: role,
                  auditRead: false,
                  paymentsVerify: false,
                  plansReview: false,
                ),
              ),
            ],
            child: MaterialApp(
              home: NewFifteenDayPlanPage(
                initialClientId: 'client',
                viewerId: 'dietitian',
                onSave: (_, _) async => saves++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('You do not have permission to create diet plans.'),
          findsOneWidget,
        );
        expect(find.text('Continue to editor'), findsNothing);
        expect(find.byType(DietPlanBuilderPage), findsNothing);
        expect(saves, 0);
      },
    );
  }
}
