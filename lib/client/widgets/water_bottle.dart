import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// A bottle that fills to [progress] (0–1) of the daily target. Decorative:
/// the amount beside it says the same in words.
class WaterBottle extends StatelessWidget {
  const WaterBottle({required this.progress, super.key});

  final double progress;

  static const _size = Size(84, 160);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final water = fitToneChartColor(context, FitTone.info);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: progress.clamp(0.0, 1.0)),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.medium * 2,
        curve: Curves.easeOutCubic,
        builder: (context, level, _) => CustomPaint(
          size: _size,
          painter: _BottlePainter(
            level: level,
            water: water,
            glass: colors.surfaceContainerHighest,
            outline: colors.outline,
          ),
        ),
      ),
    );
  }
}

class _BottlePainter extends CustomPainter {
  const _BottlePainter({
    required this.level,
    required this.water,
    required this.glass,
    required this.outline,
  });

  final double level;
  final Color water;
  final Color glass;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final cap = AppRadius.bar.toRRect(
      Rect.fromLTWH(size.width * .32, 1, size.width * .36, size.height * .08),
    );
    final neckTop = cap.bottom + 3;
    final shoulder = size.height * .26;
    final neck = Path()
      ..addRect(
        Rect.fromLTRB(
          size.width * .36,
          neckTop,
          size.width * .64,
          shoulder + size.height * .1,
        ),
      );
    final body = Path()
      ..addRRect(
        AppRadius.hero.toRRect(
          Rect.fromLTRB(1, shoulder, size.width - 1, size.height - 1),
        ),
      );
    final bottle = Path.combine(PathOperation.union, neck, body);

    canvas.drawPath(bottle, Paint()..color = glass);
    if (level > 0) {
      canvas.save();
      canvas.clipPath(bottle);
      final top = size.height - (size.height - neckTop) * level;
      // One gentle wave; flat when the bottle is full.
      final wave = level < 1 ? 3.0 : 0.0;
      canvas.drawPath(
        Path()
          ..moveTo(0, top)
          ..quadraticBezierTo(
            size.width * .25,
            top - wave,
            size.width * .5,
            top,
          )
          ..quadraticBezierTo(size.width * .75, top + wave, size.width, top)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = water,
      );
      canvas.restore();
    }
    canvas
      ..drawPath(bottle, line)
      ..drawRRect(cap, Paint()..color = outline);
  }

  @override
  bool shouldRepaint(_BottlePainter old) =>
      old.level != level ||
      old.water != water ||
      old.glass != glass ||
      old.outline != outline;
}
