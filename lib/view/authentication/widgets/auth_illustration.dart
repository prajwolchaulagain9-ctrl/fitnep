import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

class AuthIllustration extends StatelessWidget {
  const AuthIllustration({required this.icon, this.scaleIn = false, super.key});

  final IconData icon;
  final bool scaleIn;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: reduceMotion
              ? Duration.zero
              : scaleIn
              ? const Duration(milliseconds: 480)
              : AppMotion.medium,
          curve: Curves.easeOutCubic,
          builder: (context, progress, child) => Opacity(
            opacity: progress,
            child: Transform.scale(
              scale: scaleIn ? .75 + .25 * progress : 1,
              child: child,
            ),
          ),
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.primary.withValues(alpha: .07),
              border: Border.all(color: colors.primary.withValues(alpha: .15)),
            ),
            child: Icon(icon, size: 25, color: colors.primary),
          ),
        ),
      ),
    );
  }
}
