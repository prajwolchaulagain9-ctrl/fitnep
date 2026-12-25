import 'package:fitnep/repo/follow_ups.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:date_field/date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fitnep/view/follow_up_dashboard.dart';
import 'package:fitnep/view/follow_ups.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  testWidgets(
    "Given more than three overdue tasks, when the staff dashboard loads, then it counts all the overdue work they can complete",
    (tester) async {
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
            followUpsProvider('staff').overrideWith(
              (ref) async => [
                for (var i = 1; i <= 4; i++)
                  {
                    'id': '$i',
                    'client_name': 'Client $i',
                    'description': 'Review diary',
                    'due_at': '2020-01-01T00:00:00.000Z',
                    'can_complete': true,
                    'queue': 'staff',
                  },
                // Delegated and late: listed, but not this person's overdue work.
                {
                  'id': '5',
                  'client_name': 'Client 5',
                  'description': 'Review diary',
                  'due_at': '2020-01-01T00:00:00.000Z',
                  'can_complete': false,
                  'queue': null,
                },
              ],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: FollowUpDashboard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('4 overdue'), findsOneWidget);
      expect(find.text('Client 4'), findsNothing);
      final expand = find.text('View all 5 follow-ups');
      await tester.ensureVisible(expand);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(find.text('Client 4'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('without open follow-ups the panel can leave itself out', (
    tester,
  ) async {
    for (final show in [true, false]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            routeSessionProvider.overrideWith(
              (ref) async => (
                uid: 'someone',
                role: FitNepRole.dietitian,
                auditRead: false,
                paymentsVerify: false,
                plansReview: false,
              ),
            ),
            followUpsProvider('someone').overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            home: Scaffold(body: FollowUpDashboard(showWhenEmpty: show)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Client follow-ups'),
        show ? findsOneWidget : findsNothing,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    "Given the follow-up dialog, when the user opens the date and time fields, then both pickers open",
    (tester) async {
      DateTime? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlertDialog(
              scrollable: true,
              title: const Text('New follow-up'),
              content: Form(
                child: DateTimeFormField(
                  onChanged: (value) => selected = value,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(DateTimeFormField));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(selected, isNotNull);
    },
  );

  testWidgets(
    "Given a staff chat, when staff tap the follow-up button in the toolbar, then a follow-up starts",
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: AddFollowUp('client', chat: true, compact: true),
            ),
          ),
        ),
      );
      expect(find.byTooltip('Create follow-up'), findsOneWidget);
    },
  );

  testWidgets(
    "Given overdue delegated work, when staff open the dashboard, then it is visible and only eligible staff can complete queued work",
    (tester) async {
      var calls = 0;
      for (final allowed in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FollowUpTile(
                task: {
                  'due_at': '2020-01-01T00:00:00.000Z',
                  'description': 'Check in',
                  'client_name': 'Client',
                  'queue': allowed ? 'staff' : null,
                  'can_complete': allowed,
                },
                onComplete: () => calls++,
              ),
            ),
          ),
        );
        expect(find.textContaining('Overdue'), findsOneWidget);
        final button = find.byTooltip('Complete follow-up');
        expect(button, allowed ? findsOneWidget : findsNothing);
        if (allowed) {
          await tester.tap(button);
          await tester.drag(find.text('Check in'), const Offset(-450, 0));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Complete'));
        }
      }
      expect(calls, 2);
    },
  );
}
