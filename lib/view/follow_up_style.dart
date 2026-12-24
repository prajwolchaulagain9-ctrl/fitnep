import 'package:flutter/material.dart';

import '../widgets/ui/fit_tone.dart';
import 'theme/app_theme.dart';
import 'theme/app_tokens.dart';

/// Keep task accents local so the rest of FitNep retains its brand theme.
class FollowUpStyle {
  FollowUpStyle(this.context) : theme = Theme.of(context);
  final BuildContext context;
  final ThemeData theme;
  Color get violet => theme.colorScheme.secondary;
  Color get success => fitToneColors(context, FitTone.success).foreground;
  Color get danger => theme.colorScheme.error;
  Color wash(Color ink, [double amount = .1]) => Color.alphaBlend(
    ink.withValues(alpha: amount),
    theme.colorScheme.surface,
  );
  ButtonStyle action({bool tonal = false}) => FilledButton.styleFrom(
    backgroundColor: tonal ? wash(violet, .14) : violet,
    foregroundColor: tonal ? violet : theme.colorScheme.onSecondary,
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
