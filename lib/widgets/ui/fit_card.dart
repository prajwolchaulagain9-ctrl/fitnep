import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// The themed card border, for a card that needs its own shape.
BorderSide fitCardBorder(BuildContext context) {
  final theme = Theme.of(context);
  return switch (theme.cardTheme.shape) {
    OutlinedBorder(:final side) => side,
    _ => BorderSide(color: theme.colorScheme.outlineVariant),
  };
}

/// The standard FitNEP content card: rounded, softly outlined and optionally
/// tappable. It follows the app's [CardThemeData], so light and dark mode and
/// future theme changes apply automatically.
class FitCard extends StatelessWidget {
  const FitCard({
    required this.child,
    this.onTap,
    this.padding = AppLayout.cardPadding,
    this.color,
    this.margin,
    this.shape,
    this.semanticLabel,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  /// Overrides the themed card colour, e.g. for a highlighted card.
  final Color? color;
  final EdgeInsetsGeometry? margin;
  final ShapeBorder? shape;

  /// Read by screen readers instead of the card's children when set.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    final card = Card(
      color: color,
      margin: margin,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
    if (semanticLabel == null) return card;
    return Semantics(
      label: semanticLabel,
      button: onTap != null,
      excludeSemantics: true,
      child: card,
    );
  }
}
