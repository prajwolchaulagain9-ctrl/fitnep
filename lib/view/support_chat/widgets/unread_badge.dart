import 'package:flutter/material.dart';

import '../../../widgets/ui/fit_tone.dart';

/// A small circular badge showing an unread message count.
/// Shown only when [count] is greater than zero.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({required this.count, super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final colors = fitToneColors(context, FitTone.danger);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.background,
        shape: const CircleBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Text(
          count > 99 ? '99+' : count.toString(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.foreground,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
