import 'package:flutter/material.dart';

import 'theme/app_theme.dart';
import 'theme/app_tokens.dart';

/// Keep task accents local so the rest of FitNep retains its brand theme.
class FollowUpStyle {
  FollowUpStyle(BuildContext context) : theme = Theme.of(context);
  final ThemeData theme;
  Color get violet => theme.colorScheme.secondary;
  ({Color teal, Color amber, Color coral}) get _statuses =>
      AppTheme.followUpStatusColors(theme.brightness);
  Color get teal => _statuses.teal;
  Color get amber => _statuses.amber;
  Color get coral => _statuses.coral;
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
      filled: true,
      fillColor: wash(violet, .045),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.detailInset,
        vertical: AppSpacing.lg,
      ),
      enabledBorder: edge(wash(violet, .32), 1),
      focusedBorder: edge(violet, 2),
      errorMaxLines: 2,
    );
  }
}
