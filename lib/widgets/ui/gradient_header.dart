import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// The soft green wash used behind greetings, hero images and page headers.
class GradientHeader extends StatelessWidget {
  const GradientHeader({
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 24),
    this.borderRadius = const BorderRadius.vertical(
      bottom: Radius.circular(28),
    ),
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [
                  AppColors.darkHeroGradientStart,
                  AppColors.darkHeroGradientEnd,
                ]
              : const [AppColors.heroGradientStart, AppColors.heroGradientEnd],
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
