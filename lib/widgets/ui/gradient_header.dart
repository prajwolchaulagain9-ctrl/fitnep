import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// The softly tinted panel behind greetings, hero images and page headers.
class GradientHeader extends StatelessWidget {
  const GradientHeader({
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.xl),
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadius.hero,
        gradient: fitHeroGradient(context),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
