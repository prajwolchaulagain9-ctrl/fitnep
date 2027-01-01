import 'package:flutter/material.dart';

import '../../dietitian/models/dietitian_profile.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';

/// A dietitian's photograph as a rounded square. The picture is only cropped
/// and scaled evenly, never stretched. If it cannot be shown, the initials
/// take its place.
class DietitianPhotoView extends StatelessWidget {
  const DietitianPhotoView({
    required this.dietitian,
    required this.size,
    this.border,
    super.key,
  });

  /// On the listing cards.
  static const double cardSize = 80;

  /// On the profile page.
  static const double profileSize = 120;

  final DietitianProfile dietitian;
  final double size;
  final BorderSide? border;

  @override
  Widget build(BuildContext context) {
    final photo = dietitian.photo;
    // The same point for the crop and the zoom keeps the square inside the
    // picture.
    final focus = Alignment(photo.focusX, photo.focusY);
    final image = ClipRRect(
      borderRadius: AppRadius.large,
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Transform.scale(
            scale: photo.zoom,
            alignment: focus,
            child: Image.asset(
              photo.asset,
              fit: BoxFit.cover,
              alignment: focus,
              filterQuality: FilterQuality.medium,
              semanticLabel: 'Photo of ${dietitian.name}',
              frameBuilder: (context, child, frame, synchronous) {
                if (synchronous || MediaQuery.disableAnimationsOf(context)) {
                  return child;
                }
                return AnimatedOpacity(
                  duration: AppMotion.fast,
                  curve: AppMotion.easeOut,
                  opacity: frame == null ? 0 : 1,
                  alwaysIncludeSemantics: true,
                  child: child,
                );
              },
              errorBuilder: (_, _, _) => Transform.scale(
                // Undoes the zoom, which is meant for the picture only.
                scale: 1 / photo.zoom,
                alignment: focus,
                child: Center(
                  child: FitAvatar(
                    name: dietitian.name,
                    initials: dietitian.initials,
                    size: AppSizes.badgeLarge,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final portrait = switch (border) {
      final side? => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.large,
            side: side,
          ),
        ),
        child: image,
      ),
      null => image,
    };
    return MediaQuery.disableAnimationsOf(context)
        ? portrait
        : Hero(tag: 'dietitian-photo-${dietitian.id}', child: portrait);
  }
}
