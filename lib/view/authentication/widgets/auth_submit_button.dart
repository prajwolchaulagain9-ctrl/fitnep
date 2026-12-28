import 'package:flutter/material.dart';

import '../../shared/motion_entrance.dart';
import '../../shared/motion_press.dart';
import '../../theme/app_tokens.dart';

class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    required this.label,
    required this.onPressed,
    required this.loadingLabel,
    this.loading = false,
    super.key,
  });

  final String label;
  final String loadingLabel;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => MotionPress(
    enabled: onPressed != null,
    child: FilledButton(
      onPressed: onPressed,
      child: AuthButtonLabel(
        current: loading ? loadingLabel : label,
        alternate: loading ? label : loadingLabel,
      ),
    ),
  );
}

class AuthButtonLabel extends StatelessWidget {
  const AuthButtonLabel({
    required this.current,
    required this.alternate,
    super.key,
  });

  final String current;
  final String alternate;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      // Reserve the same room for either label, including at large text scales.
      ExcludeSemantics(
        child: Opacity(
          opacity: 0,
          child: Text.rich(
            TextSpan(text: alternate),
            textAlign: TextAlign.center,
          ),
        ),
      ),
      MotionEntrance(
        key: ValueKey(current),
        duration: AppMotion.fast,
        offset: Offset.zero,
        child: Text(current, textAlign: TextAlign.center),
      ),
    ],
  );
}
