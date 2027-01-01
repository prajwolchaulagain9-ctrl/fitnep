import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Adds a small visual response while leaving hit testing and activation to
/// the child Material control.
class MotionPress extends StatefulWidget {
  const MotionPress({required this.child, this.enabled = true, super.key});

  final Widget child;
  final bool enabled;

  @override
  State<MotionPress> createState() => _MotionPressState();
}

class _MotionPressState extends State<MotionPress> {
  int? _pointer;

  void _release(PointerEvent event) {
    if (_pointer == event.pointer) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.press);
    return Listener(
      onPointerDown: (event) {
        if (widget.enabled && _pointer == null && duration != Duration.zero) {
          setState(() => _pointer = event.pointer);
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: widget.enabled && _pointer != null ? .985 : 1),
        duration: duration,
        curve: AppMotion.easeOut,
        child: widget.child,
        builder: (context, scale, child) => Transform.scale(
          scale: duration == Duration.zero ? 1 : scale,
          transformHitTests: false,
          child: child,
        ),
      ),
    );
  }
}
