import 'package:flutter/material.dart';

import 'ui/fitnep_ui.dart';

/// The older loading API, kept for its call sites. It draws the shared
/// [FitLoadingState], which also announces the message to screen readers.
class LoadingMessage extends StatelessWidget {
  const LoadingMessage({super.key, required this.message, this.style});

  final String message;

  /// No longer used; the shared loading state picks its own text style.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FitLoadingState(label: message);
}
