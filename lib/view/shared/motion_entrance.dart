import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

class MotionEntrance extends StatelessWidget {
  const MotionEntrance({
    required this.child,
    this.duration = AppMotion.standard,
    this.delay = Duration.zero,
    this.offset = const Offset(0, 8),
    this.startOpacity = .7,
    this.startScale = 1,
    super.key,
  });

  final Widget child;
  final Duration duration;
  final Duration delay;
  final Offset offset;
  final double startOpacity;
  final double startScale;

  @override
  Widget build(BuildContext context) {
    final total = duration + delay;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduced ? 1 : 0, end: 1),
      duration: reduced ? Duration.zero : total,
      curve: Interval(
        delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: AppMotion.easeOut,
      ),
      builder: (context, value, child) {
        final progress = reduced ? 1.0 : value;
        return Opacity(
          opacity: startOpacity + (1 - startOpacity) * progress,
          alwaysIncludeSemantics: true,
          child: Transform.translate(
            offset: offset * (1 - progress),
            child: Transform.scale(
              scale: startScale + (1 - startScale) * progress,
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

class MotionSize extends StatelessWidget {
  const MotionSize({
    required this.child,
    this.duration = AppMotion.fast,
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final Widget child;
  final Duration duration;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: duration,
      alignment: alignment,
      curve: AppMotion.easeInOut,
      child: child,
    );
  }
}
