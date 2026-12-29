import 'package:flutter/material.dart';

import '../view/theme/app_theme.dart';
import '../view/theme/app_tokens.dart';

/// Keeps Material's border, label and error animations, and eases the fill
/// between the focus states of the current app palette.
class PreLoginFieldSurface extends StatefulWidget {
  const PreLoginFieldSurface({required this.child, super.key});

  final Widget child;

  @override
  State<PreLoginFieldSurface> createState() => _PreLoginFieldSurfaceState();
}

class _PreLoginFieldSurfaceState extends State<PreLoginFieldSurface> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).extension<PreLoginPalette>();
    if (palette == null) return widget.child;
    final decorationTheme = InputDecorationTheme.of(context);
    final duration = AppMotion.duration(context, AppMotion.fast);
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _focused ? 1 : 0),
        duration: duration,
        curve: AppMotion.easeOut,
        child: widget.child,
        builder: (context, progress, child) => InputDecorationTheme(
          data: decorationTheme.copyWith(
            errorMaxLines: 4,
            fillColor: Color.lerp(
              palette.field,
              palette.focusedField,
              progress,
            ),
          ),
          child: child!,
        ),
      ),
    );
  }
}
