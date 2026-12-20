import 'package:date_field/date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fitnep/view/follow_up_dashboard.dart';
import 'package:fitnep/view/follow_ups.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  testWidgets('follow-up dialog opens the date and time pickers', (
    tester,
  ) async {
    DateTime? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertDialog(
            scrollable: true,
            title: const Text('New follow-up'),
            content: Form(
              child: DateTimeFormField(onChanged: (value) => selected = value),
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
  });

  testWidgets('staff can start a follow-up from the chat toolbar', (
    tester,
  ) async {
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
  });

  testWidgets(
    'overdue delegated work is visible, only eligible staff can complete queued work',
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
