import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// One choice out of a few, as pills that wrap onto more lines: the filter
/// above a list, a chart period or the parts of a card.
///
/// [label] says what is chosen and is read by screen readers. A question
/// with several answers uses `FilterChip`s, and a long list a dropdown.
class FitChoiceChips<T> extends StatelessWidget {
  const FitChoiceChips({
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
    this.onCleared,
    this.label,
    this.keyOf,
    super.key,
  });

  final List<T> options;
  final T selected;
  final String Function(T option) labelOf;

  /// Null while nothing can be chosen, for example during a save.
  final ValueChanged<T>? onSelected;

  /// Called when the chosen option is tapped again, for an optional answer.
  /// Without it a second tap chooses the option again.
  final VoidCallback? onCleared;
  final String? label;
  final Key Function(T option)? keyOf;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    child: Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final option in options)
          ChoiceChip(
            key: keyOf?.call(option),
            label: Text(labelOf(option)),
            selected: option == selected,
            // The fill, the border and the semantics show the choice; a tick
            // would move the other pills.
            showCheckmark: false,
            onSelected: onSelected == null
                ? null
                : (chosen) => chosen || onCleared == null
                      ? onSelected!(option)
                      : onCleared!(),
          ),
      ],
    ),
  );
}
