import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Both colour modes, for [testWidgetsForEach].
const bothModes = [ThemeMode.light, ThemeMode.dark];

/// One widget test that runs [body] for each of [cases], such as both colour
/// modes or several screen sizes.
///
/// Every case starts on an empty screen with the default view settings, after
/// [setUp]. A failure starts with the name of its case; colour modes are named
/// by default, other cases need [name].
void testWidgetsForEach<T>(
  String description,
  Iterable<T> cases,
  Future<void> Function(WidgetTester tester, T value) body, {
  String Function(T value)? name,
  void Function()? setUp,
}) {
  assert(cases.isNotEmpty);
  testWidgets(description, (tester) async {
    // Also after a failure, so that it cannot affect the next test.
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    for (final value in cases) {
      final label = name?.call(value) ?? _modeName(value);
      try {
        setUp?.call();
        await body(tester, value);
        // What the test framework would report at the end of a single test.
        final error = tester.takeException();
        if (error != null) fail('$error');
      } catch (error, stack) {
        Error.throwWithStackTrace(
          TestFailure('Failed for $label:\n$error'),
          stack,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    }
  });
}

String _modeName(Object? value) => switch (value) {
  ThemeMode(:final name) => '$name mode',
  Brightness(:final name) => '$name mode',
  ThemeData(:final brightness) => _modeName(brightness),
  MapEntry(:final key) => _modeName(key),
  _ => throw ArgumentError.value(value, 'value', 'give this case a name'),
};
