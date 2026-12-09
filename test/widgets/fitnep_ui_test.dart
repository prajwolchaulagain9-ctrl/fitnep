import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {ThemeMode mode = ThemeMode.light}) => MaterialApp(
  theme: AppTheme.light,
  darkTheme: AppTheme.dark,
  themeMode: mode,
  builder: (context, page) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: const TextScaler.linear(2)),
    child: page!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

const _bmiBands = [
  RangeBand(label: 'Under', start: 12, end: 18.5, color: Colors.amber),
  RangeBand(label: 'Healthy', start: 18.5, end: 25, color: Colors.green),
  RangeBand(label: 'Over', start: 25, end: 40, color: Colors.red),
];

Widget _gallery({VoidCallback? onTap}) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    const GradientHeader(child: Text('Hello, Sarah')),
    SectionHeader(
      title: 'Your progress',
      actionLabel: 'View all',
      onAction: () {},
    ),
    Row(
      children: [
        Expanded(
          child: StatTile(
            icon: Icons.directions_walk_rounded,
            label: 'Steps',
            value: '6,240',
            caption: '/ 10,000',
            onTap: onTap,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: StatTile(
            icon: Icons.water_drop_outlined,
            label: 'Water',
            value: '1.5 L',
            tone: FitTone.info,
          ),
        ),
      ],
    ),
    const StatusChip(label: 'Healthy range', tone: FitTone.success),
    const RingMetric(
      progress: .6,
      semanticLabel: 'BMI 22.5, normal range',
      center: Text('22.5'),
    ),
    const RangeScaleBar(
      bands: _bmiBands,
      value: 22.5,
      semanticLabel: 'BMI 22.5 on the healthy part of the scale',
    ),
    const TrendLineChart(
      semanticLabel: 'Weight history',
      unit: ' kg',
      points: [
        TrendPoint('Jan 1', 64),
        TrendPoint('Jan 7', 63.5),
        TrendPoint('Jan 14', 62.8),
        TrendPoint('Jan 21', 62),
      ],
    ),
    SuccessHero(
      title: 'Your meal plan is ready!',
      message: 'Your dietitian has shared your custom plan.',
      actionLabel: 'View plan',
      onAction: () {},
    ),
  ],
);

void main() {
  testWidgets(
    'components render in light and dark mode at 2x text on a small phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await tester.pumpWidget(_host(_gallery(), mode: mode));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$mode overflowed');
        expect(find.text('6,240'), findsOneWidget);
        expect(find.text('Healthy range'), findsOneWidget);
        expect(find.text('Your meal plan is ready!'), findsOneWidget);
      }
    },
  );

  testWidgets('metrics expose meaningful screen-reader labels', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(_gallery()));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Steps, 6,240, / 10,000'), findsOneWidget);
    expect(find.bySemanticsLabel('BMI 22.5, normal range'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Weight history. Jan 1 64 kg, Jan 7 63.5 kg, Jan 14 62.8 kg, Jan 21 62 kg',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('BMI 22.5 on the healthy part of the scale'),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a tappable stat tile reports taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(_gallery(onTap: () => taps++)));
    await tester.tap(find.text('6,240'));
    expect(taps, 1);
  });

  testWidgets('ring and chart handle edge values without errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const Column(
          children: [
            RingMetric(progress: 3, semanticLabel: 'over'),
            RingMetric(progress: double.nan, semanticLabel: 'invalid'),
            RangeScaleBar(bands: _bmiBands, value: 99, semanticLabel: 'high'),
            TrendLineChart(points: [], semanticLabel: 'empty'),
            TrendLineChart(
              points: [TrendPoint('Today', 70)],
              semanticLabel: 'one',
            ),
            TrendLineChart(
              points: [TrendPoint('A', 70), TrendPoint('B', 70)],
              semanticLabel: 'flat',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('No data yet'), findsOneWidget);
  });

  testWidgets('tones keep readable contrast in both modes', (tester) async {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        ),
      );
      for (final tone in FitTone.values) {
        final colors = fitToneColors(context, tone);
        expect(
          contrast(colors.foreground, colors.background),
          greaterThanOrEqualTo(4.5),
          reason: '$tone in ${theme.brightness}',
        );
      }
    }
  });
}
