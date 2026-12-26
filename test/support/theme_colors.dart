import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The WCAG contrast ratio of two opaque colours.
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

/// The fill that the list tile [row] draws, for example while it is selected.
Color rowFill(WidgetTester tester, Finder row) {
  final ink = tester.widget<Ink>(
    find.descendant(of: row, matching: find.byType(Ink)).first,
  );
  return (ink.decoration! as ShapeDecoration).color!;
}
