import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/each_case.dart';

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
            detail: LinearProgressIndicator(value: .75, minHeight: 6),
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

final _pageParts = Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  spacing: AppSpacing.md,
  children: [
    FitCardStrip(
      children: [
        for (final label in ['Assigned clients', 'Pending clients'])
          StatTile(icon: Icons.group_outlined, label: label, value: '12'),
      ],
    ),
    FitActionCard(
      icon: Icons.restaurant_menu_rounded,
      title: 'Meal library',
      subtitle: 'Your saved meals',
      onTap: () {},
    ),
    const FitSection(
      title: 'Payment details',
      children: [
        FitDetailRow(label: 'Amount', value: 'Rs. 5,000'),
        FitDetailRow(
          label: 'Reference',
          value: 'FN-2026-000123456789',
          icon: Icons.tag_rounded,
        ),
        FitPanelTile(title: 'Dal bhat', details: [Text('1 plate')]),
      ],
    ),
    for (final tone in FitTone.values)
      FitNotice(
        tone: tone,
        title: 'Changes requested',
        message: 'Please add a snack for the evening.',
        action: TextButton(onPressed: () {}, child: const Text('Open plan')),
      ),
    const FitErrorText('Enter a valid amount.'),
    FitInlineError(message: 'Could not load the meals.', onRetry: () {}),
    FitChoiceChips<String>(
      label: 'Status',
      options: const ['Active', 'Archived'],
      selected: 'Active',
      labelOf: (value) => value,
      onSelected: (_) {},
    ),
    FitButtonRow(
      children: [
        OutlinedButton(onPressed: () {}, child: const Text('Previous')),
        FilledButton(onPressed: () {}, child: const Text('Continue')),
      ],
    ),
    FitLoadMore(onPressed: () {}, error: 'No connection.'),
    FitEmptyState(title: 'Nothing here yet', message: 'New plans show here.'),
    FitErrorState(message: 'Try again later.', onRetry: () {}, onBack: () {}),
    const FitErrorState.noAccess(),
  ],
);

void main() {
  testWidgets(
    "Given the FitNep UI components on a small phone with 2x text, when they render in light and dark mode, then they fit",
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

  testWidgets(
    "Given the FitNep UI metrics, when screen readers read them, then they expose meaningful labels",
    (tester) async {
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
    },
  );

  testWidgets(
    "Given a tappable stat tile, when the user taps it, then it reports taps",
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(_gallery(onTap: () => taps++)));
      await tester.tap(find.text('6,240'));
      expect(taps, 1);
    },
  );

  testWidgets(
    "Given ring and chart edge values, when they render, then they handle edge values without errors",
    (tester) async {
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
    },
  );

  testWidgets(
    "Given the FitNep UI tones, when they render in both modes, then they keep readable contrast",
    (tester) async {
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
                return Column(
                  children: [
                    for (final tone in FitTone.values)
                      StatusChip(label: tone.name, tone: tone),
                  ],
                );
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
          // The label is real text, so colour never carries meaning alone.
          expect(find.text(tone.name), findsOneWidget);
        }
      }
    },
  );

  testWidgetsForEach(
    "Given FitNep page parts in both modes on a small phone with 2x text, when they render, then they fit the screen",
    bothModes,
    (tester, mode) async {
      tester.view.physicalSize = const Size(320, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_host(_pageParts, mode: mode));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Assigned clients'), findsOneWidget);
      expect(find.text('Could not load the meals.'), findsOneWidget);
    },
  );

  testWidgets(
    "Given confirmAction, when it is checked, then it is true only for the confirm button",
    (tester) async {
      final answers = <bool>[];
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await confirmAction(
                  context,
                  title: 'Delete this template?',
                  message: 'It cannot be restored.',
                  confirmLabel: 'Delete',
                  destructive: true,
                ),
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      );

      Future<void> ask() async {
        await tester.tap(find.text('Ask'));
        await tester.pumpAndSettle();
      }

      await ask();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await ask();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await ask();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(answers, [false, false, true]);
    },
  );

  testWidgets(
    "Given a bottom sheet with the keyboard open, when it shows, then its button stays above the keyboard",
    (tester) async {
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showFitSheet<void>(
                  context,
                  builder: (_) => FitSheetBody(
                    title: 'Add a note',
                    footer: FilledButton(
                      onPressed: () {},
                      child: const Text('Save'),
                    ),
                    children: const [TextField()],
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();

      final screen =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getBottomLeft(find.text('Save')).dy,
        lessThanOrEqualTo(screen - 300),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given a tablet, when a page list renders, then it is centred at the content width",
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: FitPageList(children: [FitCard(child: Text('Card'))]),
          ),
        ),
      );
      final card = tester.getRect(find.byType(FitCard));
      expect(card.width, lessThanOrEqualTo(AppLayout.contentWidth));
      expect(card.center.dx, 640);
    },
  );

  testWidgets(
    "Given the search field, when its text is cleared, then it clears its text and tells the caller",
    (tester) async {
      var cleared = 0;
      await tester.pumpWidget(
        _host(FitSearchField(label: 'Search foods', onClear: () => cleared++)),
      );
      expect(find.byTooltip('Clear search'), findsNothing);
      await tester.enterText(find.byType(TextField), 'dal');
      await tester.pump();
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('dal'), findsNothing);
      expect(cleared, 1);
    },
  );
}
