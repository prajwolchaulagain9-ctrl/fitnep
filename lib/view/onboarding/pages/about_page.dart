import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../constants/app_assets.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../routes/app_routes.dart';
import '../../shared/top_back_button.dart';
import '../../theme/app_tokens.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    const sectionDivider = Divider(
      height: AppSpacing.xxl,
      indent: AppSizes.icon + AppSpacing.lg,
    );

    return AppPage(
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AboutHeader(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: reduceMotion ? Duration.zero : AppMotion.medium,
              curve: Curves.easeOutCubic,
              builder: (context, progress, child) => Opacity(
                opacity: .65 + .35 * progress,
                child: Transform.translate(
                  offset: Offset(0, AppSpacing.xs * (1 - progress)),
                  child: child,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'FitNep brings clients and their nutrition team together, '
                    'making personalised nutrition planning and steady '
                    'progress easier to manage.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: AppSpacing.xxl),
                  const _Detail(
                    icon: LucideIcons.target,
                    title: 'Your goals',
                    description:
                        'Start with what you want to achieve and the habits '
                        'that fit your everyday life.',
                  ),
                  sectionDivider,
                  const _Detail(
                    icon: LucideIcons.usersRound,
                    title: 'Your nutrition team',
                    description:
                        'Dietitians and staff work together to support your '
                        'nutrition programme.',
                  ),
                  sectionDivider,
                  const _Detail(
                    icon: LucideIcons.packageOpen,
                    title: 'Your next step',
                    description: 'Choose a suitable package to begin your FitNep journey.',
                  ),
                  const SizedBox(height: AppSpacing.xxxl),
                  FilledButton(
                    onPressed: () => context.push(AppRoutes.clientPackages),
                    child: const Text(
                      'View packages',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    onPressed: () => context.pushNamed(AppRoutes.dietitians),
                    child: const Text(
                      'Meet our dietitians',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const _AboutLinks(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutHeader extends StatelessWidget {
  const _AboutHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final mountains = dark ? AppAssets.himalayaDark : AppAssets.himalayaLight;
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) {
                final tint = colors.onSurface.withValues(
                  alpha: dark ? .60 : .40,
                );
                return LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .42, .92],
                  colors: [tint, tint, Colors.transparent],
                ).createShader(bounds);
              },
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
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xxl,
            AppSpacing.xl,
            AppSpacing.xxl,
            AppSpacing.xxl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ClipRect(
                  // Keep the symbol and lettering above the artwork's old tagline.
                  child: Align(
                    heightFactor: .79,
                    alignment: Alignment.topCenter,
                    child: Image.asset(
                      AppAssets.transparentWordmark,
                      width: 80,
                      color: colors.primary,
                      colorBlendMode: BlendMode.srcIn,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Semantics(
                header: true,
                child: Text(
                  'About FitNep',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                FitNepWordmark.tagline,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        PositionedDirectional(
          top: AppSpacing.xxs,
          start: AppSpacing.md,
          end: AppSpacing.md,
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
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.lg,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.hairline),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.medium,
            curve: Curves.easeIn,
            builder: (context, opacity, child) =>
                Opacity(opacity: opacity, child: child),
            child: Icon(
              icon,
              size: AppSizes.icon,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.xxs,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.titleLarge),
              ),
              Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AboutLinks extends StatelessWidget {
  const _AboutLinks();

  @override
  Widget build(BuildContext context) {
    final linkStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    );
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final labelScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            return Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  style: linkStyle,
                  onPressed: () =>
                      context.push(AppRoutes.clientPrivacyPreferences),
                  child: const Text(
                    'Privacy preferences',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (constraints.maxWidth >= 272 * labelScale)
                  const ExcludeSemantics(child: Text('·')),
                TextButton(
                  style: linkStyle,
                  onPressed: () => context.pushNamed(AppRoutes.privacyPolicy),
                  child: const Text(
                    'Privacy Policy',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            );
          },
        ),
        TextButton(
          onPressed: () => context.goNamed(AppRoutes.welcome),
          child: Text(
            'Back to welcome',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
