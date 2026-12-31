import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../shared/widgets/fitnep_wordmark.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/widgets/himalayan_artwork.dart';
import '../../shared/widgets/motion_entrance.dart';
import '../../shared/widgets/top_back_button.dart';
import '../../shared/widgets/theme_mode_button.dart';

class AuthHero extends StatelessWidget {
  const AuthHero({
    this.compact = false,
    this.showBackButton = true,
    this.enter = false,
    this.transition = kAlwaysCompleteAnimation,
    super.key,
  });

  final bool compact;
  final bool showBackButton;
  final bool enter;
  final Animation<double> transition;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
          child: enter
              ? const MotionEntrance(
                  duration: AppMotion.entrance,
                  offset: Offset.zero,
                  startOpacity: 0,
                  child: HimalayanArtwork(),
                )
              : const HimalayanArtwork(),
          builder: (context, artwork) {
            final progress = compact ? transition.value : 0.0;
            final height = lerpDouble(fullHeight, compactHeight, progress)!;
            final logo = FitNepWordmark.transparent(
              width: lerpDouble(
                width * .38,
                (width * .27).clamp(80.0, 100.0),
                progress,
              )!,
            );
            return SizedBox(
              width: width,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: compact
                        // Reveal less of the same fixed artwork as the header gets shorter.
                        ? ClipRect(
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
                        : artwork!,
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: height),
                    child: Align(
                      alignment: const Alignment(0, .32),
                      heightFactor: 1,
                      child: enter
                          ? MotionEntrance(
                              duration: AppMotion.standard,
                              delay: AppMotion.stagger,
                              offset: Offset.zero,
                              startScale: .96,
                              child: logo,
                            )
                          : logo,
                    ),
                  ),
                  PositionedDirectional(
                    top: AppSpacing.xxs,
                    start: AppSpacing.md,
                    end: AppSpacing.md,
                    child: IconButtonTheme(
                      data: IconButtonThemeData(
                        style: theme.iconButtonTheme.style?.copyWith(
                          foregroundColor: WidgetStatePropertyAll(
                            colors.primary,
                          ),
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
