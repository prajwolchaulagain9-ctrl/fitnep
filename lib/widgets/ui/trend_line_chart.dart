import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../view/theme/app_theme.dart';

/// One point on a [TrendLineChart].
class TrendPoint {
  const TrendPoint(this.label, this.value, {this.date});

  /// Short label, e.g. "Jan 7": the x-axis label without [date], and the
  /// name of the point when it is read out or selected.
  final String label;
  final double value;

  /// The calendar date of the point. Only its year, month and day are used,
  /// so pass the date as it should be shown (for example a Nepal date). When
  /// every point has a date, points are placed by date instead of evenly.
  final DateTime? date;
}

/// A line chart for trends such as weight history, built with fl_chart.
///
/// Without dates, the options below off, it draws evenly spaced points with
/// a label under each, as it always has.
class TrendLineChart extends StatefulWidget {
  const TrendLineChart({
    required this.points,
    required this.semanticLabel,
    this.height = 160,
    this.unit = '',
    this.showValueAxis = false,
    this.interactive = false,
    super.key,
  });

  final List<TrendPoint> points;
  final String semanticLabel;
  final double height;
  final String unit;

  /// Shows a few rounded values on the left and scales the chart to them.
  final bool showValueAxis;

  /// Lets the reader tap a point to show its label and value under the chart.
  final bool interactive;

  /// The text under an interactive chart before a point is chosen.
  static const selectionHint = 'Tap a point to see its date and value.';

  static String formatValue(double value) {
    final rounded = (value * 100).roundToDouble() / 100;
    if (rounded == rounded.roundToDouble()) return rounded.toStringAsFixed(0);
    final oneDecimal = rounded.toStringAsFixed(1);
    return double.parse(oneDecimal) == rounded
        ? oneDecimal
        : rounded.toStringAsFixed(2);
  }

  /// At most four rounded steps covering [values]: (minimum, maximum, step).
  /// A flat or single value gets one step on each side.
  static ({double min, double max, double step}) valueScale(
    Iterable<double> values,
  ) {
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final step = _niceStep(high == low ? 1 : (high - low) / 3);
    // Whole steps, kept free of float noise such as 70.60000000000001.
    var lowSteps = (low / step + 1e-9).floor();
    var highSteps = (high / step - 1e-9).ceil();
    if (highSteps == lowSteps) {
      lowSteps -= 1;
      highSteps += 1;
    }
    double clean(num value) => double.parse(value.toStringAsFixed(6));
    return (
      min: clean(lowSteps * step),
      max: clean(highSteps * step),
      step: step,
    );
  }

  static double _niceStep(double raw) {
    final magnitude = math
        .pow(10, (math.log(raw) / math.ln10).floor())
        .toDouble();
    for (final factor in const [1, 2, 2.5, 5, 10]) {
      if (factor * magnitude >= raw) return factor * magnitude;
    }
    return 10 * magnitude;
  }

  @override
  State<TrendLineChart> createState() => _TrendLineChartState();
}

/// Day steps for the date axis, from daily to every few years.
const _dayAxisSteps = [1, 2, 3, 7, 14, 30, 61, 91, 182, 365, 730, 1825];

class _TrendLineChartState extends State<TrendLineChart> {
  /// Index of the chosen point in [_ordered], if any.
  int? _selected;

  @override
  void didUpdateWidget(TrendLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.points, widget.points) ||
        oldWidget.interactive != widget.interactive) {
      _selected = null;
    }
  }

  bool get _byDate =>
      widget.points.isNotEmpty &&
      widget.points.every((point) => point.date != null);

  /// The points as drawn: by date when placed by date, otherwise as given.
  List<TrendPoint> get _ordered {
    if (!_byDate) return widget.points;
    final indexed = widget.points.indexed.toList()
      ..sort((first, second) {
        final byDate = _day(first.$2.date!).compareTo(_day(second.$2.date!));
        return byDate != 0 ? byDate : first.$1.compareTo(second.$1);
      });
    return [for (final (_, point) in indexed) point];
  }

  static DateTime _day(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  String _valueText(double value) =>
      '${TrendLineChart.formatValue(value)}${widget.unit}';

  String _semantics(List<TrendPoint> points) {
    final list = points
        .map(
          (p) =>
              '${p.label} ${TrendLineChart.formatValue(p.value)}'
              '${widget.unit}',
        )
        .join(', ');
    if (!_byDate) return '${widget.semanticLabel}. $list';
    final values = points.map((point) => point.value);
    final summary = points.length == 1
        ? '1 entry'
        : '${points.length} entries from ${points.first.label} to '
              '${points.last.label}, lowest '
              '${_valueText(values.reduce(math.min))}, highest '
              '${_valueText(values.reduce(math.max))}';
    return '${widget.semanticLabel}. $summary. $list';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final lineColor = dark ? AppColors.darkAccent : AppColors.accent;
    final points = _ordered;

    if (points.isEmpty) {
      return Semantics(
        label: widget.semanticLabel,
        excludeSemantics: true,
        child: SizedBox(
          height: widget.height,
          child: Center(
            child: Text('No data yet', style: theme.textTheme.bodySmall),
          ),
        ),
      );
    }

    final byDate = _byDate;
    final firstDay = byDate ? _day(points.first.date!) : null;
    final xs = [
      for (final (index, point) in points.indexed)
        byDate
            ? _day(point.date!).difference(firstDay!).inDays.toDouble()
            : index.toDouble(),
    ];
    final spots = [
      for (final (index, point) in points.indexed)
        FlSpot(xs[index], point.value),
    ];
    // One dated point sits in the middle of a three-day axis.
    final minX = byDate && xs.last == 0 ? -1.0 : 0.0;
    final maxX = byDate
        ? (xs.last == 0 ? 1.0 : xs.last)
        : (points.length - 1).toDouble();
    final scale = widget.showValueAxis
        ? TrendLineChart.valueScale(points.map((point) => point.value))
        : null;

    final labelStyle = theme.textTheme.bodySmall;
    final textScaler = MediaQuery.textScalerOf(context);
    Size measure(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: Directionality.of(context),
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    final valueLabels = scale == null
        ? const <String>[]
        : [
            for (
              var value = scale.min;
              value <= scale.max + scale.step / 2;
              value += scale.step
            )
              TrendLineChart.formatValue(value),
          ];
    final valueAxisWidth = valueLabels.isEmpty
        ? 0.0
        : valueLabels.map((label) => measure(label).width).reduce(math.max) + 8;
    final bottomHeight = math.max(24.0, measure('Dec 28').height + 8);

    final chart = LayoutBuilder(
      builder: (context, constraints) {
        final plotWidth = math.max(0.0, constraints.maxWidth - valueAxisWidth);
        final dateFormat =
            byDate &&
                maxX - minX > 180 &&
                points.first.date!.year != points.last.date!.year
            ? DateFormat.yMMM()
            : DateFormat.MMMd();
        String dateLabel(double x) =>
            dateFormat.format(firstDay!.add(Duration(days: x.round())));
        // Space each date label with room to spare, so none overlap.
        final labelWidth = byDate ? measure(dateLabel(maxX)).width + 16 : 0.0;
        final maxDateLabels = byDate
            // With room for only one label, only the latest date is shown.
            ? (plotWidth / math.max(labelWidth, 1)).floor().clamp(1, 6)
            : 0;
        final dayStep = byDate
            ? _dayAxisSteps.firstWhere(
                (step) =>
                    maxDateLabels > 1 &&
                    step * (maxDateLabels - 1) >= maxX - minX,
                orElse: () => _dayAxisSteps.last,
              )
            : 1;

        Widget bottomTitle(double value, TitleMeta meta) {
          String? text;
          if (byDate) {
            final single = xs.last == 0;
            final isEnd = value == meta.min || value == meta.max;
            final tooCloseToEnd =
                !isEnd &&
                (meta.max - value < dayStep * 0.6 ||
                    value - meta.min < dayStep * 0.6);
            final shown = single
                ? value == 0
                : maxDateLabels == 1
                ? value == meta.max
                : !tooCloseToEnd;
            if (shown) text = dateLabel(value);
          } else {
            final index = value.toInt();
            if (index >= 0 && index < points.length) {
              text = points[index].label;
            }
          }
          if (text == null) return const SizedBox.shrink();
          final label = Text(
            text,
            style: labelStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: points.length == 1
                ? TextAlign.center
                : value == meta.min
                ? TextAlign.start
                : value == meta.max
                ? TextAlign.end
                : TextAlign.center,
          );
          if (!byDate) {
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: label,
            );
          }
          return SideTitleWidget(
            axisSide: meta.axisSide,
            space: 6,
            fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
            child: label,
          );
        }

        Widget leftTitle(double value, TitleMeta meta) {
          // Only the rounded steps, never fl_chart's own end values.
          final steps = (value - scale!.min) / scale.step;
          if ((steps - steps.round()).abs() > 1e-6) {
            return const SizedBox.shrink();
          }
          return SideTitleWidget(
            axisSide: meta.axisSide,
            space: 6,
            child: Text(
              TrendLineChart.formatValue(value),
              style: labelStyle,
              maxLines: 1,
            ),
          );
        }

        final selected = _selected;
        return LineChart(
          LineChartData(
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: scale?.step ?? 1,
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
                  reservedSize: byDate ? bottomHeight : 24,
                  interval: dayStep.toDouble(),
                  getTitlesWidget: bottomTitle,
                ),
              ),
              leftTitles: AxisTitles(
                sideTitles: scale == null
                    ? const SideTitles(showTitles: false)
                    : SideTitles(
                        showTitles: true,
                        reservedSize: valueAxisWidth,
                        interval: scale.step,
                        getTitlesWidget: leftTitle,
                      ),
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
                      index == selected
                      // The chosen point is larger and ringed, not only coloured.
                      ? FlDotCirclePainter(
                          radius: 7,
                          color: lineColor,
                          strokeWidth: 3,
                          strokeColor: theme.colorScheme.onSurface,
                        )
                      : FlDotCirclePainter(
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
            lineTouchData: widget.interactive
                ? LineTouchData(
                    handleBuiltInTouches: false,
                    touchSpotThreshold: 24,
                    touchCallback: (event, response) {
                      final spot = response?.lineBarSpots?.firstOrNull;
                      if (spot == null ||
                          event is! FlTapUpEvent &&
                              event is! FlPanUpdateEvent &&
                              event is! FlLongPressMoveUpdate) {
                        return;
                      }
                      if (spot.spotIndex != _selected) {
                        setState(() => _selected = spot.spotIndex);
                      }
                    },
                  )
                : LineTouchData(enabled: false),
            minX: minX,
            maxX: maxX,
            minY: scale?.min,
            maxY: scale?.max,
          ),
        );
      },
    );

    final selected = _selected;
    final selection = selected != null && selected < points.length
        ? '${points[selected].label}: ${_valueText(points[selected].value)}'
        : TrendLineChart.selectionHint;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: _semantics(points),
          excludeSemantics: true,
          child: SizedBox(height: widget.height, child: chart),
        ),
        if (widget.interactive) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              selection,
              key: const Key('trend_line_chart_selection'),
              style: selected == null
                  ? labelStyle?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    )
                  : theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
        ],
      ],
    );
  }
}
