import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _previous = find.byKey(FitSmartStack.previousKey);
final _next = find.byKey(FitSmartStack.nextKey);
final _position = find.byKey(FitSmartStack.pageKey, skipOffstage: false);

/// What a screen reader can reach now with this name.
FinderBase<SemanticsNode> _spoken(String label) =>
    find.semantics.byLabel(label);

Finder _cardAt(String id) => find.byKey(Key('card-$id'));

FitSmartStackCard _card(String id, [Widget? child]) => FitSmartStackCard(
  id: id,
  label: 'Card $id',
  child: FitCard(key: Key('card-$id'), child: child ?? Text('Text $id')),
);

/// Cards named a, b, c and so on.
List<FitSmartStackCard> _cards(int count) => [
  for (var i = 0; i < count; i++) _card(String.fromCharCode(97 + i)),
];

/// A card with state of its own: tapping it counts up.
class _Counter extends StatefulWidget {
  const _Counter(this.id);

  final String id;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => _taps++),
    child: Text('${widget.id}: $_taps'),
  );
}

void main() {
  /// Shows [cards] on a phone or tablet of [width], with the page padding.
  Future<void> show(
    WidgetTester tester,
    List<FitSmartStackCard> cards, {
    double width = 360,
    double textScale = 1,
    ThemeMode mode = ThemeMode.light,
    bool reducedMotion = false,
    bool equalCardHeights = false,
    ScrollController? page,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        themeAnimationDuration: Duration.zero,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            controller: page,
            padding: AppLayout.pagePadding,
            children: [
              FitSmartStack(
                label: 'Test stack',
                cards: cards,
                equalCardHeights: equalCardHeights,
              ),
              const Text('Below'),
              const SizedBox(height: 1200),
            ],
          ),
        ),
      ),
    );
  }

  /// The cards that are fully inside the stack, from left to right.
  List<String> visible(WidgetTester tester) {
    final area = tester.getRect(find.byType(FitSmartStack)).inflate(.5);
    return [
      for (var i = 0; i < 26; i++)
        if (_cardAt(String.fromCharCode(97 + i)) case final card
            when card.evaluate().isNotEmpty)
          if (tester.getRect(card) case final rect
              when rect.left >= area.left && rect.right <= area.right)
            String.fromCharCode(97 + i),
    ];
  }

  String position(WidgetTester tester) =>
      tester.widget<Semantics>(_position).properties.label!;

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<IconButton>(button).onPressed != null;

  Future<void> swipe(WidgetTester tester, String from, double dx) async {
    await tester.fling(_cardAt(from), Offset(dx, 0), 800);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  group('Cards and pages', () {
    testWidgets(
      'Given no cards, when the stack shows, then it takes no space',
      (tester) async {
        await show(tester, []);
        expect(
          tester
              .getSize(find.byType(FitSmartStack, skipOffstage: false))
              .height,
          0,
        );
        expect(_position, findsNothing);
      },
    );

    testWidgets(
      'Given one or two cards, when the stack shows, then there is one page without controls',
      (tester) async {
        await show(tester, _cards(1));
        // A card alone on a page uses the whole width.
        expect(tester.getSize(_cardAt('a')).width, 328);
        expect(_position, findsNothing);
        expect(_next, findsNothing);

        await show(tester, _cards(2));
        expect(visible(tester), ['a', 'b']);
        expect(tester.getSize(_cardAt('a')).width, 158);
        expect(_position, findsNothing);
        expect(_next, findsNothing);
        await swipe(tester, 'a', -200);
        expect(visible(tester), ['a', 'b']);
      },
    );

    for (final (count, pages, last) in [
      (3, 2, ['c']),
      (4, 2, ['c', 'd']),
      (5, 3, ['e']),
      (12, 6, ['k', 'l']),
    ]) {
      testWidgets(
        'Given $count cards, when every page is opened, then $pages pages show them in order',
        (tester) async {
          await show(tester, _cards(count));
          expect(
            find.descendant(
              of: _position,
              matching: find.byType(AnimatedContainer),
            ),
            findsNWidgets(pages),
          );
          final seen = <String>[];
          for (var page = 1; page <= pages; page++) {
            expect(position(tester), 'Page $page of $pages');
            seen.addAll(visible(tester));
            if (page < pages) await tap(tester, _next);
          }
          expect(seen, [for (final card in _cards(count)) card.id]);
          expect(visible(tester), last);
          expect(enabled(tester, _next), isFalse);
        },
      );
    }

    testWidgets(
      'Given more pages than dots fit, when the stack shows, then the page is written out',
      (tester) async {
        await show(tester, _cards(13), width: 320, textScale: 2);
        expect(find.text('Page 1 of 7'), findsOneWidget);
        await tap(tester, _next);
        expect(find.text('Page 2 of 7'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Given two cards with the same ID, when the stack shows, then it is reported',
      (tester) async {
        await show(tester, [_card('a'), _card('a')]);
        expect(tester.takeException(), isAssertionError);
      },
    );
  });

  group('Equal card heights', () {
    /// The painted surface of a card, not only the space around it.
    Rect surface(WidgetTester tester, String id) => tester.getRect(
      find
          .descendant(
            of: find.byKey(Key('card-$id'), skipOffstage: false),
            matching: find.byType(Material, skipOffstage: false),
            skipOffstage: false,
          )
          .first,
    );
    double height(WidgetTester tester, String id) => surface(tester, id).height;

    /// [count] cards of one line, except the last, which holds a box of [tall].
    List<FitSmartStackCard> uneven(int count, double tall) => [
      ..._cards(count - 1),
      _card(_cards(count).last.id, SizedBox(height: tall)),
    ];
    final padding = AppLayout.cardPadding.vertical;

    /// Every page shows whole cards inside the stack, and nothing below moves.
    Future<void> expectNothingClipped(WidgetTester tester, int count) async {
      final below = tester.getTopLeft(find.text('Below')).dy;
      for (var page = 0; page * 2 < count; page++) {
        if (page > 0) await tap(tester, _next);
        final shown = visible(tester);
        expect(shown, [
          for (final card in _cards(count).skip(page * 2).take(2)) card.id,
        ]);
        final area = tester.getRect(find.byType(FitSmartStack));
        final controls = tester.getRect(_next);
        for (final id in shown) {
          final card = surface(tester, id);
          expect(card.top, greaterThanOrEqualTo(area.top));
          expect(card.bottom, lessThanOrEqualTo(controls.top));
        }
        expect(tester.getTopLeft(find.text('Below')).dy, below);
      }
      expect(tester.takeException(), isNull);
    }

    for (final (layout, count, width, textScale, sideBySide) in [
      ('phone', 6, 360.0, 1.0, true),
      ('phone, odd count', 5, 360.0, 1.0, true),
      ('tablet', 6, 800.0, 1.0, true),
      ('tablet, large text', 6, 800.0, 2.0, true),
      ('narrow phone', 6, 320.0, 1.0, false),
      ('narrow phone, large text', 6, 320.0, 2.0, false),
      ('narrow phone, odd count', 5, 320.0, 2.0, false),
    ]) {
      testWidgets(
        'Given a $layout with the tallest card last, when every page opens, then all $count cards are as tall and whole',
        (tester) async {
          await show(
            tester,
            uneven(count, 200),
            width: width,
            textScale: textScale,
            equalCardHeights: true,
          );
          final ids = [for (final card in _cards(count)) card.id];
          final tallest = height(tester, ids.last);
          expect(tallest, closeTo(200 + padding, 2));
          for (final id in ids) {
            expect(height(tester, id), tallest, reason: id);
          }
          final a = surface(tester, 'a');
          final b = surface(tester, 'b');
          expect(b.top, sideBySide ? a.top : a.bottom + AppSpacing.md);
          await expectNothingClipped(tester, count);
        },
      );
    }

    testWidgets(
      'Given a card on a later page, when its own content grows and shrinks, then all cards and the stack follow',
      (tester) async {
        final tall = ValueNotifier(100.0);
        addTearDown(tall.dispose);
        final cards = [
          ..._cards(4),
          _card(
            'e',
            ValueListenableBuilder(
              valueListenable: tall,
              builder: (_, value, _) => SizedBox(height: value),
            ),
          ),
          _card('f'),
        ];
        for (final width in [360.0, 320.0]) {
          await show(tester, cards, width: width, equalCardHeights: true);
          for (final value in [260.0, 140.0, 300.0, 100.0]) {
            // Only the card itself rebuilds, not the stack.
            tall.value = value;
            await tester.pump();
            final expected = height(tester, 'e');
            expect(expected, closeTo(value + padding, 2));
            for (final id in ['a', 'b', 'c', 'd', 'f']) {
              expect(height(tester, id), expected, reason: '$id at $value');
            }
            final pageHeight = width == 360
                ? expected
                : expected * 2 + AppSpacing.md;
            expect(
              tester.getRect(_next).top - surface(tester, 'a').top,
              closeTo(pageHeight + AppSpacing.xxs, .5),
            );
          }
        }
        await expectNothingClipped(tester, 6);
      },
    );

    testWidgets(
      'Given text that wraps, when the width and the text size change, then the shared height is measured again',
      (tester) async {
        List<FitSmartStackCard> cards() => [
          ..._cards(5),
          _card('f', Text(List.filled(20, 'word').join(' '))),
        ];
        Future<double> shared(double width, double textScale) async {
          await show(
            tester,
            cards(),
            width: width,
            textScale: textScale,
            equalCardHeights: true,
          );
          final heights = {for (final card in cards()) height(tester, card.id)};
          expect(heights, hasLength(1), reason: '$width at $textScale');
          expect(tester.takeException(), isNull);
          return heights.single;
        }

        final phone = await shared(360, 1);
        final tablet = await shared(800, 1);
        expect(tablet, lessThan(phone));
        expect(await shared(800, 2), greaterThan(tablet));
        expect(await shared(360, 1), phone);
      },
    );

    testWidgets(
      'Given a counted card on page 2, when equal heights switch on and off, then its state and the page stay',
      (tester) async {
        List<FitSmartStackCard> cards() => [
          ..._cards(3),
          _card('d', const _Counter('d')),
          _card('e', const SizedBox(height: 200)),
        ];
        await show(tester, cards());
        await tap(tester, _next);
        await tap(tester, find.text('d: 0'));
        for (final equal in [true, false]) {
          await show(tester, cards(), equalCardHeights: equal);
          expect(find.text('d: 1'), findsOneWidget);
          expect(position(tester), 'Page 2 of 3');
          expect(
            height(tester, 'c'),
            equal ? height(tester, 'e') : lessThan(height(tester, 'e')),
          );
        }
      },
    );

    testWidgets(
      'Given the default, when cards differ, then only cards side by side are equally tall',
      (tester) async {
        const stack = FitSmartStack(label: 'Test stack', cards: []);
        expect(stack.equalCardHeights, isFalse);
        await show(tester, uneven(4, 200));
        expect(height(tester, 'c'), height(tester, 'd'));
        expect(height(tester, 'a'), height(tester, 'b'));
        expect(height(tester, 'a'), lessThan(height(tester, 'c')));

        await show(tester, uneven(4, 200), width: 320);
        expect(height(tester, 'c'), height(tester, 'a'));
        expect(height(tester, 'c'), lessThan(height(tester, 'd')));
      },
    );
  });

  group('Navigation', () {
    testWidgets(
      'Given five cards, when the reader swipes, then pages follow and stop at both ends',
      (tester) async {
        await show(tester, _cards(5));
        await swipe(tester, 'a', 200);
        expect(visible(tester), ['a', 'b']);
        expect(position(tester), 'Page 1 of 3');
        await swipe(tester, 'b', -200);
        expect(visible(tester), ['c', 'd']);
        expect(position(tester), 'Page 2 of 3');
        await swipe(tester, 'c', -200);
        expect(visible(tester), ['e']);
        await swipe(tester, 'e', -200);
        expect(visible(tester), ['e']);
        expect(position(tester), 'Page 3 of 3');
        await swipe(tester, 'e', 200);
        expect(visible(tester), ['c', 'd']);
        expect(position(tester), 'Page 2 of 3');
      },
    );

    testWidgets(
      'Given five cards, when the buttons are used, then they stop at both ends',
      (tester) async {
        await show(tester, _cards(5));
        expect(enabled(tester, _previous), isFalse);
        // Two quick taps count as two pages.
        await tester.tap(_next);
        await tester.pump(const Duration(milliseconds: 20));
        await tester.tap(_next);
        await tester.pumpAndSettle();
        expect(visible(tester), ['e']);
        expect(enabled(tester, _next), isFalse);
        await tap(tester, _next);
        expect(visible(tester), ['e']);
        await tap(tester, _previous);
        await tap(tester, _previous);
        expect(visible(tester), ['a', 'b']);
        expect(enabled(tester, _previous), isFalse);
      },
    );

    testWidgets(
      'Given a button move, when the reader swipes back during it, then the page shown is the page named',
      (tester) async {
        await show(tester, _cards(6));
        await tester.tap(_next);
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.flingFrom(
          const Offset(100, 40),
          const Offset(250, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(visible(tester), ['a', 'b']);
        expect(position(tester), 'Page 1 of 3');
      },
    );

    testWidgets(
      'Given an open stack, when nobody touches it, then it never moves',
      (tester) async {
        await show(tester, _cards(5));
        await tester.pump(const Duration(minutes: 5));
        expect(visible(tester), ['a', 'b']);
        expect(tester.hasRunningAnimations, isFalse);
      },
    );

    testWidgets(
      'Given reduced motion, when a button is used, then the page changes at once',
      (tester) async {
        await show(tester, _cards(5), reducedMotion: true);
        await tester.tap(_next);
        await tester.pump();
        expect(visible(tester), ['c', 'd']);
        final dots = find.descendant(
          of: _position,
          matching: find.byType(AnimatedContainer),
        );
        expect(tester.getSize(dots.at(1)).width, AppSpacing.xxl);

        // Without it, the page is still on its way after the first frame.
        await show(tester, _cards(5));
        await tester.tap(_next);
        await tester.pump();
        expect(visible(tester), isNot(['e']));
        await tester.pumpAndSettle();
        expect(visible(tester), ['e']);
      },
    );

    testWidgets(
      'Given a page with a stack, when the reader drags up on a card, then the page scrolls',
      (tester) async {
        final page = ScrollController();
        addTearDown(page.dispose);
        await show(tester, _cards(5), page: page);
        await tester.drag(_cardAt('a'), const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(page.offset, greaterThan(100));
        expect(position(tester), 'Page 1 of 3');
      },
    );

    testWidgets(
      'Given a list inside a card, when it is dragged up and then sideways, then the list scrolls and the stack still swipes',
      (tester) async {
        final list = ScrollController();
        final page = ScrollController();
        addTearDown(list.dispose);
        addTearDown(page.dispose);
        await show(tester, [
          _card(
            'a',
            SizedBox(
              height: 120,
              child: ListView(
                controller: list,
                children: [for (var i = 0; i < 30; i++) Text('Row $i')],
              ),
            ),
          ),
          ..._cards(4).skip(1),
        ], page: page);
        await tester.drag(_cardAt('a'), const Offset(0, -100));
        await tester.pumpAndSettle();
        expect(list.offset, greaterThan(50));
        expect(page.offset, 0);
        expect(visible(tester), ['a', 'b']);
        // A slightly slanted swipe, as thumbs make them.
        await tester.fling(_cardAt('a'), const Offset(-150, 30), 800);
        await tester.pumpAndSettle();
        expect(visible(tester), ['c', 'd']);
      },
    );
  });

  group('Layout', () {
    for (final (width, textScale, sideBySide) in [
      (320.0, 1.0, false),
      (320.0, 2.0, false),
      (360.0, 1.0, true),
      (360.0, 2.0, false),
      (800.0, 1.0, true),
      (800.0, 2.0, true),
    ]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets(
          'Given a screen of $width px with text at $textScale in ${mode.name} mode, when each page is opened, then the cards fit',
          (tester) async {
            await show(
              tester,
              [
                _card(
                  'a',
                  const Text('Venkatanarasimharajuvaripeta breakfast records'),
                ),
                const FitSmartStackCard(
                  id: 'b',
                  label: 'Steps',
                  child: StatTile(
                    key: Key('card-b'),
                    icon: Icons.directions_walk_rounded,
                    label: 'Steps Counter',
                    value: '—',
                    caption: 'Not connected',
                    captionMaxLines: 2,
                  ),
                ),
                ..._cards(5).skip(2),
              ],
              width: width,
              textScale: textScale,
              mode: mode,
            );
            final first = tester.getRect(_cardAt('a'));
            final second = tester.getRect(_cardAt('b'));
            if (sideBySide) {
              expect(second.left - first.right, AppSpacing.md);
              expect(second.top, first.top);
              expect(second.height, first.height);
            } else {
              expect(second.top - first.bottom, AppSpacing.md);
              expect(second.left, first.left);
              expect(first.width, width - 32);
            }
            // The page below never moves, whatever page is shown.
            final below = tester.getTopLeft(find.text('Below'));
            for (var i = 0; i < 2; i++) {
              await tap(tester, _next);
              expect(tester.getTopLeft(find.text('Below')), below);
            }
            expect(visible(tester), ['e']);
            expect(tester.getSize(_cardAt('e')).width, width - 32);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'Given the second page, when the phone is turned, then the same cards stay with their state',
      (tester) async {
        final cards = [
          for (final id in ['a', 'b', 'c', 'd', 'e']) _card(id, _Counter(id)),
        ];
        await show(tester, cards, width: 320);
        await tap(tester, _next);
        await tap(tester, find.text('d: 0'));
        for (final width in [800.0, 360.0, 320.0]) {
          await show(tester, cards, width: width);
          expect(visible(tester), ['c', 'd'], reason: '$width');
          expect(find.text('d: 1'), findsOneWidget);
          expect(position(tester), 'Page 2 of 3');
        }
      },
    );

    testWidgets(
      'Given the last of many pages, when a wide screen turns narrow during a move, then that page is shown',
      (tester) async {
        await show(tester, _cards(10), width: 800);
        for (var i = 0; i < 3; i++) {
          await tap(tester, _next);
        }
        await tester.tap(_next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await show(tester, _cards(10), width: 320);
        await tester.pumpAndSettle();
        expect(visible(tester), ['i', 'j']);
        expect(position(tester), 'Page 5 of 5');
        await show(tester, _cards(10), width: 800);
        await show(tester, _cards(10), width: 320);
        expect(visible(tester), ['i', 'j']);
      },
    );

    testWidgets(
      'Given a card that loads, when it grows later, then the stack grows and nothing is cut off',
      (tester) async {
        final lines = ValueNotifier(1);
        addTearDown(lines.dispose);
        Widget growing() => ValueListenableBuilder(
          valueListenable: lines,
          builder: (_, count, _) => Text(List.filled(count, 'Line').join('\n')),
        );
        await show(tester, [_card('a', growing()), ..._cards(4).skip(1)]);
        final before = tester.getSize(_cardAt('a')).height;
        final below = tester.getTopLeft(find.text('Below')).dy;
        lines.value = 9;
        await tester.pump();
        final after = tester.getSize(_cardAt('a')).height;
        expect(after, greaterThan(before + 50));
        expect(tester.getSize(_cardAt('b')).height, after);
        expect(
          tester.getTopLeft(find.text('Below')).dy,
          moreOrLessEquals(below + after - before),
        );
        lines.value = 1;
        await tester.pump();
        expect(tester.getSize(_cardAt('a')).height, before);
        expect(tester.takeException(), isNull);
      },
    );

    for (final (width, textScale) in [
      (320.0, 1.0),
      (320.0, 2.0),
      (360.0, 1.0),
      (800.0, 1.0),
    ]) {
      testWidgets(
        'Given the real charts on a screen of $width px with text at $textScale, when they are in cards, then they fit whole and can be swiped',
        (tester) async {
          await show(
            tester,
            [
              _card(
                'a',
                TrendLineChart(
                  semanticLabel: 'Weight history',
                  unit: ' kg',
                  showValueAxis: true,
                  interactive: true,
                  points: [
                    for (var day = 1; day <= 28; day += 7)
                      TrendPoint(
                        'Dec $day',
                        64 - day / 10,
                        date: DateTime.utc(2026, 12, day),
                      ),
                  ],
                ),
              ),
              _card(
                'b',
                const RangeScaleBar(
                  semanticLabel: 'BMI 25',
                  value: 25,
                  bands: [
                    RangeBand(
                      label: 'Under',
                      start: 12,
                      end: 18.5,
                      color: Colors.amber,
                    ),
                    RangeBand(
                      label: 'Healthy',
                      start: 18.5,
                      end: 40,
                      color: Colors.green,
                    ),
                  ],
                ),
              ),
              ..._cards(4).skip(2),
            ],
            width: width,
            textScale: textScale,
          );
          await tester.pumpAndSettle();
          for (final (id, type) in [
            ('a', TrendLineChart),
            ('b', RangeScaleBar),
          ]) {
            final card = tester.getRect(_cardAt(id)).inflate(.5);
            final chart = tester.getRect(find.byType(type));
            expect(chart.height, greaterThan(20));
            expect(card.contains(chart.topLeft), isTrue);
            expect(card.contains(chart.bottomRight), isTrue);
          }
          await tester.fling(
            find.byType(TrendLineChart),
            const Offset(-120, 0),
            800,
          );
          await tester.pumpAndSettle();
          expect(visible(tester), ['c', 'd']);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Changing cards', () {
    List<FitSmartStackCard> counters(String ids) => [
      for (final id in ids.split('')) _card(id, _Counter(id)),
    ];

    testWidgets(
      'Given a card that was used, when the cards are reordered, then it stays on screen with its state',
      (tester) async {
        await show(tester, counters('abcdef'));
        await tap(tester, _next);
        await tap(tester, find.text('c: 0'));
        await show(tester, counters('cabdef'));
        // On the first frame, without passing the old page.
        expect(visible(tester), ['a', 'c']);
        expect(find.text('c: 1'), findsOneWidget);
        expect(position(tester), 'Page 1 of 3');
        await show(tester, counters('abdefc'));
        expect(visible(tester), ['c', 'f']);
        expect(find.text('c: 1'), findsOneWidget);
        expect(position(tester), 'Page 3 of 3');
        await tester.pumpAndSettle();
        expect(visible(tester), ['c', 'f']);
      },
    );

    testWidgets(
      'Given the last page, when cards are removed, then a page that exists is shown',
      (tester) async {
        await show(tester, counters('abcdef'));
        await tap(tester, _next);
        await tap(tester, _next);
        // The first card is gone, so the stack follows the other one.
        await show(tester, counters('abcdf'));
        expect(visible(tester), ['f']);
        await show(tester, counters('abcd'));
        expect(visible(tester), ['c', 'd']);
        expect(position(tester), 'Page 2 of 2');
        expect(enabled(tester, _next), isFalse);
        await show(tester, counters('a'));
        expect(visible(tester), ['a']);
        expect(_position, findsNothing);
        await show(tester, []);
        await show(tester, counters('abc'));
        expect(visible(tester), ['a', 'b']);
        expect(position(tester), 'Page 1 of 2');
        await tap(tester, _next);
        expect(visible(tester), ['c']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Given a list the caller changes in place, when a card is removed, then the page still follows the cards',
      (tester) async {
        final cards = counters('abcdef');
        await show(tester, cards);
        await tap(tester, _next);
        cards.removeRange(0, 2);
        await show(tester, cards);
        expect(visible(tester), ['c', 'd']);
        expect(position(tester), 'Page 1 of 2');
      },
    );

    testWidgets(
      'Given a move in progress, when the cards change, then the page shown is the page named',
      (tester) async {
        await show(tester, counters('abcdef'));
        await tester.tap(_next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await show(tester, counters('cdabef'));
        await tester.pumpAndSettle();
        expect(visible(tester), ['c', 'd']);
        expect(position(tester), 'Page 1 of 3');
        await tap(tester, _next);
        expect(visible(tester), ['a', 'b']);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Accessibility', () {
    testWidgets(
      'Given a screen reader, when the page changes, then it hears the cards of that page and its number',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await show(tester, _cards(5));
        expect(_spoken('Test stack'), findsOneWidget);
        expect(_spoken('Card a, card 1 of 5'), findsOneWidget);
        expect(_spoken('Card b, card 2 of 5'), findsOneWidget);
        expect(_spoken('Text a'), findsOneWidget);
        expect(_spoken('Card c, card 3 of 5'), findsNothing);
        expect(_spoken('Text c'), findsNothing);
        expect(
          tester.getSemantics(_position),
          isSemantics(label: 'Page 1 of 3', isLiveRegion: true),
        );
        expect(
          tester.getSemantics(_previous),
          isSemantics(
            tooltip: 'Previous cards',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
          ),
        );
        expect(
          tester.getSemantics(_next),
          isSemantics(
            tooltip: 'Next cards',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
          ),
        );
        // The way a screen reader presses the button.
        tester.semantics.tap(find.semantics.byAction(SemanticsAction.tap));
        await tester.pumpAndSettle();
        expect(_spoken('Page 2 of 3'), findsOneWidget);
        expect(_spoken('Card c, card 3 of 5'), findsOneWidget);
        expect(_spoken('Text a'), findsNothing);
        semantics.dispose();
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given ${mode.name} mode, when the controls show, then they are large enough and the current dot is wider and clear',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await show(tester, _cards(5), width: 320, mode: mode);
          for (final button in [_previous, _next]) {
            final size = tester.getSize(button);
            expect(size.width, greaterThanOrEqualTo(AppSizes.tapTarget));
            expect(size.height, greaterThanOrEqualTo(AppSizes.tapTarget));
          }
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          final dots = find.descendant(
            of: _position,
            matching: find.byType(AnimatedContainer),
          );
          expect(
            [for (var i = 0; i < 3; i++) tester.getSize(dots.at(i)).width],
            [AppSpacing.xxl, AppSpacing.sm, AppSpacing.sm],
          );
          final colors = Theme.of(tester.element(_position));
          final page = colors.scaffoldBackgroundColor.computeLuminance();
          for (var i = 0; i < 2; i++) {
            final dot = tester.widget<AnimatedContainer>(dots.at(i));
            final shade = (dot.decoration! as ShapeDecoration).color!
                .computeLuminance();
            final contrast = shade > page
                ? (shade + .05) / (page + .05)
                : (page + .05) / (shade + .05);
            expect(contrast, greaterThanOrEqualTo(3), reason: 'dot $i');
          }
          semantics.dispose();
        },
      );
    }

    testWidgets(
      'Given a keyboard, when Tab is pressed through the stack, then focus skips hidden cards and stays on the buttons',
      (tester) async {
        await show(tester, [
          for (final id in ['a', 'b', 'c']) _card(id, _Counter(id)),
        ]);
        String focused() {
          final context = FocusManager.instance.primaryFocus!.context!;
          final counter = context.findAncestorWidgetOfExactType<_Counter>();
          if (counter != null) return counter.id;
          final button = context.findAncestorWidgetOfExactType<IconButton>();
          return button?.tooltip ?? 'elsewhere';
        }

        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final order = <String>[];
        for (var i = 0; i < 3; i++) {
          await press(LogicalKeyboardKey.tab);
          order.add(focused());
        }
        expect(order, ['a', 'b', 'Next cards']);
        expect(visible(tester), ['a', 'b']);

        // "Next cards" switches off on the last page.
        await press(LogicalKeyboardKey.enter);
        expect(visible(tester), ['c']);
        expect(focused(), 'Previous cards');
        await press(LogicalKeyboardKey.enter);
        expect(visible(tester), ['a', 'b']);
        expect(focused(), 'Next cards');
      },
    );
  });
}
