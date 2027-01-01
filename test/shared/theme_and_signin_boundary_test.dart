import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/shared/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Protects the approved palette and the WCAG AA contrast: 4.5:1 for text, 3:1
  // for control outlines.
  test('Given both FitNep palettes, when text and controls render, then contrast keeps them readable', () {
    expect(AppTheme.light.scaffoldBackgroundColor, const Color(0xFFF5F5EC));
    expect(AppTheme.light.colorScheme.primary, const Color(0xFF52613B));
    expect(AppTheme.dark.scaffoldBackgroundColor, const Color(0xFF0B0C0F));
    expect(AppTheme.dark.colorScheme.primary, const Color(0xFF83C9A5));
    expect(
      AppTheme.light.colorScheme.primaryContainer,
      const Color(0xFFE9EDDC),
    );
    expect(AppTheme.dark.colorScheme.primaryContainer, const Color(0xFF25302C));
    expect(AppTheme.light.cardTheme.color, const Color(0xFFFBFAF5));
    expect(AppTheme.dark.cardTheme.color, const Color(0xFF17191E));
    expect(
      AppTheme.dark.bottomSheetTheme.backgroundColor,
      const Color(0xFF17191E),
    );
    expect(AppTheme.dark.dialogTheme.backgroundColor, const Color(0xFF17191E));
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05));
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final c = theme.colorScheme;
      final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(cardShape.borderRadius, AppRadius.card);
      expect(
        cardShape.side.color,
        theme.brightness == Brightness.dark
            ? const Color(0xFF313540)
            : c.outlineVariant,
      );
      expect(
        contrast(cardShape.side.color, theme.cardTheme.color!),
        lessThan(1.5),
      );
      expect(contrast(c.onSurface, c.surface), greaterThanOrEqualTo(4.5));
      final input = theme.inputDecorationTheme;
      final idleFill = WidgetStateProperty.resolveAs(input.fillColor!, {});
      expect(contrast(c.outline, idleFill), greaterThanOrEqualTo(3));
      expect(contrast(c.onSurfaceVariant, idleFill), greaterThanOrEqualTo(4.5));
      final focusedLabel = WidgetStateProperty.resolveAs(
        input.floatingLabelStyle!,
        {WidgetState.focused},
      );
      final focusedFill = WidgetStateProperty.resolveAs(input.fillColor!, {
        WidgetState.focused,
      });
      expect(
        contrast(focusedLabel.color!, focusedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(c.onSurface, focusedFill), greaterThanOrEqualTo(4.5));
      final selection = theme.textSelectionTheme;
      final highlightedFill = Color.alphaBlend(
        selection.selectionColor!,
        focusedFill,
      );
      expect(contrast(c.onSurface, highlightedFill), greaterThanOrEqualTo(4.5));
      expect(
        contrast(selection.cursorColor!, focusedFill),
        greaterThanOrEqualTo(3),
      );
      final hoveredFill = Color.alphaBlend(input.hoverColor!, idleFill);
      expect(contrast(c.outline, hoveredFill), greaterThanOrEqualTo(3));
      expect(
        contrast(c.onSurfaceVariant, focusedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(input.focusedBorder!.borderSide.color, focusedFill),
        greaterThanOrEqualTo(3),
      );
      expect(contrast(c.error, focusedFill), greaterThanOrEqualTo(4.5));
      expect(
        contrast(c.onSurface, theme.cardTheme.color!),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, c.tertiaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      final filled = theme.filledButtonTheme.style!;
      final pressedFill = Color.alphaBlend(
        filled.overlayColor!.resolve({WidgetState.pressed})!,
        filled.backgroundColor!.resolve({})!,
      );
      expect(
        contrast(filled.foregroundColor!.resolve({})!, pressedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, c.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
      expect(
        contrast(c.onInverseSurface, c.inverseSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onTertiaryContainer, c.tertiaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, c.surfaceContainerHighest),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.outline, c.surfaceContainerHighest),
        greaterThanOrEqualTo(3),
      );
      expect(
        contrast(c.onPrimaryContainer, c.primaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, c.primaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, theme.cardTheme.color!),
        greaterThanOrEqualTo(4.5),
      );
      for (final background
          in theme.brightness == Brightness.light
              ? [AppColors.heroGradientStart, AppColors.heroGradientEnd]
              : [AppColors.darkFeatured]) {
        expect(
          contrast(c.onSurfaceVariant, background),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
    expect(
      contrast(AppColors.logoForeground, AppColors.logoBackground),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(AppColors.darkLogoForeground, AppColors.darkLogoBackground),
      greaterThanOrEqualTo(4.5),
    );
  });
}
