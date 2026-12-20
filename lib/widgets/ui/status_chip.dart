import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// A compact pill that labels a status such as "Healthy range" or "Pending".
class StatusChip extends StatelessWidget {
  const StatusChip({
    required this.label,
    this.tone = FitTone.brand,
    this.icon,
    super.key,
  });

  final String label;
  final FitTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = fitToneColors(context, tone);
    final text = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: colors.foreground, fontWeight: FontWeight.w600);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.background,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xxs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: colors.foreground),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                style: text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
