import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_notice.dart';
import 'fit_states.dart';

/// The end of a list that loads page by page: a button for the next page, a
/// loading indicator while it loads, and why the last attempt failed.
class FitLoadMore extends StatelessWidget {
  const FitLoadMore({
    required this.onPressed,
    this.label = 'Load more',
    this.loading = false,
    this.loadingLabel,
    this.error,
    super.key,
  });

  /// Null while the next page cannot be asked for.
  final VoidCallback? onPressed;
  final String label;
  final bool loading;
  final String? loadingLabel;

  /// Why the next page failed, safe to show (see `friendlyErrorMessage`).
  final String? error;

  @override
  Widget build(BuildContext context) => loading
      ? FitLoadingState(label: loadingLabel)
      : Column(
          spacing: AppSpacing.sm,
          children: [
            if (error case final error?) FitErrorText(error),
            OutlinedButton(onPressed: onPressed, child: Text(label)),
          ],
        );
}
