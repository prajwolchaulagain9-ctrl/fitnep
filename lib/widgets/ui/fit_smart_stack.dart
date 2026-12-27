import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../view/theme/app_tokens.dart';

/// One card of a [FitSmartStack].
class FitSmartStackCard {
  const FitSmartStackCard({
    required this.id,
    required this.label,
    required this.child,
  });

  /// Identifies the card in its stack. It must be unique and never change, so
  /// the card keeps its state when the cards are reordered.
  final String id;

  /// The card's name, read by screen readers before its position.
  final String label;

  /// Usually a `FitCard` or `StatTile`. It takes at least the height it needs,
  /// so it cannot hold a `Spacer`; a list inside it needs a height of its own.
  final Widget child;
}

/// Dashboard cards on pages of two that the reader swipes sideways, with page
/// dots and previous and next buttons.
///
/// The two cards are side by side where they fit and stacked where they do
/// not. The stack is as tall as its tallest page, so it never jumps between
/// pages. It moves only when the reader moves it and stops at both ends.
///
/// The cards are shown in the order of [cards]. The page is kept only while
/// the stack is on screen; when the cards change, it follows the card that was
/// showing. An empty stack shows nothing, so the section shows its own message.
class FitSmartStack extends StatefulWidget {
  const FitSmartStack({
    required this.label,
    required this.cards,
    this.equalCardHeights = false,
    super.key,
  });

  /// The section's name for screen readers. A `SectionHeader` above the stack
  /// shows it.
  final String label;
  final List<FitSmartStackCard> cards;

  /// Makes every card as tall as the tallest one of all pages. Otherwise only
  /// two cards side by side are equally tall.
  final bool equalCardHeights;

  static const cardsPerPage = 2;

  /// The width two cards need side by side at normal text size.
  static const double sideBySideWidth = 290;

  /// With more pages than this, "Page 2 of 9" takes the place of the dots.
  static const maxDots = 6;

  static const previousKey = Key('fit_smart_stack_previous');
  static const nextKey = Key('fit_smart_stack_next');
  static const pageKey = Key('fit_smart_stack_page');

  @override
  State<FitSmartStack> createState() => _FitSmartStackState();
}

class _FitSmartStackState extends State<FitSmartStack> {
  final _controller = ScrollController(keepScrollOffset: false);
  final _previousFocus = FocusNode();
  final _nextFocus = FocusNode();

  /// The card IDs last shown, also when the caller changes its own list.
  late List<String> _ids = _readIds();
  int _page = 0;

  /// The width of a page at the last layout.
  double _pageWidth = 0;

  /// Button moves still running. The page changes when they start, so the
  /// positions they pass are ignored.
  int _moves = 0;

  int get _pageCount => (_ids.length / FitSmartStack.cardsPerPage).ceil();

  List<String> _readIds() {
    final ids = [for (final card in widget.cards) card.id];
    assert(
      ids.toSet().length == ids.length,
      'Two cards of the stack "${widget.label}" have the same ID: $ids',
    );
    return ids;
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_followSwipe);
  }

  @override
  void didUpdateWidget(FitSmartStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final showing = _ids
        .skip(_page * FitSmartStack.cardsPerPage)
        .take(FitSmartStack.cardsPerPage)
        .toList();
    _ids = _readIds();
    final kept = showing.where(_ids.contains).firstOrNull;
    final page = kept == null
        ? math.max(0, math.min(_page, _pageCount - 1))
        : _ids.indexOf(kept) ~/ FitSmartStack.cardsPerPage;
    if (page == _page) return;
    _page = page;
    _showPage();
  }

  /// Puts the scroll position on [_page] before the next layout, so no other
  /// page is shown for a frame after the cards or the width change.
  void _showPage() {
    if (!_controller.hasClients) return;
    final position = _controller.position..correctPixels(_page * _pageWidth);
    if (position.isScrollingNotifier.value) {
      // Ends a move that would still go to the old place.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) {
          _controller.jumpTo(_page * _pageWidth);
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _previousFocus.dispose();
    _nextFocus.dispose();
    super.dispose();
  }

  void _followSwipe() {
    if (_moves > 0 || _pageCount == 0 || _pageWidth == 0) return;
    final page = (_controller.offset / _pageWidth).round().clamp(
      0,
      _pageCount - 1,
    );
    if (page != _page) setState(() => _page = page);
  }

  Future<void> _goTo(int page) async {
    if (page < 0 || page >= _pageCount) return;
    final hadFocus = _previousFocus.hasFocus || _nextFocus.hasFocus;
    setState(() => _page = page);
    if (hadFocus) {
      // The button for this direction switches off at the end; keep keyboard
      // users in the stack.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_page == _pageCount - 1) _previousFocus.requestFocus();
        if (_page == 0) _nextFocus.requestFocus();
      });
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(page * _pageWidth);
      return;
    }
    _moves++;
    await _controller.animateTo(
      page * _pageWidth,
      duration: AppMotion.medium,
      curve: Curves.easeOutCubic,
    );
    _moves--;
    // A swipe may have taken over from the button.
    if (mounted && _controller.hasClients) _followSwipe();
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.cards;
    if (cards.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.xxs,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              if (width != _pageWidth) {
                _pageWidth = width;
                _showPage();
              }
              final growth = MediaQuery.textScalerOf(context)
                  .scale(1)
                  .clamp(1.0, 2.0);
              return SingleChildScrollView(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                physics: const PageScrollPhysics(),
                child: _CardPages(
                  pageWidth: width,
                  sideBySide: width >= FitSmartStack.sideBySideWidth * growth,
                  equalHeights: widget.equalCardHeights,
                  children: [
                    for (final (index, card) in cards.indexed)
                      _card(card, index),
                  ],
                ),
              );
            },
          ),
          if (_pageCount > 1) _controls(),
        ],
      ),
    );
  }

  Widget _card(FitSmartStackCard card, int index) {
    final hidden = index ~/ FitSmartStack.cardsPerPage != _page;
    return ExcludeFocus(
      key: ValueKey(card.id),
      excluding: hidden,
      child: ExcludeSemantics(
        excluding: hidden,
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: '${card.label}, card ${index + 1} of ${_ids.length}',
          child: card.child,
        ),
      ),
    );
  }

  Widget _controls() {
    final position = 'Page ${_page + 1} of $_pageCount';
    return Row(
      children: [
        IconButton(
          key: FitSmartStack.previousKey,
          focusNode: _previousFocus,
          tooltip: 'Previous cards',
          onPressed: _page == 0 ? null : () => _goTo(_page - 1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Semantics(
            key: FitSmartStack.pageKey,
            container: true,
            liveRegion: true,
            label: position,
            excludeSemantics: true,
            child: _pageCount > FitSmartStack.maxDots
                ? Text(
                    position,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelLarge,
                  )
                : _PageDots(count: _pageCount, page: _page),
          ),
        ),
        IconButton(
          key: FitSmartStack.nextKey,
          focusNode: _nextFocus,
          tooltip: 'Next cards',
          onPressed: _page == _pageCount - 1 ? null : () => _goTo(_page + 1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

/// One dot per page. The current one is wider, not only another colour.
class _PageDots extends StatelessWidget {
  const _PageDots({required this.count, required this.page});

  final int count;
  final int page;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: AppSpacing.xs,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            width: i == page ? AppSpacing.xxl : AppSpacing.sm,
            height: AppSpacing.sm,
            decoration: ShapeDecoration(
              color: i == page ? colors.primary : colors.outline,
              shape: const StadiumBorder(),
            ),
          ),
      ],
    );
  }
}

/// Lays the cards out on pages of two, next to each other.
///
/// All cards are children of this one widget, so a card keeps its state when
/// it moves to another page or the layout changes. It measures the cards by
/// laying them out: `IntrinsicHeight` cannot measure cards with a
/// `LayoutBuilder`, such as the charts.
class _CardPages extends MultiChildRenderObjectWidget {
  const _CardPages({
    required this.pageWidth,
    required this.sideBySide,
    required this.equalHeights,
    required super.children,
  });

  final double pageWidth;
  final bool sideBySide;
  final bool equalHeights;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCardPages(pageWidth, sideBySide, equalHeights);

  @override
  void updateRenderObject(BuildContext context, _RenderCardPages renderObject) {
    renderObject
      ..pageWidth = pageWidth
      ..sideBySide = sideBySide
      ..equalHeights = equalHeights;
  }
}

class _CardPagesParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderCardPages extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CardPagesParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CardPagesParentData> {
  _RenderCardPages(this._pageWidth, this._sideBySide, this._equalHeights);

  static const _gap = AppSpacing.md;

  double _pageWidth;
  set pageWidth(double value) {
    if (value == _pageWidth) return;
    _pageWidth = value;
    markNeedsLayout();
  }

  bool _sideBySide;
  set sideBySide(bool value) {
    if (value == _sideBySide) return;
    _sideBySide = value;
    markNeedsLayout();
  }

  bool _equalHeights;
  set equalHeights(bool value) {
    if (value == _equalHeights) return;
    _equalHeights = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CardPagesParentData) {
      child.parentData = _CardPagesParentData();
    }
  }

  double _measure(RenderBox card, double width, [double minHeight = 0]) {
    // Never a fixed height: a card that grows later must reach this layout.
    card.layout(
      BoxConstraints(minWidth: width, maxWidth: width, minHeight: minHeight),
      parentUsesSize: true,
    );
    return card.size.height;
  }

  void _place(RenderBox card, double left, double top) =>
      (card.parentData! as _CardPagesParentData).offset = Offset(left, top);

  /// The height of the tallest card, each measured at the width it gets.
  double _tallestCard() {
    var tallest = 0.0;
    var index = 0;
    for (var card = firstChild; card != null; card = childAfter(card)) {
      final alone = index.isEven && childAfter(card) == null;
      final width = _sideBySide && !alone ? _halfWidth : _pageWidth;
      tallest = math.max(tallest, _measure(card, width));
      index++;
    }
    return tallest;
  }

  double get _halfWidth => (_pageWidth - _gap) / 2;

  @override
  void performLayout() {
    final minHeight = _equalHeights ? _tallestCard() : 0.0;
    var left = 0.0;
    var height = 0.0;
    var first = firstChild;
    while (first != null) {
      final second = childAfter(first);
      _place(first, left, 0);
      final double pageHeight;
      if (second == null) {
        pageHeight = _measure(first, _pageWidth, minHeight);
      } else if (_sideBySide) {
        final width = _halfWidth;
        pageHeight = math.max(
          _measure(first, width, minHeight),
          _measure(second, width, minHeight),
        );
        _measure(first, width, pageHeight);
        _measure(second, width, pageHeight);
        _place(second, left + width + _gap, 0);
      } else {
        final top = _measure(first, _pageWidth, minHeight) + _gap;
        pageHeight = top + _measure(second, _pageWidth, minHeight);
        _place(second, left, top);
      }
      height = math.max(height, pageHeight);
      left += _pageWidth;
      first = second == null ? null : childAfter(second);
    }
    size = constraints.constrain(Size(left, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
