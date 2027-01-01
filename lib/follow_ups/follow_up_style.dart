import 'package:flutter/material.dart';

import '../shared/widgets/ui/fit_tone.dart';
import '../shared/theme/app_theme.dart';
import '../shared/theme/app_tokens.dart';

/// Keep task accents local so the rest of FitNep retains its brand theme.
class FollowUpStyle {
  FollowUpStyle(this.context) : theme = Theme.of(context);
  final BuildContext context;
  final ThemeData theme;
  Color get violet => theme.colorScheme.secondary;

  /// Icons, text and tints: the shared accent in dark mode, purple in light
  /// mode.
  Color get accent => _dark ? theme.colorScheme.primary : violet;

  /// The fill of the main action.
  Color get _actionFill =>
      _dark ? AppTheme.filledButton(theme.colorScheme) : violet;
  Color get _onAccent =>
      _dark ? theme.colorScheme.onPrimary : theme.colorScheme.onSecondary;
  bool get _dark => theme.brightness == Brightness.dark;
  Color get success => fitToneColors(context, FitTone.success).foreground;
  Color get danger => theme.colorScheme.error;
  Color wash(Color ink, [double amount = .1]) => Color.alphaBlend(
    ink.withValues(alpha: amount),
    theme.colorScheme.surface,
  );
  ButtonStyle action({bool tonal = false}) => FilledButton.styleFrom(
    backgroundColor: tonal ? wash(accent, .14) : _actionFill,
    foregroundColor: tonal ? accent : _onAccent,
    shape: const RoundedRectangleBorder(borderRadius: AppRadius.compactField),
    minimumSize: const Size(0, 52),
  );
  InputDecoration field(String hint) {
    OutlineInputBorder edge(Color color, double width) => AppTheme.fieldBorder(
      color,
      width: width,
      borderRadius: AppRadius.compactField,
    );
    return InputDecoration(
      hintText: hint,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.detailInset,
        vertical: AppSpacing.lg,
      ),
      enabledBorder: edge(theme.colorScheme.outline, 1),
      focusedBorder: edge(theme.colorScheme.primary, 2),
      errorMaxLines: 2,
    );
  }
}
