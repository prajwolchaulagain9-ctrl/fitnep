import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// One point on a [TrendLineChart].
class TrendPoint {
  const TrendPoint(this.label, this.value);

  /// Short x-axis label, e.g. "Jan 7".
  final String label;
  final double value;
}

/// A line chart for trends such as weight history, built with fl_chart.
class TrendLineChart extends StatelessWidget {
  const TrendLineChart({
    required this.points,
    required this.semanticLabel,
    this.height = 160,
    this.unit = '',
    super.key,
  });

  final List<TrendPoint> points;
  final String semanticLabel;
  final double height;
  final String unit;

  static String _format(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final lineColor = dark ? AppColors.darkAccent : AppColors.accent;

    if (points.isEmpty) {
      return Semantics(
        label: semanticLabel,
        excludeSemantics: true,
        child: SizedBox(
          height: height,
          child: Center(
            child: Text('No data yet', style: theme.textTheme.bodySmall),
          ),
        ),
      );
    }

    final spots = points
        .asMap()
        .entries
        .map((e) => FlSpot(e.key.toDouble(), e.value.value))
        .toList();

    return Semantics(
      label:
          '$semanticLabel. ${points.map((p) => '${p.label} ${_format(p.value)}$unit').join(', ')}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: LineChart(
              LineChartData(
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: 1,
                  getDrawingHorizontalLine: (value) => FlLine(
                    color: theme.colorScheme.outlineVariant,
                    strokeWidth: 1,
                  ),
                ),
                titlesData: FlTitlesData(
                  show: true,
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 24,
                      interval: 1,
                      getTitlesWidget: (value, meta) {
                        final index = value.toInt();
                        if (index < 0 || index >= points.length) {
                          return const Text('');
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            points[index].label,
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: points.length == 1
                                ? TextAlign.center
                                : index == 0
                                ? TextAlign.start
                                : index == points.length - 1
                                ? TextAlign.end
                                : TextAlign.center,
                          ),
                        );
                      },
                    ),
                  ),
                  leftTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                ),
                borderData: FlBorderData(show: false),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: false,
                    color: lineColor,
                    barWidth: 3,
                    isStrokeCapRound: true,
                    dotData: FlDotData(
                      show: true,
                      getDotPainter: (spot, percent, bar, index) =>
                          FlDotCirclePainter(
                            radius: 4,
                            color: lineColor,
                            strokeWidth: 0,
                            strokeColor: lineColor,
                          ),
                    ),
                    belowBarData: BarAreaData(
                      show: true,
                      color: lineColor.withValues(alpha: 0.22),
                    ),
                  ),
                ],
                lineTouchData: LineTouchData(enabled: false),
                minX: 0,
                maxX: (points.length - 1).toDouble(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
