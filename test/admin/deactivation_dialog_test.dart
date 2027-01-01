import 'package:fitnep/admin/widgets/deactivation_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Deactivating blocks a client's access and is kept in the history, so a
  // blank or token reason is refused and Cancel changes nothing.
  testWidgets(
    'Given an active client, when deactivation is requested, then a meaningful reason is required',
    (tester) async {
      final answers = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  answers.add(await showDeactivationDialog(context)),
              child: const Text('open'),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      final deactivate = find.widgetWithText(FilledButton, 'Deactivate');
      await open();
      expect(tester.widget<FilledButton>(deactivate).onPressed, isNull);
      await tester.enterText(find.byType(TextFormField), '  too short ');
      await tester.pump();
      await tester.tap(deactivate);
      await tester.pumpAndSettle();
      expect(
        find.text('Reason must be at least 10 characters.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(answers, [null]);

      await open();
      await tester.enterText(find.byType(TextFormField), ' Asked to leave ');
      await tester.pump();
      await tester.tap(deactivate);
      await tester.pumpAndSettle();
      expect(answers, [null, 'Asked to leave']);
    },
  );
}
