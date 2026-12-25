import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// Dashboard cards in one horizontally scrolling row.
///
/// Every card keeps the same width (wider with large text, never shrunk to
/// fit) and is as tall as the tallest one, so a narrow phone shows part of
/// the next card instead of squeezing all of them.
class FitCardStrip extends StatelessWidget {
  const FitCardStrip({
    required this.children,
    this.cardWidth = defaultCardWidth,
    super.key,
  });

  static const double defaultCardWidth = 160;

  /// How much wider a card may get with large text.
  static const double maxTextGrowth = 1.4;

  final List<Widget> children;

  /// The card width at normal text size.
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    final growth = MediaQuery.textScalerOf(context)
        .scale(1)
        .clamp(1.0, maxTextGrowth);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            for (final child in children)
              SizedBox(width: cardWidth * growth, child: child),
          ],
        ),
      ),
    );
  }
}

/// Dashboard tiles in two equal columns, or in one column when large text
/// would squeeze them. Tiles in the same row are equally tall.
class FitTileGrid extends StatelessWidget {
  const FitTileGrid({
    required this.children,
    this.twoColumnWidth = 280,
    super.key,
  });

  final List<Widget> children;

  /// The width two columns need at normal text size.
  final double twoColumnWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final growth = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
      if (constraints.maxWidth < twoColumnWidth * growth) {
        return FitCardColumn(children: children);
      }
      return FitCardColumn(
        children: [
          for (var i = 0; i < children.length; i += 2)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Expanded(child: children[i]),
                  Expanded(
                    child: i + 1 < children.length
                        ? children[i + 1]
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// Cards in one column with the standard gap between them.
class FitCardColumn extends StatelessWidget {
  const FitCardColumn({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.md,
    children: children,
  );
}
