import 'package:flutter/material.dart';

import '../../constants/app_assets.dart';
import '../theme/app_theme.dart';

/// Both palettes occupy the same viewport and use the app theme's animation.
class HimalayanArtwork extends StatefulWidget {
  const HimalayanArtwork({
    this.fit = BoxFit.cover,
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final BoxFit fit;
  final Alignment alignment;

  @override
  State<HimalayanArtwork> createState() => _HimalayanArtworkState();
}

class _HimalayanArtworkState extends State<HimalayanArtwork> {
  bool _warmed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_warmed) return;
    _warmed = true;
    // Resolve the alternate palette into the shared image cache before a toggle.
    final night = PreLoginPalette.nightOf(context);
    final alternate = night < .5
        ? AppAssets.himalayaDark
        : AppAssets.himalayaLight;
    precacheImage(AssetImage(alternate), context);
  }

  Widget _image(String asset) => Image.asset(
    asset,
    key: ValueKey(asset),
    width: double.infinity,
    height: double.infinity,
    fit: widget.fit,
    alignment: widget.alignment,
    excludeFromSemantics: true,
  );

  @override
  Widget build(BuildContext context) {
    final night = PreLoginPalette.nightOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (night < 1) _image(AppAssets.himalayaLight),
        if (night > 0)
          Opacity(
            key: const ValueKey(Brightness.dark),
            opacity: night,
            child: _image(AppAssets.himalayaDark),
          ),
      ],
    );
  }
}
