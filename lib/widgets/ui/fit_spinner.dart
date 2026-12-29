import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// The small progress circle shown inside a button or a row while it is
/// busy, in the place of its icon:
///
/// ```dart
/// FilledButton.icon(
///   onPressed: _saving ? null : _save,
///   icon: _saving ? const FitSpinner() : const Icon(Icons.check_rounded),
///   label: Text(_saving ? 'Saving…' : 'Save'),
/// )
/// ```
///
/// A page or card that is loading uses `FitLoadingState`.
class FitSpinner extends StatelessWidget {
  const FitSpinner({
    this.size = AppSizes.iconSmall,
    this.semanticsLabel,
    this.color,
    super.key,
  });

  final double size;
  final Color? color;

  /// Read by screen readers when no label next to the spinner says what is
  /// happening.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox.square(
      dimension: size,
      child: MediaQuery.disableAnimationsOf(context)
          ? Icon(
              Icons.more_horiz_rounded,
              size: size,
              color: foreground,
              semanticLabel: semanticsLabel,
            )
          : CircularProgressIndicator(
              color: foreground,
              padding: EdgeInsets.zero,
              strokeWidth: 2,
              strokeCap: StrokeCap.round,
              semanticsLabel: semanticsLabel,
            ),
    );
  }
}
