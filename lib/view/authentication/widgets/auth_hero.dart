import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../constants/app_assets.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

class AuthHero extends StatelessWidget {
  const AuthHero({
    this.compact = false,
    this.showBackButton = true,
    this.transition = kAlwaysCompleteAnimation,
    super.key,
  });

  final bool compact;
  final bool showBackButton;
  final Animation<double> transition;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final mountains = colors.brightness == Brightness.dark
        ? AppAssets.himalayaDark
        : AppAssets.himalayaLight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final fullHeight = width * 1280 / 2048;
        final compactHeight = math.min(
          fullHeight,
          (MediaQuery.sizeOf(context).height * .21).clamp(132.0, 190.0),
        );
        return AnimatedBuilder(
          animation: transition,
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            child: Image.asset(
              mountains,
              key: ValueKey(mountains),
              width: width,
              height: fullHeight,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
          ),
          builder: (context, artwork) {
            final progress = compact ? transition.value : 0.0;
            final height = lerpDouble(fullHeight, compactHeight, progress)!;
            return SizedBox(
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (compact)
                    // Reveal less of the same fixed artwork as the header gets shorter.
                    ClipRect(
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [lerpDouble(.88, .58, progress)!, 1],
                          colors: [colors.onSurface, Colors.transparent],
                        ).createShader(bounds),
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: fullHeight,
                          maxHeight: fullHeight,
                          child: artwork,
                        ),
                      ),
                    )
                  else
                    artwork!,
                  Align(
                    alignment: const Alignment(0, .32),
                    child: Image.asset(
                      AppAssets.transparentWordmark,
                      width: lerpDouble(
                        width * .38,
                        (width * .27).clamp(80.0, 100.0),
                        progress,
                      ),
                      color: colors.primary,
                      colorBlendMode: BlendMode.srcIn,
                      semanticLabel: 'FitNep',
                    ),
                  ),
                  PositionedDirectional(
                    top: AppSpacing.xxs,
                    start: AppSpacing.md,
                    end: AppSpacing.md,
                    child: IconButtonTheme(
                      data: IconButtonThemeData(
                        style: IconButton.styleFrom(
                          foregroundColor: colors.primary,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (showBackButton)
                            const PublicPageBackButton()
                          else
                            const Spacer(),
                          const ThemeModeButton(),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
