import 'package:flutter/material.dart';

import '../constants/app_assets.dart';
import '../constants/app_constants.dart';
import '../view/theme/app_theme.dart';
import '../view/theme/app_tokens.dart';

enum _WordmarkVariant { badge, transparent, symbol }

// Keep the original mark while adapting its colors and tagline to the app.
class FitNepWordmark extends StatelessWidget {
  const FitNepWordmark({super.key, this.width = 140, this.animate = false})
    : _variant = _WordmarkVariant.badge;

  const FitNepWordmark.transparent({super.key, required this.width})
    : animate = false,
      _variant = _WordmarkVariant.transparent;

  const FitNepWordmark.symbol({super.key, required this.width})
    : animate = false,
      _variant = _WordmarkVariant.symbol;

  static const assetPath = AppAssets.wordmark;
  static const tagline = 'Your Health Partner';
  final double width;
  final bool animate;
  final _WordmarkVariant _variant;

  @override
  Widget build(BuildContext context) {
    if (_variant != _WordmarkVariant.badge) {
      return _buildTransparent(context);
    }

    final height = width * 615 / 641;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark
        ? AppColors.darkLogoBackground
        : AppColors.logoBackground;
    final ink = dark ? AppColors.darkLogoForeground : AppColors.logoForeground;
    final lettering = _lettering(ink);
    final tint = ColorFilter.matrix([
      ..._tintChannel(background.r, ink.r),
      ..._tintChannel(background.g, ink.g),
      ..._tintChannel(background.b, ink.b),
      0,
      0,
      0,
      1,
      0,
    ]);
    final mark = Semantics(
      label: AppConstants.appName,
      image: true,
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(width * .27),
          child: SizedBox(
            width: width,
            height: height,
            child: ColoredBox(
              color: background,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    // Keep the symbol from the source artwork above its old lettering.
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                        Colors.transparent,
                      ],
                      stops: [0, .62, .65, 1],
                    ).createShader(bounds),
                    child: ColorFiltered(
                      colorFilter: tint,
                      child: Image.asset(
                        assetPath,
                        width: width,
                        height: height,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: width * .105,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          AppConstants.appName,
                          textScaler: TextScaler.noScaling,
                          maxLines: 1,
                          style: lettering.copyWith(
                            fontSize: width * .155,
                            fontWeight: FontWeight.w800,
                            height: 1,
                          ),
                        ),
                        SizedBox(height: width * .015),
                        Text(
                          tagline,
                          textScaler: TextScaler.noScaling,
                          maxLines: 1,
                          style: lettering.copyWith(
                            fontSize: width * .074,
                            fontWeight: FontWeight.w600,
                            letterSpacing: width * .001,
                            height: 1.12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!animate || MediaQuery.disableAnimationsOf(context)) return mark;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.medium,
      curve: Curves.easeOutCubic,
      child: mark,
      builder: (context, progress, child) => Opacity(
        opacity: .72 + .28 * progress,
        child: Transform.scale(scale: .94 + .06 * progress, child: child),
      ),
    );
  }

  Widget _buildTransparent(BuildContext context) {
    final ink = Theme.of(context).colorScheme.primary;
    final symbol = ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        // The transparent source contains legacy lettering below the symbol.
        heightFactor: .62,
        widthFactor: .55,
        child: Image.asset(
          AppAssets.transparentWordmark,
          width: width,
          color: ink,
          colorBlendMode: BlendMode.srcIn,
          excludeFromSemantics: true,
        ),
      ),
    );
    if (_variant == _WordmarkVariant.symbol) return symbol;

    final lettering = _lettering(ink);
    return Semantics(
      label: '${AppConstants.appName}, $tagline',
      image: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: width),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            symbol,
            SizedBox(height: width * .035),
            Text(
              AppConstants.appName,
              textAlign: TextAlign.center,
              style: lettering.copyWith(
                fontSize: width * .18,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
            SizedBox(height: width * .015),
            Text(
              tagline,
              textAlign: TextAlign.center,
              style: lettering.copyWith(
                fontSize: width * .10,
                fontWeight: FontWeight.w600,
                letterSpacing: width * .002,
                height: 1.12,
              ),
            ),
            SizedBox(height: width * .02),
          ],
        ),
      ),
    );
  }

  static TextStyle _lettering(Color ink) => TextStyle(
    inherit: false,
    color: ink,
    fontFamily: 'Inter',
    decoration: TextDecoration.none,
  );

  static List<double> _tintChannel(double background, double ink) {
    // The source navy has a red-minus-blue value of -26.
    final scale = (ink - background) * 255 / 254;
    return [scale, 0, -scale, 0, background * 255 + 26 * scale];
  }
}
