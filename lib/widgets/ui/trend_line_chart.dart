import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// One point on a [TrendLineChart].
class TrendPoint {
  const TrendPoint(this.label, this.value);

  /// Short x-axis label, e.g. "Jan 7".
  final String label;
  final double value;
}

/// A lightweight line chart for trends such as weight history, drawn without
/// a charting dependency. Screen readers get [semanticLabel] plus every value.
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final values = [
      for (final point in points) '${point.label} ${_format(point.value)}$unit',
    ].join(', ');
    final labels = points.length <= 1
        ? points
        : [
            points.first,
            if (points.length > 2) points[points.length ~/ 2],
            points.last,
          ];
    return Semantics(
      label: values.isEmpty ? semanticLabel : '$semanticLabel. $values',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: points.isEmpty
                ? Center(
                    child: Text(
                      'No data yet',
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                : CustomPaint(
                    painter: _TrendPainter(
                      values: [for (final point in points) point.value],
                      line: dark ? AppColors.darkAccent : AppColors.accent,
                      grid: theme.colorScheme.outlineVariant,
                    ),
                  ),
          ),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 6),
            // Each label shares the width equally so large text sizes
            // truncate instead of overflowing.
            Row(
              children: [
                for (final (index, point) in labels.indexed)
                  Expanded(
                    child: Text(
                      point.label,
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: labels.length == 1
                          ? TextAlign.center
                          : index == 0
                          ? TextAlign.start
                          : index == labels.length - 1
                          ? TextAlign.end
                          : TextAlign.center,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _format(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.values,
    required this.line,
    required this.grid,
  });

  final List<double> values;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var row = 0; row <= 3; row++) {
      final y = size.height * row / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    var low = values.reduce((a, b) => a < b ? a : b);
    var high = values.reduce((a, b) => a > b ? a : b);
    if (high - low < 1e-9) {
      low -= 1;
      high += 1;
    }
    final padding = (high - low) * 0.15;
    low -= padding;
    high += padding;
    const inset = 6.0;
    Offset at(int index) => Offset(
      values.length == 1
          ? size.width / 2
          : inset + (size.width - inset * 2) * index / (values.length - 1),
      size.height - (values[index] - low) / (high - low) * size.height,
    );

    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var index = 1; index < values.length; index++) {
      path.lineTo(at(index).dx, at(index).dy);
    }
    final fill = Path.from(path)
      ..lineTo(at(values.length - 1).dx, size.height)
      ..lineTo(at(0).dx, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [line.withValues(alpha: .22), line.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final dot = Paint()..color = line;
    for (var index = 0; index < values.length; index++) {
      canvas.drawCircle(at(index), 4, dot);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.line != line || old.grid != grid || !_same(old.values, values);

  static bool _same(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}
