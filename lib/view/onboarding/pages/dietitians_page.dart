import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../constants/app_assets.dart';
import '../../../model/dietitians/dietitian_profile.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/top_back_button.dart';
import '../widgets/dietitian_expertise_labels.dart';
import '../widgets/dietitian_photo.dart';

/// Public directory of FitNep's nutrition team.
class DietitiansPage extends StatelessWidget {
  const DietitiansPage({super.key});

  @override
  Widget build(BuildContext context) => AppPage(
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _DirectoryHeader(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.lg,
            children: [
              FitNotice(
                tone: FitTone.brand,
                child: Text(
                  'Your dietitian is assigned after your package payment is verified.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              for (final dietitian in fitnepDietitians)
                _DietitianCard(
                  key: Key('dietitian_card_${dietitian.id}'),
                  dietitian: dietitian,
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DirectoryHeader extends StatelessWidget {
  const _DirectoryHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final mountains = dark ? AppAssets.himalayaDark : AppAssets.himalayaLight;
    final background = theme.scaffoldBackgroundColor;
    final largeText = MediaQuery.textScalerOf(context).scale(32) > 42;

    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                stops: const [.24, 1],
                colors: [
                  Colors.transparent,
                  colors.onSurface.withValues(alpha: dark ? .75 : .52),
                ],
              ).createShader(bounds, textDirection: Directionality.of(context)),
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.fast,
                child: Image.asset(
                  mountains,
                  key: ValueKey(mountains),
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [.58, 1],
                  colors: [background.withValues(alpha: 0), background],
                ),
              ),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.xxs,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: theme.iconButtonTheme.style?.copyWith(
                    foregroundColor: WidgetStatePropertyAll(colors.primary),
                  ),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [PublicPageBackButton(), ThemeModeButton()],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                0,
                AppSpacing.xl,
                AppSpacing.xl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xxs,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Meet our dietitians',
                      style:
                          (largeText
                                  ? theme.textTheme.headlineMedium
                                  : theme.textTheme.headlineLarge)
                              ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    'Explore the nutrition team behind FitNep.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DietitianCard extends StatelessWidget {
  const _DietitianCard({required this.dietitian, super.key});

  final DietitianProfile dietitian;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final border = fitCardBorder(context);
    final photo = ExcludeSemantics(
      child: DietitianPhotoView(
        dietitian: dietitian,
        size: DietitianPhotoView.cardSize,
      ),
    );
    final credentials = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.hairline,
      children: [
        Text(
          dietitian.name,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          dietitian.designation,
          style: theme.textTheme.titleSmall?.copyWith(color: colors.primary),
        ),
        Text(dietitian.highestQualification, style: muted),
      ],
    );

    return MergeSemantics(
      child: Semantics(
        button: true,
        child: FitCard(
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.card,
            side: border.copyWith(color: border.color.withValues(alpha: .55)),
          ),
          onTap: () => context.pushNamed(
            AppRoutes.dietitianProfile,
            pathParameters: {'id': dietitian.id},
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  // Give the credentials the full width when scaled text needs it.
                  final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
                  final textWidth = 156 * scale;
                  if (constraints.maxWidth <
                      DietitianPhotoView.cardSize + AppSpacing.md + textWidth) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpacing.sm,
                      children: [photo, credentials],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppSpacing.md,
                    children: [
                      photo,
                      Expanded(child: credentials),
                    ],
                  );
                },
              ),
              if (dietitian.expertise.isNotEmpty)
                DietitianExpertiseLabels(areas: dietitian.expertise.take(3)),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Row(
                  key: Key('dietitian_view_profile_${dietitian.id}'),
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.xs,
                  children: [
                    Flexible(
                      child: Text(
                        'View profile',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.primary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: AppSizes.iconSmall,
                      color: colors.primary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
