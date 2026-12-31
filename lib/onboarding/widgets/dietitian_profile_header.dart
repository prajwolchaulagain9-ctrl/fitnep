import 'package:flutter/material.dart';

import '../../dietitian/models/dietitian_profile.dart';
import '../../shared/widgets/himalayan_artwork.dart';
import '../../shared/widgets/motion_entrance.dart';
import '../../shared/widgets/top_back_button.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/app_tokens.dart';
import 'dietitian_photo.dart';
import '../../shared/widgets/theme_mode_button.dart';

class DietitianProfileBar extends StatelessWidget {
  const DietitianProfileBar({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final progress =
            ((constraints.scrollOffset -
                        DietitianProfileHeader._portraitBottom -
                        AppSpacing.lg) /
                    AppSpacing.xxxl)
                .clamp(0.0, 1.0);
        final titleOpacity = reduceMotion
            ? (progress == 1 ? 1.0 : 0.0)
            : AppMotion.easeInOut.transform(progress);
        return PinnedHeaderSliver(
          child: Material(
            color: theme.scaffoldBackgroundColor,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: theme.iconButtonTheme.style?.copyWith(
                    foregroundColor: WidgetStatePropertyAll(
                      theme.colorScheme.primary,
                    ),
                  ),
                ),
                child: Row(
                  spacing: AppSpacing.xxs,
                  children: [
                    const PublicPageBackButton(),
                    Expanded(
                      child: titleOpacity == 0
                          ? const SizedBox.shrink()
                          : ExcludeSemantics(
                              excluding: titleOpacity < 1,
                              child: Opacity(
                                opacity: titleOpacity,
                                child: Text(
                                  name,
                                  style: theme.textTheme.titleMedium,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                    ),
                    const ThemeModeButton(),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class DietitianProfileHeader extends StatelessWidget {
  const DietitianProfileHeader({required this.dietitian, super.key});

  final DietitianProfile dietitian;

  static const _coverHeight = 144.0;
  static const _portraitHalf = DietitianPhotoView.profileSize / 2;
  static const _portraitBottom = _coverHeight + _portraitHalf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final night = PreLoginPalette.nightOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          alignment: Alignment.topCenter,
          children: [
            Positioned.fill(
              bottom: _portraitHalf,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [.48, 1],
                  colors: [
                    colors.onSurface.withValues(alpha: .78 + .10 * night),
                    Colors.transparent,
                  ],
                ).createShader(bounds),
                child: const HimalayanArtwork(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: _coverHeight - _portraitHalf),
              child: DietitianPhotoView(
                dietitian: dietitian,
                size: DietitianPhotoView.profileSize,
                border: BorderSide(color: colors.outlineVariant, width: 1.5),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xxl,
            AppSpacing.lg,
            AppSpacing.xxl,
            0,
          ),
          child: MotionEntrance(
            offset: const Offset(0, 6),
            child: Column(
              spacing: AppSpacing.xxs,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    dietitian.name,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                Text(
                  dietitian.designation,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.primary,
                  ),
                ),
                if (dietitian.currentRole case final role?)
                  Text(
                    role,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
