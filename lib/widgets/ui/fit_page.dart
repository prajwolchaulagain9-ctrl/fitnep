import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// The frame around a page's content: inside the safe area, centred, with
/// content at most [maxWidth] wide. Use it for pages that arrange their own
/// content and padding, such as a list with a fixed header; a page that
/// simply scrolls uses [FitPageList] or [FitPageScroll].
class FitPageBody extends StatelessWidget {
  const FitPageBody({
    required this.child,
    this.maxWidth = AppLayout.contentWidth,
    this.bottom = true,
    super.key,
  });

  final Widget child;
  final double maxWidth;

  /// False when the child handles the bottom safe area itself.
  final bool bottom;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    bottom: bottom,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        // The child adds the page padding itself.
        constraints: BoxConstraints(
          maxWidth: maxWidth + AppLayout.pagePadding.horizontal,
        ),
        child: child,
      ),
    ),
  );
}

/// A scrolling page: the standard padding around [children], centred and at
/// most [maxWidth] wide. The whole width of the screen scrolls, also beside
/// the content on a tablet.
///
/// With [onRefresh] the page can be pulled down to reload, even when its
/// content is shorter than the screen. Children are built lazily; a form
/// uses [FitPageScroll], which keeps every field built.
class FitPageList extends StatelessWidget {
  const FitPageList({
    required this.children,
    this.onRefresh,
    this.controller,
    this.maxWidth = AppLayout.contentWidth,
    this.padding = AppLayout.pagePadding,
    this.hasFab = false,
    this.listKey,
    super.key,
  }) : _itemCount = null,
       _itemBuilder = null;

  /// For a list that can get long: builds only the cards on screen, with the
  /// standard gap between them.
  const FitPageList.builder({
    required int this._itemCount,
    required IndexedWidgetBuilder this._itemBuilder,
    this.onRefresh,
    this.controller,
    this.maxWidth = AppLayout.contentWidth,
    this.padding = AppLayout.pagePadding,
    this.hasFab = false,
    this.listKey,
    super.key,
  }) : children = const [];

  final List<Widget> children;
  final int? _itemCount;
  final IndexedWidgetBuilder? _itemBuilder;
  final RefreshCallback? onRefresh;
  final ScrollController? controller;
  final double maxWidth;
  final EdgeInsets padding;

  /// Leaves room under the last child for a floating action button.
  final bool hasFab;

  /// The key of the scrolling list itself.
  final Key? listKey;

  @override
  Widget build(BuildContext context) => _PageFrame(
    maxWidth: maxWidth,
    padding: padding,
    hasFab: hasFab,
    onRefresh: onRefresh,
    builder: (padding) {
      final physics = onRefresh == null
          ? null
          : const AlwaysScrollableScrollPhysics();
      if (_itemBuilder case final itemBuilder?) {
        return ListView.separated(
          key: listKey,
          controller: controller,
          physics: physics,
          padding: padding,
          itemCount: _itemCount!,
          itemBuilder: itemBuilder,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
        );
      }
      return ListView(
        key: listKey,
        controller: controller,
        physics: physics,
        padding: padding,
        children: children,
      );
    },
  );
}

/// Like [FitPageList] for a page whose children must all stay built: a form
/// (so it also validates fields that are scrolled off screen) or a short
/// details page. Dragging hides the keyboard.
class FitPageScroll extends StatelessWidget {
  const FitPageScroll({
    required this.children,
    this.onRefresh,
    this.controller,
    this.maxWidth = AppLayout.contentWidth,
    this.padding = AppLayout.pagePadding,
    this.hasFab = false,
    super.key,
  });

  final List<Widget> children;
  final RefreshCallback? onRefresh;
  final ScrollController? controller;
  final double maxWidth;
  final EdgeInsets padding;
  final bool hasFab;

  @override
  Widget build(BuildContext context) => _PageFrame(
    maxWidth: maxWidth,
    padding: padding,
    hasFab: hasFab,
    onRefresh: onRefresh,
    builder: (padding) => SingleChildScrollView(
      controller: controller,
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _PageFrame extends StatelessWidget {
  const _PageFrame({
    required this.maxWidth,
    required this.padding,
    required this.hasFab,
    required this.onRefresh,
    required this.builder,
  });

  final double maxWidth;
  final EdgeInsets padding;
  final bool hasFab;
  final RefreshCallback? onRefresh;
  final Widget Function(EdgeInsets padding) builder;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final side = (constraints.maxWidth - maxWidth) / 2;
        final view = builder(
          padding.copyWith(
            left: math.max(padding.left, side),
            right: math.max(padding.right, side),
            bottom: padding.bottom + (hasFab ? AppLayout.fabClearance : 0),
          ),
        );
        final onRefresh = this.onRefresh;
        return onRefresh == null
            ? view
            : RefreshIndicator(onRefresh: onRefresh, child: view);
      },
    ),
  );
}
