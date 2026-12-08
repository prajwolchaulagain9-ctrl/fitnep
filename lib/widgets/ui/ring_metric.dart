import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';

/// A circular progress ring with a value in its centre, e.g. a BMI or a daily
/// goal. [progress] is clamped to 0–1.
class RingMetric extends StatelessWidget {
  const RingMetric({
    required this.progress,
    required this.semanticLabel,
    this.center,
    this.size = 88,
    this.strokeWidth = 10,
    this.color,
    super.key,
  });

  final double progress;
  final String semanticLabel;
  final Widget? center;
  final double size;
  final double strokeWidth;

  /// Defaults to the bright FitNEP accent for the current brightness.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _RingPainter(
            progress: progress.isFinite ? progress.clamp(0.0, 1.0) : 0,
            color: color ?? (dark ? AppColors.darkAccent : AppColors.accent),
            track: theme.colorScheme.surfaceContainerHighest,
            strokeWidth: strokeWidth,
          ),
          child: center == null ? null : Center(child: center),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final Color track;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final arc = rect.deflate(strokeWidth / 2);
    Paint stroke(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arc, 0, math.pi * 2, false, stroke(track));
    if (progress > 0) {
      canvas.drawArc(
        arc,
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        stroke(color),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.track != track ||
      old.strokeWidth != strokeWidth;
}
