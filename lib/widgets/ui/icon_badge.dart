import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// A round, tinted icon used in stat tiles, list rows and headers.
class IconBadge extends StatelessWidget {
  const IconBadge({
    required this.icon,
    this.tone = FitTone.brand,
    this.size = AppSizes.badge,
    super.key,
  });

  final IconData icon;
  final FitTone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = fitToneColors(context, tone);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colors.background,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: size * 0.55, color: colors.foreground),
      ),
    );
  }
}
