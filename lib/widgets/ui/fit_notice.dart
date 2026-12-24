import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// A tinted message inside a page or card: what happened, or what the user
/// should know before going on, with an optional [title] and [action].
///
/// The tone decides the colours and the default icon, and the text always
/// says what the colour means. A failed page uses `FitErrorState`; a failed
/// part of a page uses `FitInlineError`.
class FitNotice extends StatelessWidget {
  const FitNotice({
    this.title,
    this.message,
    this.child,
    this.icon,
    this.tone = FitTone.info,
    this.action,
    this.liveRegion = false,
    super.key,
  }) : assert(title != null || message != null || child != null);

  final String? title;
  final String? message;

  /// Content below the message, for a notice with a list or several lines.
  /// Its text uses the notice colours by default.
  final Widget? child;

  /// Replaces the tone's default icon.
  final IconData? icon;
  final FitTone tone;

  /// Usually one `TextButton` or `OutlinedButton`.
  final Widget? action;

  /// True when the notice appears after an action, so screen readers
  /// announce it.
  final bool liveRegion;

  IconData get _toneIcon => switch (tone) {
    FitTone.success => Icons.check_circle_outline_rounded,
    FitTone.warning => Icons.warning_amber_rounded,
    FitTone.danger => Icons.error_outline_rounded,
    FitTone.brand ||
    FitTone.info ||
    FitTone.review ||
    FitTone.neutral => Icons.info_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = fitToneColors(context, tone);
    return Semantics(
      container: true,
      liveRegion: liveRegion,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: AppRadius.medium,
        ),
        child: Padding(
          padding: AppLayout.panelPadding,
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.foreground,
              height: 1.4,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.md,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    icon ?? _toneIcon,
                    size: AppSizes.icon,
                    color: colors.foreground,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppSpacing.xxs,
                    children: [
                      if (title case final title?)
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colors.foreground,
                          ),
                        ),
                      if (message case final message?) Text(message),
                      ?child,
                      ?action,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of error text under a form or next to the control that failed,
/// announced by screen readers. Pass a message that is safe to show (see
/// `friendlyErrorMessage`).
class FitErrorText extends StatelessWidget {
  const FitErrorText(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.error),
    ),
  );
}
