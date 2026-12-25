import 'package:flutter/material.dart';

import '../../widgets/ui/fitnep_ui.dart';

/// The chosen day between a previous and a next button, above content that
/// is shown one day at a time. With [onPick] the day itself opens a date
/// picker. Content shown by week passes its own tooltips.
class DayStepper extends StatelessWidget {
  const DayStepper({
    required this.label,
    required this.onPrevious,
    required this.onNext,
    this.caption,
    this.onPick,
    this.previousKey,
    this.nextKey,
    this.dayKey,
    this.previousTooltip = 'Previous day',
    this.nextTooltip = 'Next day',
    super.key,
  });

  final String label;

  /// A short line under the day, such as "Today" or "Plan Day 3".
  final String? caption;

  /// Null when there is no earlier day to show.
  final VoidCallback? onPrevious;

  /// Null when there is no later day to show.
  final VoidCallback? onNext;
  final VoidCallback? onPick;
  final Key? previousKey;
  final Key? nextKey;
  final Key? dayKey;
  final String previousTooltip;
  final String nextTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: AppSpacing.xs,
          children: [
            if (onPick != null)
              const Icon(
                Icons.calendar_today_outlined,
                size: AppSizes.iconSmall,
              ),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge,
              ),
            ),
          ],
        ),
        if (caption case final caption?)
          Text(
            caption,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
      ],
    );
    return Row(
      children: [
        IconButton(
          key: previousKey,
          tooltip: previousTooltip,
          onPressed: onPrevious,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: onPick == null
                ? day
                : InkWell(
                    key: dayKey,
                    borderRadius: AppRadius.medium,
                    onTap: onPick,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: day,
                    ),
                  ),
          ),
        ),
        IconButton(
          key: nextKey,
          tooltip: nextTooltip,
          onPressed: onNext,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}
