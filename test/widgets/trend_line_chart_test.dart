import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(
  Widget child, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => MaterialApp(
  theme: AppTheme.light,
  darkTheme: AppTheme.dark,
  themeMode: mode,
  builder: (context, page) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: page!,
  ),
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(16), child: child),
  ),
);

TrendPoint _on(int month, int day, double kg, {int year = 2026}) {
  final date = DateTime.utc(year, month, day);
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return TrendPoint('${months[month - 1]} $day', kg, date: date);
}

LineChartData _data(WidgetTester tester) =>
    tester.widget<LineChart>(find.byType(LineChart)).data;

List<double> _xs(WidgetTester tester) => [
  for (final spot in _data(tester).lineBarsData.single.spots) spot.x,
];

/// The text of every axis label drawn inside the chart.
List<String> _axisLabels(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: find.byType(LineChart), matching: find.byType(Text)),
  ))
    if ((text.data ?? '').isNotEmpty) text.data!,
];

/// Taps the plot where the point with x value [x] is drawn.
Future<void> _tapPointAt(WidgetTester tester, double x) async {
  final data = _data(tester);
  final rect = tester.getRect(find.byType(LineChart));
  final left = data.titlesData.leftTitles.sideTitles.showTitles
      ? data.titlesData.leftTitles.sideTitles.reservedSize
      : 0.0;
  final width = rect.width - left;
  final dx =
      rect.left + left + (x - data.minX) / (data.maxX - data.minX) * width;
  // The right edge itself is outside the chart's hit area.
  await tester.tapAt(
    Offset(dx.clamp(rect.left + 1, rect.right - 2), rect.top + 30),
  );
  await tester.pumpAndSettle();
}

final _irregular = [
  _on(12, 1, 72),
  _on(12, 2, 71.6),
  _on(12, 10, 71.5),
  _on(12, 31, 70.2),
];

void main() {
  group('existing callers (no dates, no options)', () {
    testWidgets(
      "Given points with labels and a read-out, when the trend line chart renders, then points stay evenly spaced with labels and read-out",
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(
            const TrendLineChart(
              semanticLabel: 'Weight history',
              unit: ' kg',
              points: [
                TrendPoint('Jan 1', 64),
                TrendPoint('Jan 7', 63.5),
                TrendPoint('Jan 21', 62),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(_xs(tester), [0, 1, 2]);
        final data = _data(tester);
        expect(data.minX, 0);
        expect(data.maxX, 2);
        expect(data.minY, isNaN, reason: 'fl_chart still picks the scale');
        expect(data.titlesData.leftTitles.sideTitles.showTitles, isFalse);
        expect(data.lineTouchData.enabled, isFalse);
        expect(data.gridData.horizontalInterval, 1);
        expect(_axisLabels(tester), ['Jan 1', 'Jan 7', 'Jan 21']);
        expect(
          find.byKey(const Key('trend_line_chart_selection')),
          findsNothing,
        );
        expect(
          find.bySemanticsLabel(
            'Weight history. Jan 1 64 kg, Jan 7 63.5 kg, Jan 21 62 kg',
          ),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );

    testWidgets(
      "Given points with only some dates, when the trend line chart renders, then points stay evenly spaced",
      (tester) async {
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'mixed',
              points: [_on(12, 1, 70), const TrendPoint('No date', 71)],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(_xs(tester), [0, 1]);
      },
    );
  });

  group('date spacing', () {
    testWidgets(
      "Given points on calendar days, when the trend line chart renders, then points sit by calendar day, gaps included",
      (tester) async {
        await tester.pumpWidget(
          _host(TrendLineChart(semanticLabel: 'Weight', points: _irregular)),
        );
        await tester.pumpAndSettle();
        // Dec 2 → Dec 10 is eight days wide, Dec 10 → Dec 31 is twenty-one.
        expect(_xs(tester), [0, 1, 9, 30]);
        expect(_data(tester).minX, 0);
        expect(_data(tester).maxX, 30);
      },
    );

    testWidgets(
      "Given points with dates and times of day, when the trend line chart renders, then points are ordered by date and the time of day is ignored",
      (tester) async {
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              points: [
                TrendPoint('Dec 20', 70, date: DateTime.utc(2026, 12, 20, 23)),
                TrendPoint('Dec 5', 72, date: DateTime.utc(2026, 12, 5, 1)),
                TrendPoint('Dec 6', 71, date: DateTime.utc(2026, 12, 6, 22)),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(_xs(tester), [0, 1, 15]);
        expect(
          [for (final spot in _data(tester).lineBarsData.single.spots) spot.y],
          [72, 71, 70],
        );
      },
    );

    testWidgets(
      "Given date labels, when the trend line chart renders, then labels are spread out, never one per day",
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _host(TrendLineChart(semanticLabel: 'Weight', points: _irregular)),
        );
        await tester.pumpAndSettle();
        final labels = _axisLabels(tester);
        expect(labels.first, 'Dec 1');
        expect(labels.last, 'Dec 31');
        expect(labels.length, inInclusiveRange(2, 6));
        _expectNoOverlap(tester);
      },
    );

    testWidgets(
      "Given a long span across years, when date labels show, then months are labeled with the year",
      (tester) async {
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              points: [_on(3, 1, 80, year: 2025), _on(12, 1, 74)],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final labels = _axisLabels(tester);
        expect(labels.first, 'Mar 2025');
        expect(labels.last, 'Dec 2026');
      },
    );
  });

  group('value axis', () {
    test("Given values, when rounded steps are made, then they round to at most four steps", () {
      expect(TrendLineChart.valueScale([70.2, 72.8]), (
        min: 70.0,
        max: 73.0,
        step: 1.0,
      ));
      expect(TrendLineChart.valueScale([61, 89.5]), (
        min: 60.0,
        max: 90.0,
        step: 10.0,
      ));
      expect(TrendLineChart.valueScale([70.1, 70.6]), (
        min: 70.0,
        max: 70.6,
        step: 0.2,
      ));
      // A flat line or one point gets one step either side.
      expect(TrendLineChart.valueScale([70, 70]), (
        min: 69.0,
        max: 71.0,
        step: 1.0,
      ));
      expect(TrendLineChart.valueScale([70.5]), (
        min: 70.0,
        max: 71.0,
        step: 1.0,
      ));
    });

    test(
      "Given values, when they are formatted, then they have no float noise",
      () {
        expect(TrendLineChart.formatValue(70), '70');
        expect(TrendLineChart.formatValue(70.5), '70.5');
        expect(TrendLineChart.formatValue(70.6000000001), '70.6');
        expect(TrendLineChart.formatValue(70.25), '70.25');
      },
    );

    testWidgets(
      "Given rounded steps, when the chart renders, then it shows the steps and scales the chart to them",
      (tester) async {
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              unit: ' kg',
              showValueAxis: true,
              points: _irregular,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final data = _data(tester);
        expect(data.minY, 70);
        expect(data.maxY, 72);
        expect(data.gridData.horizontalInterval, 1);
        final values = _axisLabels(tester)
            .where((label) => RegExp(r'^\d').hasMatch(label))
            .toList();
        expect(values, ['70', '71', '72']);
      },
    );
  });

  group('touch', () {
    testWidgets(
      "Given a chart point, when it is tapped, then its date and value show",
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              unit: ' kg',
              showValueAxis: true,
              interactive: true,
              points: _irregular,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final selection = find.byKey(const Key('trend_line_chart_selection'));
        expect(
          tester.widget<Text>(selection).data,
          TrendLineChart.selectionHint,
        );

        await _tapPointAt(tester, 9);
        expect(tester.widget<Text>(selection).data, 'Dec 10: 71.5 kg');
        await _tapPointAt(tester, 30);
        expect(tester.widget<Text>(selection).data, 'Dec 31: 70.2 kg');
        await _tapPointAt(tester, 1);
        expect(tester.widget<Text>(selection).data, 'Dec 2: 71.6 kg');
        expect(
          tester.getSemantics(selection),
          matchesSemantics(label: 'Dec 2: 71.6 kg', isLiveRegion: true),
        );
        semantics.dispose();
      },
    );

    testWidgets(
      "Given a chart without interaction, when it is tapped, then it ignores taps",
      (tester) async {
        await tester.pumpWidget(
          _host(TrendLineChart(semanticLabel: 'Weight', points: _irregular)),
        );
        await tester.pumpAndSettle();
        expect(_data(tester).lineTouchData.enabled, isFalse);
        await _tapPointAt(tester, 9);
        expect(
          find.byKey(const Key('trend_line_chart_selection')),
          findsNothing,
        );
      },
    );

    testWidgets(
      "Given a point is selected, when new points arrive, then the earlier choice clears",
      (tester) async {
        Widget chart(List<TrendPoint> points) => _host(
          TrendLineChart(
            semanticLabel: 'Weight',
            unit: ' kg',
            interactive: true,
            points: points,
          ),
        );
        await tester.pumpWidget(chart(_irregular));
        await tester.pumpAndSettle();
        await _tapPointAt(tester, 30);
        expect(find.text('Dec 31: 70.2 kg'), findsOneWidget);
        await tester.pumpWidget(chart(_irregular.sublist(0, 2)));
        await tester.pumpAndSettle();
        expect(find.text(TrendLineChart.selectionHint), findsOneWidget);
      },
    );
  });

  group('empty and single point', () {
    testWidgets(
      "Given no points and every option on, when the chart renders, then it shows a message",
      (tester) async {
        await tester.pumpWidget(
          _host(
            const TrendLineChart(
              semanticLabel: 'Weight',
              points: [],
              showValueAxis: true,
              interactive: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('No data yet'), findsOneWidget);
        expect(find.byType(LineChart), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      "Given one dated point, when the chart renders, then it sits in the middle with its date",
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              unit: ' kg',
              showValueAxis: true,
              interactive: true,
              points: [_on(12, 18, 70.5)],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_xs(tester), [0]);
        expect(_data(tester).minX, -1);
        expect(_data(tester).maxX, 1);
        expect(_axisLabels(tester), containsAll(['Dec 18', '70', '71']));
        expect(_axisLabels(tester).where((label) => label.startsWith('Dec')), [
          'Dec 18',
        ]);
        await _tapPointAt(tester, 0);
        expect(find.text('Dec 18: 70.5 kg'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Weight. 1 entry. Dec 18 70.5 kg'),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );
  });

  testWidgets(
    "Given a dated chart, when a screen reader reads it, then it reads out a summary and every point",
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          TrendLineChart(
            semanticLabel: 'Weight history',
            unit: ' kg',
            points: _irregular,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel(
          'Weight history. 4 entries from Dec 1 to Dec 31, lowest 70.2 kg, '
          'highest 72 kg. Dec 1 72 kg, Dec 2 71.6 kg, Dec 10 71.5 kg, '
          'Dec 31 70.2 kg',
        ),
        findsOneWidget,
      );
      semantics.dispose();
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the chart in ${mode.name} mode at 320 px and 2x text, when it renders, then it fits without overlapping labels",
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final points = [
          for (var day = 1; day <= 30; day += 3) _on(11, day, 70 + day / 10),
        ];
        await tester.pumpWidget(
          _host(
            TrendLineChart(
              semanticLabel: 'Weight',
              unit: ' kg',
              showValueAxis: true,
              interactive: true,
              points: points,
            ),
            mode: mode,
            textScale: 2,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        _expectNoOverlap(tester);
        // Too narrow for two dates at this size: the latest one is kept.
        expect(_axisLabels(tester), contains('Nov 28'));
        await _tapPointAt(tester, 27);
        expect(find.text('Nov 28: 72.8 kg'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final context = tester.element(find.byType(LineChart));
        expect(
          Theme.of(context).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );
        // The line uses the theme's accent colour.
        expect(
          _data(tester).lineBarsData.single.color,
          mode == ThemeMode.dark ? AppColors.darkAccent : AppColors.accent,
        );
      },
    );
  }
}

/// No two date labels under the chart overlap.
void _expectNoOverlap(WidgetTester tester) {
  final rects = [
    for (final element
        in find
            .descendant(of: find.byType(LineChart), matching: find.byType(Text))
            .evaluate())
      if (RegExp(r'^[A-Z]').hasMatch((element.widget as Text).data ?? ''))
        tester.getRect(find.byWidget(element.widget)),
  ]..sort((first, second) => first.left.compareTo(second.left));
  expect(rects, isNotEmpty);
  for (var index = 1; index < rects.length; index++) {
    expect(
      rects[index].left,
      greaterThanOrEqualTo(rects[index - 1].right),
      reason: 'date labels $index and ${index - 1} overlap',
    );
  }
}
