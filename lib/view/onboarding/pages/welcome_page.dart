import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../viewmodel/theme/theme_mode_controller.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _pages = PageController();
  int _page = 0;
  static const _slides = [
    (
      icon: Icons.assignment_outlined,
      title: 'FILL OUT A NO-PRESSURE APPLICATION',
      description: 'Share a bit about your goals, challenges, lifestyle, and what you’re looking for in a coach.',
    ),
    (
      icon: Icons.handshake_outlined,
      title: 'GET MATCHED WITH THE RIGHT COACH',
      description: 'Choose a coach — or Kate will help match you based on your needs, communication style, and season of life.',
    ),
    (
      icon: Icons.route_outlined,
      title: 'WE BUILD AN APPROACH THAT FITS YOUR REAL LIFE',
      description: 'Once we kick things off, your coach gets to know you as an individual, builds your custom nutrition roadmap, and coaching begins.',
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _showPage(int page) {
    _pages.animateToPage(
      page,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lastPage = _page == _slides.length - 1;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 16, 0),
                  child: Row(
                    children: [
                      const FitNepWordmark(width: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'FitNEP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (!lastPage)
                        TextButton(
                          key: const Key('welcome_skip_button'),
                          onPressed: () => context.pushNamed(AppRoutes.signup),
                          child: const Text('Skip'),
                        ),
                      const ThemeModeButton(),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    key: const Key('welcome_carousel'),
                    controller: _pages,
                    itemCount: _slides.length,
                    onPageChanged: (page) => setState(() => _page = page),
                    itemBuilder: (context, index) {
                      final slide = _slides[index];
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          const horizontalPadding = 24.0;
                          const verticalPadding = 16.0;
                          final contentWidth = math.max(
                            0.0,
                            constraints.maxWidth - 2 * horizontalPadding,
                          );
                          final iconSize = math.min(
                            contentWidth,
                            (constraints.maxHeight * 0.28).clamp(64.0, 128.0),
                          );
                          return SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: horizontalPadding,
                              vertical: verticalPadding,
                            ),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: math.max(
                                  0.0,
                                  constraints.maxHeight - 2 * verticalPadding,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    '1:1 NUTRITION SUPPORT',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'HERE’S HOW IT WORKS',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  ExcludeSemantics(
                                    child: Center(
                                      child: SizedBox.square(
                                        dimension: iconSize,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: colors.primaryContainer,
                                            border: Border.all(
                                              color: colors.outlineVariant,
                                            ),
                                          ),
                                          child: Icon(
                                            slide.icon,
                                            size: iconSize * 0.5,
                                            color: colors.onPrimaryContainer,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      slide.title,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.headlineLarge
                                          ?.copyWith(
                                            fontSize: 30,
                                            height: 1.18,
                                            letterSpacing: -0.8,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    slide.description,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      height: 1.6,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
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
                                borderRadius: BorderRadius.circular(24),
                                onTap: () => _showPage(index),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Center(
                                    child: AnimatedContainer(
                                      duration:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? Duration.zero
                                          : const Duration(milliseconds: 180),
                                      width: index == _page ? 24 : 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: index == _page
                                            ? colors.primary
                                            : colors.outlineVariant,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const Key('welcome_next_button'),
                        onPressed: () => lastPage
                            ? context.pushNamed(AppRoutes.signup)
                            : _showPage(_page + 1),
                        label: Text(lastPage ? 'APPLY FOR COACHING' : 'Next'),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                        iconAlignment: IconAlignment.end,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Already have an account?',
                            style: theme.textTheme.bodySmall,
                          ),
                          TextButton(
                            key: const Key('welcome_login_button'),
                            onPressed: () => context.pushNamed(AppRoutes.login),
                            child: const Text('Log in'),
                          ),
                          TextButton(
                            onPressed: () => context.pushNamed(AppRoutes.about),
                            child: const Text('Learn about FitNEP'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
