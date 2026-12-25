import 'dart:math' as math;

import 'package:fitnep/model/dietitians/dietitian_task_summary.dart';
import 'package:fitnep/view/dietitian/widgets/activity_ring.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_work_summary.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/dietitian/dietitian_task_summary_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

CompletedTasks _done(
  int intakes,
  int consultations,
  int followUps,
  int plans,
) => CompletedTasks(
  intakeReviews: intakes,
  consultations: consultations,
  followUps: followUps,
  plansSubmitted: plans,
);

final _today = _done(1, 2, 0, 3);
final _month = _done(11, 12, 13, 14);

Widget _app({
  CompletedTasks? today,
  CompletedTasks? month,
  bool noSummary = false,
  int? open = 4,
  bool openLoading = false,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  bool reducedMotion = false,
}) => ProviderScope(
  key: UniqueKey(),
  overrides: [
    dietitianTaskSummaryProvider.overrideWith(
      (ref) async => noSummary
          ? null
          : DietitianTaskSummary(
              today: today ?? _today,
              thisMonth: month ?? _month,
            ),
    ),
  ],
  child: MaterialApp(
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: mode,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: reducedMotion,
      ),
      child: child!,
    ),
    home: Scaffold(
      body: FitPageList(
        children: [
          DietitianWorkSummary(openTasks: open, openLoading: openLoading),
        ],
      ),
    ),
  ),
);

final _ring = find.byKey(const Key('dietitian_home_activity_ring'));
final _open = find.byKey(const Key('dietitian_home_open_tasks'));
const _kinds = ['intakes', 'consultations', 'follow_ups', 'plans'];

Finder _kind(String key) => find.byKey(Key('dietitian_home_done_$key'));

Finder _in(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.text(text));

ActivityRingPainter _painter(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(of: _ring, matching: find.byType(CustomPaint)),
            )
            .painter!
        as ActivityRingPainter;

/// Every part of the finished work shows [done], and nothing else.
void _expectShows(WidgetTester tester, CompletedTasks done) {
  final counts = [
    done.intakeReviews,
    done.consultations,
    done.followUps,
    done.plansSubmitted,
  ];
  final total = counts.reduce((a, b) => a + b);
  expect(_in(_ring, '$total'), findsOneWidget);
  for (final (index, kind) in _kinds.indexed) {
    expect(_in(_kind(kind), '${counts[index]}'), findsOneWidget, reason: kind);
  }
  final shares = _painter(tester).shares;
  for (final (index, share) in [
    shares.$1,
    shares.$2,
    shares.$3,
    shares.$4,
  ].indexed) {
    expect(share, moreOrLessEquals(total == 0 ? 0 : counts[index] / total));
  }
}

void main() {
  group('calculation', () {
    test('the total adds each kind once', () {
      expect(_done(1, 2, 4, 8).total, 15);
      expect(_done(0, 0, 7, 0).total, 7);
      expect(_done(0, 0, 0, 0).total, 0);
    });

    test('shares are the counts divided by the total', () {
      expect(activityShares(1, 2, 4, 1), (.125, .25, .5, .125));
      expect(activityShares(0, 0, 7, 0), (0, 0, 1, 0));
      expect(activityShares(0, 0, 0, 0), (0, 0, 0, 0));
    });

    test('a missing or invalid count is refused, never read as 0', () {
      const valid = {
        'intake_reviews': 1,
        'consultations': 2,
        'follow_ups': 3,
        'plans_submitted': 4,
      };
      expect(CompletedTasks.fromJson(valid).total, 10);
      for (final key in valid.keys) {
        for (final json in [
          {...valid}..remove(key),
          {...valid, key: null},
          {...valid, key: -1},
          {...valid, key: '1'},
        ]) {
          expect(() => CompletedTasks.fromJson(json), throwsFormatException);
        }
      }
      expect(() => CompletedTasks.fromJson(null), throwsFormatException);
    });
  });

  group('segments', () {
    List<({double start, double sweep, Color color})> segments(
      int a,
      int b,
      int c,
      int d,
    ) => ActivityRingPainter(
      shares: activityShares(a, b, c, d),
      colors: const [Colors.green, Colors.blue, Colors.amber, Colors.purple],
      track: Colors.grey,
    ).segments;

    test('follow the counts, in order and without overlap', () {
      for (final counts in [
        [1, 2, 3, 4],
        [5, 0, 5, 0],
        [1, 1, 1, 100000],
        [2147483647, 1, 2147483647, 1],
      ]) {
        final total = counts.reduce((a, b) => a + b);
        final drawn = segments(counts[0], counts[1], counts[2], counts[3]);
        final present = counts.where((count) => count > 0).toList();
        expect(drawn, hasLength(present.length));
        var start = -math.pi / 2;
        for (final (index, segment) in drawn.indexed) {
          final full = math.pi * 2 * present[index] / total;
          expect(segment.sweep, greaterThan(0));
          expect(segment.sweep.isFinite && segment.start.isFinite, isTrue);
          // The gap is taken evenly from inside the segment's exact share.
          expect(
            segment.start + segment.sweep / 2,
            moreOrLessEquals(start + full / 2, epsilon: 1e-9),
          );
          expect(segment.sweep, lessThan(full));
          expect(full - segment.sweep, lessThanOrEqualTo(.0701));
          start += full;
        }
        expect(start, moreOrLessEquals(math.pi * 1.5, epsilon: 1e-9));
      }
    });

    test('one kind fills the ring and none leaves it empty', () {
      final only = segments(0, 3, 0, 0).single;
      expect(only.sweep, math.pi * 2);
      expect(only.color, Colors.blue);
      expect(segments(0, 0, 0, 0), isEmpty);
    });
  });

  testWidgets('switching the period updates everything, again and again', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    _expectShows(tester, _today);
    expect(_in(_open, '4'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('This month'));
      await tester.pumpAndSettle();
      _expectShows(tester, _month);
      // Open work is what waits now, so it is the same for both periods and
      // never part of the total.
      expect(_in(_open, '4'), findsOneWidget);
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      _expectShows(tester, _today);
      expect(_in(_open, '4'), findsOneWidget);
    }
    // Interrupted halfway: the last choice wins.
    await tester.tap(find.text('This month'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('Today'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('This month'));
    await tester.pumpAndSettle();
    _expectShows(tester, _month);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('the ring moves smoothly, or at once with reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    final before = _painter(tester).shares.$3;
    await tester.tap(find.text('This month'));
    await tester.pump();
    await tester.pump(AppMotion.medium * .5);
    final halfway = _painter(tester).shares.$3;
    expect(halfway, greaterThan(before));
    expect(halfway, lessThan(13 / 50));
    // The numbers never show a value that is not a real count.
    expect(_in(_ring, '50'), findsOneWidget);

    await tester.pumpWidget(_app(reducedMotion: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This month'));
    await tester.pump();
    _expectShows(tester, _month);
  });

  testWidgets('no activity shows 0 and an empty ring', (tester) async {
    await tester.pumpWidget(_app(today: _done(0, 0, 0, 0), open: 0));
    await tester.pumpAndSettle();
    _expectShows(tester, _done(0, 0, 0, 0));
    expect(_in(_ring, 'Activities'), findsOneWidget);
    expect(_painter(tester).segments, isEmpty);
    expect(find.textContaining('%'), findsNothing);
    // And back from nothing.
    await tester.tap(find.text('This month'));
    await tester.pumpAndSettle();
    _expectShows(tester, _month);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a summary nothing looks like a real 0', (tester) async {
    await tester.pumpWidget(_app(noSummary: true));
    await tester.pumpAndSettle();
    expect(_in(_ring, '—'), findsOneWidget);
    for (final kind in _kinds) {
      expect(_in(_kind(kind), '—'), findsOneWidget);
    }
    expect(_painter(tester).segments, isEmpty);
  });

  testWidgets('open work is marked only while something waits', (tester) async {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final (open, loading, value, text, tone) in [
        (3, false, '3', 'Waiting for you now', FitTone.warning),
        (0, false, '0', 'Nothing is waiting for you now', FitTone.neutral),
        (null, false, '—', 'Some tasks could not be loaded', FitTone.neutral),
        (null, true, null, 'Loading…', FitTone.neutral),
      ]) {
        await tester.pumpWidget(
          _app(open: open, openLoading: loading, mode: mode),
        );
        await tester.pumpAndSettle();
        expect(_in(_open, 'Still open'), findsOneWidget);
        expect(_in(_open, text), findsOneWidget);
        if (value != null) expect(_in(_open, value), findsOneWidget);
        final box = tester.widget<Container>(_open).decoration as BoxDecoration;
        expect(
          box.color,
          fitToneColors(tester.element(_open), tone).background,
        );
        for (final label in tester.widgetList<Text>(
          find.descendant(of: _open, matching: find.byType(Text)),
        )) {
          final values = [
            label.style!.color!.computeLuminance(),
            box.color!.computeLuminance(),
          ]..sort();
          expect(
            (values.last + .05) / (values.first + .05),
            greaterThanOrEqualTo(4.5),
            reason: '$mode ${label.data}',
          );
        }
      }
    }
  });

  testWidgets('segments stand out from the card in both modes', (tester) async {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      await tester.pumpWidget(_app(mode: mode));
      await tester.pumpAndSettle();
      final card = Theme.of(tester.element(_ring)).cardTheme.color!;
      final colors = _painter(tester).colors;
      expect(colors.toSet(), hasLength(4));
      for (final color in colors) {
        final values = [color.computeLuminance(), card.computeLuminance()]
          ..sort();
        expect(
          (values.last + .05) / (values.first + .05),
          greaterThanOrEqualTo(3),
        );
      }
    }
  });

  testWidgets('screen readers get the total, every kind and open work', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(month: _done(1, 0, 0, 0)));
    await tester.pumpAndSettle();
    String label(Finder finder) => tester.getSemantics(finder).label;
    expect(label(_ring), 'Finished today: 6 activities');
    expect(_kinds.map((kind) => label(_kind(kind))), [
      'Intake reviews: 1',
      'Consultations: 2',
      'Follow-ups: 0',
      'Diet plans sent for review: 3',
    ]);
    expect(label(_open), 'Still open\nWaiting for you now\n4');
    await tester.tap(find.text('This month'));
    await tester.pumpAndSettle();
    expect(label(_ring), 'Finished this month: 1 activity');
    semantics.dispose();
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('fits every width and text size (${mode.name})', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final width in [320.0, 360.0, 412.0, 800.0]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          tester.view.physicalSize = Size(width, 1600);
          final large = _done(98765, 43210, 87654, 32109);
          await tester.pumpWidget(
            _app(today: large, open: 1234, mode: mode, textScale: scale),
          );
          await tester.pumpAndSettle();
          final reason = '$width at $scale';
          expect(tester.takeException(), isNull, reason: reason);
          _expectShows(tester, large);
          final ring = tester.getRect(_ring);
          expect(ring.width, ring.height, reason: reason);
          final cells = [
            for (final kind in _kinds) tester.getRect(_kind(kind)),
          ];
          for (final cell in [...cells, ring, tester.getRect(_open)]) {
            expect(cell.left, greaterThanOrEqualTo(0), reason: reason);
            expect(cell.right, lessThanOrEqualTo(width), reason: reason);
          }
          for (final cell in cells) {
            expect(cell.overlaps(ring), isFalse, reason: reason);
          }
          // The total stays inside the ring.
          final total = tester.getRect(_in(_ring, '${large.total}'));
          expect(total.left, greaterThan(ring.left + ActivityRing.strokeWidth));
          expect(total.right, lessThan(ring.right - ActivityRing.strokeWidth));
          if (scale == 1) {
            // One line for every name, so the card stays compact.
            for (final cell in cells) {
              expect(cell.height, lessThan(56), reason: reason);
            }
            // Two by two, below the ring on a phone and beside it when wide.
            expect(cells[1].top, cells[0].top, reason: reason);
            expect(cells[2].left, cells[0].left, reason: reason);
            expect(cells[2].top, greaterThan(cells[0].top), reason: reason);
            expect(
              width == 800
                  ? cells[0].left > ring.right
                  : cells[0].top > ring.bottom,
              isTrue,
              reason: reason,
            );
          }
        }
      }
    });
  }
}
