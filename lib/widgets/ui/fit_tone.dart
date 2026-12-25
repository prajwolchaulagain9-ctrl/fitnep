import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// Semantic colour roles shared by FitNEP badges, chips and tiles.
enum FitTone { brand, success, warning, danger, info, review, neutral }

/// Foreground and background colours for a [FitTone] that stay readable in
/// light and dark mode.
({Color foreground, Color background}) fitToneColors(
  BuildContext context,
  FitTone tone,
) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;

  return switch (tone) {
    FitTone.brand => (
      foreground: colors.primary,
      background: colors.primaryContainer,
    ),
    FitTone.success => (
      foreground: dark ? AppColors.darkSuccess : AppColors.success,
      background: dark
          ? AppColors.darkStatusActiveContainer
          : AppColors.statusActiveContainer,
    ),
    FitTone.warning => (
      foreground: dark ? AppColors.darkWarning : AppColors.warning,
      background: dark
          ? AppColors.darkStatusPendingContainer
          : AppColors.statusPendingContainer,
    ),
    FitTone.danger => (
      foreground: colors.onErrorContainer,
      background: colors.errorContainer,
    ),
    FitTone.info => (
      foreground: colors.onTertiaryContainer,
      background: colors.tertiaryContainer,
    ),
    FitTone.review => (
      foreground: colors.onSecondaryContainer,
      background: colors.secondaryContainer,
    ),
    FitTone.neutral => (
      foreground: colors.onSurfaceVariant,
      background: colors.surfaceContainerHighest,
    ),
  };
}

/// The colour of a chart segment for [tone]. For large shapes only: text needs
/// the foreground of [fitToneColors].
Color fitToneChartColor(BuildContext context, FitTone tone) {
  final text = fitToneColors(context, tone).foreground;
  if (Theme.of(context).brightness == Brightness.dark) return text;
  return switch (tone) {
    FitTone.success => AppColors.chartSuccess,
    FitTone.info => AppColors.chartInfo,
    FitTone.warning => AppColors.chartWarning,
    FitTone.review => AppColors.chartReview,
    _ => text,
  };
}

/// The background of hero panels: a sage gradient in light mode, the plain
/// featured surface in dark mode.
LinearGradient fitHeroGradient(
  BuildContext context, {
  Alignment begin = Alignment.topCenter,
  Alignment end = Alignment.bottomCenter,
}) => LinearGradient(
  begin: begin,
  end: end,
  colors: Theme.of(context).brightness == Brightness.dark
      ? const [AppColors.darkFeatured, AppColors.darkFeatured]
      : const [AppColors.heroGradientStart, AppColors.heroGradientEnd],
);

/// The line and ring colour of charts.
Color fitChartAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.darkAccent
    : AppColors.accent;
