import 'package:fitnep/model/health_assessment/client_intake_form.dart';
import 'package:fitnep/view/health_assessment/widgets/training_preferences_fields.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/theme_colors.dart';
import '../support/each_case.dart';

typedef _Expected = ({
  Color menu,
  Color row,
  Color rowText,
  Color otherRow,
  Color handle,
});

// Light mode as it was before the dark mode refinement of 2026-12-26.
const Map<Brightness, _Expected> _colors = {
  Brightness.light: (
    menu: Color(0xFFFBFAF5),
    row: Color(0xFFE0EBFC),
    rowText: Color(0xFF52613B),
    otherRow: Color(0xFFF5F5EC),
    handle: Color(0xFFDADDCF),
  ),
  Brightness.dark: (
    menu: Color(0xFF22252C),
    row: Color(0xFF25302C),
    rowText: Color(0xFF83C9A5),
    otherRow: Color(0xFF17191E),
    handle: Color(0xFF848A96),
  ),
};

ThemeData _theme(Brightness brightness) =>
    brightness == Brightness.dark ? AppTheme.dark : AppTheme.light;

void main() {
  Future<void> pump(WidgetTester tester, ThemeData theme, Widget child) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );

  testWidgetsForEach(
    'Given a dropdown field in both modes, when it opens, then its menu has the theme surface and still selects',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      int? chosen;
      await pump(
        tester,
        theme,
        DropdownButtonFormField<int>(
          initialValue: 1,
          items: const [
            DropdownMenuItem(value: 1, child: Text('One')),
            DropdownMenuItem(value: 2, child: Text('Two')),
          ],
          onChanged: (value) => chosen = value,
        ),
      );
      await tester.tap(find.text('One'));
      await tester.pumpAndSettle();
      final menu = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .singleWhere(
            (painter) => '${painter.runtimeType}' == '_DropdownMenuPainter',
          );
      // The painter is private to Flutter; its fields are not.
      final dynamic painter = menu;
      expect(painter.color, expected.menu);
      expect(painter.elevation, 8);
      final option = find.text('Two').last;
      final text = tester.renderObject<RenderParagraph>(option).text.style!;
      expect(contrast(text.color!, expected.menu), greaterThanOrEqualTo(4.5));
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(chosen, 2);
    },
  );

  testWidgetsForEach(
    'Given a training place in both modes, when it is chosen, then only its row has the selection colours',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      final controllers = {
        for (final field in IntakeField.values)
          field: TextEditingController(
            text: field == IntakeField.trainingLocation ? 'Home' : '',
          ),
      };
      addTearDown(() {
        for (final controller in controllers.values) {
          controller.dispose();
        }
      });
      await pump(
        tester,
        theme,
        TrainingPreferencesFields(
          controllers: controllers,
          enabled: true,
          onChanged: (_) {},
        ),
      );
      final home = find.widgetWithText(ListTile, 'Home');
      final gym = find.widgetWithText(ListTile, 'Gym');
      expect(rowFill(tester, home), expected.row);
      expect(rowFill(tester, gym), Colors.transparent);
      Material card(Finder row) => tester.widget<Material>(
        find.ancestor(of: row, matching: find.byType(Material)).first,
      );
      expect(card(gym).color, expected.otherRow);
      final border = (card(home).shape! as RoundedRectangleBorder).side;
      expect(border.color, theme.colorScheme.primary);
      final label = tester
          .renderObject<RenderParagraph>(find.text('Home'))
          .text
          .style!;
      expect(label.color, expected.rowText);
      expect(contrast(label.color!, expected.row), greaterThanOrEqualTo(4.5));
    },
  );

  testWidgetsForEach(
    'Given a bottom sheet in both modes, when it opens, then its handle keeps its size and closes the sheet',
    _colors.entries,
    (tester, entry) async {
      final expected = entry.value;
      final theme = _theme(entry.key);
      late BuildContext context;
      await pump(
        tester,
        theme,
        Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      );
      showFitSheet<void>(
        context,
        builder: (_) => const FitSheetBody(title: 'Sheet', children: []),
      );
      await tester.pumpAndSettle();
      final handle = find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.constraints ==
                const BoxConstraints.tightFor(width: 32, height: 4),
      );
      expect(handle, findsOneWidget);
      final fill = tester.widget<Container>(handle).decoration;
      expect((fill! as BoxDecoration).color, expected.handle);
      await tester.drag(handle, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('Sheet'), findsNothing);
    },
  );
}
