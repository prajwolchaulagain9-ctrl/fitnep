import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// Semantic colour roles shared by FitNEP badges, chips and tiles.
enum FitTone { brand, success, warning, danger, info, neutral }

/// Foreground and background colours for a [FitTone] that stay readable in
/// light and dark mode.
({Color foreground, Color background}) fitToneColors(
  BuildContext context,
  FitTone tone,
) {
  final colors = Theme.of(context).colorScheme;
  Color bg(Color tone, Color light) =>
      AppColors.statusSurface(context, tone, light);
  // Start from the shared status tone, then keep shifting it away from the
  // background until text reaches WCAG AA (4.5:1). Amber needs this in light
  // mode; the other tones already pass.
  Color fg(Color tone, Color light) {
    final background = bg(tone, light);
    final target = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black;
    var color = AppColors.statusTone(context, tone);
    for (
      var step = 0;
      step < 10 && _contrast(color, background) < 4.5;
      step++
    ) {
      color = Color.lerp(color, target, .12)!;
    }
    return color;
  }

  return switch (tone) {
    FitTone.brand => (
      foreground: colors.primary,
      background: colors.primaryContainer,
    ),
    FitTone.success => (
      foreground: fg(AppColors.success, AppColors.statusActiveContainer),
      background: bg(AppColors.success, AppColors.statusActiveContainer),
    ),
    FitTone.warning => (
      foreground: fg(AppColors.warning, AppColors.statusPendingContainer),
      background: bg(AppColors.warning, AppColors.statusPendingContainer),
    ),
    FitTone.danger => (
      foreground: fg(AppColors.error, AppColors.statusInactiveContainer),
      background: bg(AppColors.error, AppColors.statusInactiveContainer),
    ),
    FitTone.info => (
      foreground: colors.onTertiaryContainer,
      background: colors.tertiaryContainer,
    ),
    FitTone.neutral => (
      foreground: colors.onSurfaceVariant,
      background: colors.surfaceContainerHighest,
    ),
  };
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

/// The soft green background of hero panels, lightest first.
LinearGradient fitHeroGradient(
  BuildContext context, {
  Alignment begin = Alignment.topCenter,
  Alignment end = Alignment.bottomCenter,
}) => LinearGradient(
  begin: begin,
  end: end,
  colors: Theme.of(context).brightness == Brightness.dark
      ? const [AppColors.darkHeroGradientStart, AppColors.darkHeroGradientEnd]
      : const [AppColors.heroGradientStart, AppColors.heroGradientEnd],
);

/// The line and ring colour of charts.
Color fitChartAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.darkAccent
    : AppColors.accent;
