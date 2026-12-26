import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/client/water_intake.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// Water per day for the last seven days: one bar a day with its amount above
/// it, and a line at that day's target. Screen readers get every day in words.
class WaterWeekChart extends StatelessWidget {
  const WaterWeekChart({required this.week, super.key});

  final List<WaterIntakeWeekDay> week;

  static const double _height = 112;
  static const double _barWidth = 20;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final highest = week.fold(
      1,
      (highest, day) =>
          math.max(highest, math.max(day.totalMl, day.targetMl ?? 0)),
    );
    final bar = fitToneChartColor(context, FitTone.info);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final day in week)
              Expanded(
                child: Semantics(
                  container: true,
                  label: _spoken(day),
                  excludeSemantics: true,
                  child: Tooltip(
                    message: _spoken(day),
                    child: Column(
                      spacing: AppSpacing.xxs,
                      children: [
                        _Label(
                          child: Text(
                            day.totalMl == 0 ? '–' : _litres(day.totalMl),
                            style: muted,
                          ),
                        ),
                        SizedBox(
                          height: _height,
                          child: Stack(
                            alignment: Alignment.bottomCenter,
                            children: [
                              if (day.totalMl > 0)
                                Container(
                                  width: _barWidth,
                                  height: math.max(
                                    AppSpacing.hairline,
                                    _height * day.totalMl / highest,
                                  ),
                                  decoration: BoxDecoration(
                                    color: bar,
                                    borderRadius: BorderRadius.vertical(
                                      top: AppRadius.bar.topLeft,
                                    ),
                                  ),
                                ),
                              if (day.targetMl case final target?)
                                Positioned(
                                  left: AppSpacing.hairline,
                                  right: AppSpacing.hairline,
                                  bottom: math.min(
                                    _height * target / highest,
                                    _height - AppSpacing.hairline,
                                  ),
                                  child: ColoredBox(
                                    color: theme.colorScheme.onSurface,
                                    child: const SizedBox(
                                      height: AppSpacing.hairline,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        _Label(
                          child: Text(
                            day == week.last
                                ? 'Today'
                                : DateFormat.E().format(day.day),
                            style: day == week.last
                                ? theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  )
                                : muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        Text('Litres per day. The line is that day’s target.', style: muted),
      ],
    );
  }

  static String _litres(int ml) => NumberFormat('0.##').format(ml / 1000);

  static String _spoken(WaterIntakeWeekDay day) {
    final target = day.targetMl;
    return '${formatDate(day.day)}: ${formatWater(day.totalMl)}'
        '${target == null ? '' : ' of ${formatWater(target)}'}';
  }
}

/// One line over or under a bar. Every label is equally tall, so the bars
/// share one baseline; long ones shrink instead of overlapping.
class _Label extends StatelessWidget {
  const _Label({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.textScalerOf(context).scale(AppSpacing.lg),
    child: FittedBox(fit: BoxFit.scaleDown, child: child),
  );
}
