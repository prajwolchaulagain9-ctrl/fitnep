import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// Each of the four activities' share of the ring, from 0 to 1. Together they
/// are 1, or 0 when there is nothing to show.
typedef ActivityShares = (double, double, double, double);

/// The shares of four counts. All are 0 when every count is 0.
ActivityShares activityShares(int a, int b, int c, int d) {
  final total = a + b + c + d;
  if (total == 0) return (0, 0, 0, 0);
  return (a / total, b / total, c / total, d / total);
}

/// A ring divided between four kinds of activity, with their total in the
/// centre. Without any activity only the neutral track shows. The ring is not a
/// goal or a progress bar, so it never shows a percentage.
class ActivityRing extends StatelessWidget {
  const ActivityRing({
    required this.shares,
    required this.tones,
    required this.value,
    required this.caption,
    required this.semanticLabel,
    super.key,
  });

  /// The diameter at normal text size.
  static const double size = 120;
  static const double strokeWidth = 13;

  /// How much larger the ring may get with large text.
  static const double maxTextGrowth = 1.4;

  final ActivityShares shares;

  /// The colours of [shares], in the same order.
  final List<FitTone> tones;

  /// The total in the centre, above [caption].
  final String value;
  final String caption;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final diameter =
        size *
        MediaQuery.textScalerOf(context).scale(1).clamp(1.0, maxTextGrowth);
    final colors = [for (final tone in tones) fitToneChartColor(context, tone)];
    return Semantics(
      container: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: diameter,
        child: TweenAnimationBuilder<ActivityShares>(
          tween: _SharesTween(end: shares),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppMotion.medium,
          curve: Curves.easeInOut,
          builder: (context, shown, child) => CustomPaint(
            painter: ActivityRingPainter(
              shares: shown,
              colors: colors,
              track: theme.colorScheme.surfaceContainerHighest,
            ),
            child: child,
          ),
          child: Padding(
            padding: const EdgeInsets.all(strokeWidth + AppSpacing.sm),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  Text(caption, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SharesTween extends Tween<ActivityShares> {
  _SharesTween({super.end});

  @override
  ActivityShares lerp(double t) {
    final (from, to) = (begin!, end!);
    return (
      lerpDouble(from.$1, to.$1, t)!,
      lerpDouble(from.$2, to.$2, t)!,
      lerpDouble(from.$3, to.$3, t)!,
      lerpDouble(from.$4, to.$4, t)!,
    );
  }
}

/// Draws the segments clockwise from the top.
class ActivityRingPainter extends CustomPainter {
  const ActivityRingPainter({
    required this.shares,
    required this.colors,
    required this.track,
  });

  /// The space between two segments, as an angle.
  static const double _gap = .07;

  final ActivityShares shares;
  final List<Color> colors;
  final Color track;

  /// The segments to draw: where each starts, its angle, and its colour. The gap
  /// is taken from inside each segment, never more than half of it, so a small
  /// share next to a very large one still shows.
  List<({double start, double sweep, Color color})> get segments {
    final all = [shares.$1, shares.$2, shares.$3, shares.$4];
    final single = all.where((share) => share > 0).length == 1;
    final segments = <({double start, double sweep, Color color})>[];
    var start = -math.pi / 2;
    for (final (index, share) in all.indexed) {
      if (share <= 0) continue;
      final sweep = math.pi * 2 * share;
      final gap = single ? 0.0 : math.min(_gap, sweep / 2);
      segments.add((
        start: start + gap / 2,
        sweep: sweep - gap,
        color: colors[index],
      ));
      start += sweep;
    }
    return segments;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final arc = (Offset.zero & size).deflate(ActivityRing.strokeWidth / 2);
    Paint stroke(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = ActivityRing.strokeWidth;
    final segments = this.segments;
    canvas.drawArc(arc, 0, math.pi * 2, false, stroke(track));
    for (final (:start, :sweep, :color) in segments) {
      canvas.drawArc(arc, start, sweep, false, stroke(color));
    }
  }

  @override
  bool shouldRepaint(ActivityRingPainter old) =>
      old.shares != shares || old.track != track || old.colors != colors;
}
