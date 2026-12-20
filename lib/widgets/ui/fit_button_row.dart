import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// Buttons side by side with equal widths, or stacked when their labels
/// would not fit on a small phone or with large text. Put the primary
/// `FilledButton` last.
class FitButtonRow extends StatelessWidget {
  const FitButtonRow({required this.children, super.key});

  final List<Widget> children;

  /// What a button with an icon and one longer word needs at normal text
  /// size.
  static const double _buttonWidth = 150;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final needed =
          MediaQuery.textScalerOf(context).scale(_buttonWidth) *
              children.length +
          AppSpacing.md * (children.length - 1);
      if (constraints.maxWidth < needed) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: children,
        );
      }
      return Row(
        spacing: AppSpacing.md,
        children: [for (final child in children) Expanded(child: child)],
      );
    },
  );
}
