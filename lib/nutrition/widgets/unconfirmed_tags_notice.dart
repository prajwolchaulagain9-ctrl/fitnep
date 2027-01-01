import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// Says that food warnings may be incomplete, because the current catalogue
/// tags of the foods in [names] are not known. Never call these foods safe.
class UnconfirmedTagsNotice extends StatelessWidget {
  const UnconfirmedTagsNotice({
    required this.names,
    required this.loading,
    required this.failed,
    required this.onRetry,
    this.allergiesOnly = false,
    this.retryKey,
    super.key,
  });

  final List<String> names;

  /// The catalogue is still being read.
  final bool loading;

  /// The catalogue could not be read. Otherwise it no longer lists the foods.
  final bool failed;
  final VoidCallback onRetry;

  /// True where only the allergy checks depend on these tags.
  final bool allergiesOnly;
  final Key? retryKey;

  @override
  Widget build(BuildContext context) {
    final one = names.length == 1;
    // At most three names, so the notice stays short for a long plan.
    final listed = names.length <= 3
        ? names.join(', ')
        : '${names.take(3).join(', ')} and ${names.length - 3} more';
    final reason = failed
        ? 'the food catalogue could not be loaded, so '
              '${one ? 'its' : 'their'} current allergens are not known'
        : 'the FitNep catalogue no longer lists '
              '${one ? 'this food' : 'these foods'}, so '
              '${one ? 'its' : 'their'} allergens are not known';
    return FitNotice(
      tone: FitTone.warning,
      message: loading
          ? 'Checking the FitNep catalogue for the current allergens of these '
                'foods…'
          : '${allergiesOnly ? 'Allergy' : 'Allergy and dietary'} warnings '
                'may be incomplete for $listed: $reason. Check '
                '${one ? 'it' : 'them'} against the client’s '
                '${allergiesOnly ? 'allergies' : 'intake'}. The server checks '
                'again when the plan is submitted.',
      action: failed
          ? TextButton(
              key: retryKey,
              onPressed: onRetry,
              child: const Text('Try again'),
            )
          : null,
    );
  }
}
