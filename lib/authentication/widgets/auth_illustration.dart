import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/widgets/motion_entrance.dart';

class AuthIllustration extends StatelessWidget {
  const AuthIllustration({required this.icon, this.scaleIn = false, super.key});

  final IconData icon;
  final bool scaleIn;

  @override
  Widget build(BuildContext context) {
    final color = scaleIn
        ? fitToneColors(context, FitTone.success).foreground
        : Theme.of(context).colorScheme.primary;
    return ExcludeSemantics(
      child: Center(
        child: MotionEntrance(
          key: ValueKey(icon),
          duration: scaleIn ? AppMotion.success : AppMotion.standard,
          offset: Offset.zero,
          startOpacity: .4,
          startScale: .95,
          child: SizedBox.square(
            dimension: 56,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: .07),
                border: Border.all(color: color.withValues(alpha: .15)),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (scaleIn)
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: AppMotion.duration(context, AppMotion.success),
                      curve: AppMotion.easeOut,
                      builder: (context, progress, _) => CustomPaint(
                        painter: _SuccessRing(
                          color,
                          MediaQuery.disableAnimationsOf(context)
                              ? 1
                              : progress,
                        ),
                      ),
                    ),
                  Center(child: Icon(icon, size: 25, color: color)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuccessRing extends CustomPainter {
  const _SuccessRing(this.color, this.progress);

  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 1.25;
    canvas.drawArc(
      (Offset.zero & size).deflate(width / 2),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_SuccessRing oldDelegate) =>
      color != oldDelegate.color || progress != oldDelegate.progress;
}
