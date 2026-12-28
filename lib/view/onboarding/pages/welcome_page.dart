import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../constants/app_assets.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/himalayan_artwork.dart';
import '../../shared/motion_press.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _pages = PageController();
  int _page = 0;
  bool _openingSignup = false;
  static const _slides = [
    (
      icon: Icons.inventory_2_outlined,
      title: 'Choose a nutrition package',
      description:
          'Pick the package that suits your goals and pay in NPR. Our team '
          'verifies your payment before your programme begins.',
    ),
    (
      icon: Icons.assignment_outlined,
      title: 'Share your health details',
      description:
          'Complete a health intake about your goals, routine, medical history '
          'and food preferences, then meet your dietitian for a consultation.',
    ),
    (
      icon: Icons.restaurant_menu_rounded,
      title: 'Get a plan made for you',
      description:
          'Your FitNep dietitian prepares a day-by-day meal plan that fits your '
          'life and can revise it as you progress.',
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _showPage(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(page);
      return;
    }
    _pages.animateToPage(
      page,
      duration: AppMotion.standard,
      curve: AppMotion.easeOut,
    );
  }

  Future<void> _openSignup() async {
    if (_openingSignup) return;
    _openingSignup = true;
    try {
      await context.pushNamed(AppRoutes.signup);
    } finally {
      _openingSignup = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lastPage = _page == _slides.length - 1;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: theme.appBarTheme.systemOverlayStyle ?? SystemUiOverlayStyle.dark,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min(constraints.maxWidth, AppLayout.formWidth);
              return SingleChildScrollView(
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _navigation(context, lastPage),
                          Column(
                            children: [
                              _carousel(context, width),
                              _actions(context, lastPage),
                            ],
                          ),
                          const Padding(
                            padding: EdgeInsets.fromLTRB(
                              AppSpacing.xxl,
                              AppSpacing.xxs,
                              AppSpacing.xxl,
                              AppSpacing.md,
                            ),
                            child: _WelcomeFooter(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _navigation(BuildContext context, bool lastPage) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxl,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowSpacing: AppSpacing.xxs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              // The Login asset includes older lettering below the emblem.
              ExcludeSemantics(
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: .62,
                    widthFactor: .55,
                    child: Image.asset(
                      AppAssets.transparentWordmark,
                      width: 54,
                      color: colors.primary,
                      colorBlendMode: BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('FitNep', style: theme.textTheme.titleLarge),
                    Text(
                      FitNepWordmark.tagline,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Visibility(
                visible: !lastPage,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: TextButton(
                  key: const Key('welcome_skip_button'),
                  onPressed: _openSignup,
                  child: const Text('Skip'),
                ),
              ),
              IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(foregroundColor: colors.primary),
                ),
                child: const ThemeModeButton(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _carousel(BuildContext context, double width) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = width < 360;
    final iconDiameter = (width * .32).clamp(120.0, 136.0);
    final iconGap = compact ? AppSpacing.lg : AppSpacing.xxl;
    final titleStyle = theme.textTheme.headlineMedium!;
    final descriptionStyle =
        (compact ? theme.textTheme.bodyMedium! : theme.textTheme.bodyLarge!)
            .copyWith(color: colors.onSurfaceVariant);

    // Give every slide room for its copy at the current text scale without
    // changing the footer position as pages move horizontally.
    final textWidth = math.max(0.0, width - 2 * AppSpacing.xxl);
    final copyHeight = _slides
        .map((slide) {
          return _textHeight(context, slide.title, titleStyle, textWidth) +
              AppSpacing.sm +
              _textHeight(
                context,
                slide.description,
                descriptionStyle,
                textWidth,
              );
        })
        .reduce(math.max);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Column(
            spacing: AppSpacing.xxs,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Personal nutrition support',
                  textAlign: TextAlign.center,
                  style: compact ? theme.textTheme.titleLarge : titleStyle,
                ),
              ),
              Text(
                'Here’s how it works',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? AppSpacing.md : AppSpacing.xl),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: -AppSpacing.xxxl,
              height: width * 1280 / 2048,
              child: const _WelcomeMountains(),
            ),
            SizedBox(
              height: iconDiameter + iconGap + copyHeight,
              child: PageView.builder(
                key: const Key('welcome_carousel'),
                controller: _pages,
                itemCount: _slides.length,
                onPageChanged: (page) => setState(() => _page = page),
                itemBuilder: (context, index) {
                  final slide = _slides[index];
                  return _WelcomeSlide(
                    pages: _pages,
                    index: index,
                    icon: slide.icon,
                    iconDiameter: iconDiameter,
                    iconGap: iconGap,
                    copy: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.sm,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            slide.title,
                            textAlign: TextAlign.center,
                            style: titleStyle,
                          ),
                        ),
                        Text(
                          slide.description,
                          textAlign: TextAlign.center,
                          style: descriptionStyle,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  double _textHeight(
    BuildContext context,
    String text,
    TextStyle style,
    double width,
  ) {
    final defaults = DefaultTextStyle.of(context);
    final paragraphStyle = defaults.style.merge(style);
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: MediaQuery.boldTextOf(context)
            ? paragraphStyle.merge(const TextStyle(fontWeight: FontWeight.bold))
            : paragraphStyle,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      textHeightBehavior:
          defaults.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
    )..layout(maxWidth: width);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  Widget _actions(BuildContext context, bool lastPage) {
    final colors = Theme.of(context).colorScheme;
    final duration = AppMotion.duration(context, AppMotion.fast);
    final inactive = Color.lerp(colors.outline, colors.outlineVariant, .35);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxl,
        AppSpacing.xxs,
        AppSpacing.xxl,
        AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'Welcome page ${_page + 1} of ${_slides.length}',
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                _slides.length,
                (index) => Semantics(
                  button: true,
                  selected: index == _page,
                  label: 'Page ${index + 1}',
                  child: InkWell(
                    borderRadius: AppRadius.hero,
                    onTap: () => _showPage(index),
                    child: SizedBox.square(
                      dimension: AppSizes.tapTarget,
                      child: Center(
                        child: ListenableBuilder(
                          listenable: _pages,
                          builder: (context, _) {
                            final page =
                                duration == Duration.zero || !_pages.hasClients
                                ? _page.toDouble()
                                : _pages.page ?? _page.toDouble();
                            final selected =
                                1 - (page - index).abs().clamp(0.0, 1.0);
                            return Container(
                              width: 8 + 16 * selected,
                              height: 8,
                              decoration: BoxDecoration(
                                color: Color.lerp(
                                  inactive,
                                  colors.primary,
                                  selected,
                                ),
                                borderRadius: AppRadius.bar,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          MotionPress(
            child: FilledButton(
              key: const Key('welcome_next_button'),
              onPressed: lastPage ? _openSignup : () => _showPage(_page + 1),
              child: Row(
                children: [
                  const SizedBox(width: AppSizes.icon),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: duration,
                      switchInCurve: AppMotion.easeOut,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.center,
                        children: [
                          for (final child in previous)
                            ExcludeSemantics(child: child),
                          ?current,
                        ],
                      ),
                      child: Text(
                        lastPage ? 'Get started' : 'Next',
                        key: ValueKey(lastPage),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_forward_rounded, size: AppSizes.icon),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WelcomeMountains extends StatelessWidget {
  const _WelcomeMountains();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = colors.onSurface.withValues(alpha: .4);
    return IgnorePointer(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .28, .55, 1],
          colors: [Colors.transparent, tint, tint, Colors.transparent],
        ).createShader(bounds),
        child: const HimalayanArtwork(
          fit: BoxFit.contain,
          alignment: Alignment.center,
        ),
      ),
    );
  }
}

class _WelcomeSlide extends StatelessWidget {
  const _WelcomeSlide({
    required this.pages,
    required this.index,
    required this.icon,
    required this.iconDiameter,
    required this.iconGap,
    required this.copy,
  });

  final PageController pages;
  final int index;
  final IconData icon;
  final double iconDiameter;
  final double iconGap;
  final Widget copy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final badge = ExcludeSemantics(
      child: SizedBox.square(
        dimension: iconDiameter,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colors.primary.withValues(alpha: .24)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xxs),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Color.lerp(colors.primaryContainer, colors.primary, .09)!,
                    colors.primaryContainer,
                  ],
                ),
              ),
              child: Icon(icon, size: 58, color: colors.primary),
            ),
          ),
        ),
      ),
    );
    final reduced = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
      child: ListenableBuilder(
        listenable: pages,
        child: copy,
        builder: (context, child) {
          final page = reduced || !pages.hasClients
              ? index.toDouble()
              : pages.page ?? index.toDouble();
          final delta = (index - page).clamp(-1.0, 1.0);
          final distance = delta.abs();
          return Column(
            children: [
              Opacity(
                opacity: 1 - .25 * distance,
                child: Transform.translate(
                  offset: Offset(-12 * delta * direction, 0),
                  child: Transform.scale(
                    scale: 1 - .06 * distance,
                    child: badge,
                  ),
                ),
              ),
              SizedBox(height: iconGap),
              Opacity(
                opacity: 1 - .22 * distance,
                alwaysIncludeSemantics: true,
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WelcomeFooter extends StatelessWidget {
  const _WelcomeFooter();

  @override
  Widget build(BuildContext context) {
    final linkStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    );
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Already have an account?',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton(
              key: const Key('welcome_login_button'),
              style: linkStyle,
              onPressed: () => context.pushNamed(AppRoutes.login),
              child: const Text('Log in', textAlign: TextAlign.center),
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              style: linkStyle,
              onPressed: () => context.pushNamed(AppRoutes.about),
              child: const Text(
                'Learn about FitNep',
                textAlign: TextAlign.center,
              ),
            ),
            TextButton(
              key: const Key('welcome_dietitians_button'),
              style: linkStyle,
              onPressed: () => context.pushNamed(AppRoutes.dietitians),
              child: const Text('Our dietitians', textAlign: TextAlign.center),
            ),
          ],
        ),
      ],
    );
  }
}
