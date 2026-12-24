import 'package:fitnep/repo/client_flags.dart';
import 'package:fitnep/view/staff/pages/staff_client_flags_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Given clients with multiple flags, when staff filter by inactivity and refresh, then only unresolved inactive clients appear once',
    (tester) async {
      final rows = [
        for (final name in ['Asha', 'Bina'])
          ClientFlag({
            'name': name,
            'id': name,
            'missing_meals': true,
            'overdue_weight': name == 'Asha',
            'days_inactive': name == 'Asha' ? 8 : null,
            'can_chat': name == 'Asha',
          }),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clientFlagsProvider('staff').overrideWith(
              (ref) async =>
                  (clients: rows.toList(), mealDays: 3, inactiveDays: 7),
            ),
          ],
          child: const MaterialApp(
            home: StaffClientFlagsPage(viewerId: 'staff'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('No meals logged in the last 3 days'), findsNWidgets(2));
      expect(find.text('Weight update overdue'), findsOneWidget);
      expect(find.text('Staff Support'), findsOneWidget);
      expect(find.text('Create follow-up'), findsNWidgets(2));
      await tester.tap(find.text('Inactive (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Bina'), findsNothing);
      expect(find.text('Inactive for 8 days'), findsOneWidget);
      rows.clear();
      await tester.tap(find.byTooltip('Refresh flags'));
      await tester.pumpAndSettle();
      expect(find.text('No inactive clients'), findsOneWidget);
    },
  );
}
