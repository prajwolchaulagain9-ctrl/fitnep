import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_card.dart';
import 'section_header.dart';

/// A titled part of a details page: the section header with one card of
/// content under it, such as a list of `FitDetailRow`s.
///
/// Put [AppSpacing.section] above it. A group of tappable rows is a
/// `FitSettingsGroup` instead.
class FitSection extends StatelessWidget {
  const FitSection({
    required this.title,
    required this.children,
    this.padding = AppLayout.cardPadding,
    super.key,
  });

  final String title;
  final List<Widget> children;

  /// Inside the card.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.md,
    children: [
      SectionHeader(title: title),
      FitCard(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ],
  );
}
