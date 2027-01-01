import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/theme_mode_controller.dart';
import '../theme/app_tokens.dart';

class ThemeModeButton extends ConsumerWidget {
  const ThemeModeButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = switch (ref.watch(themeModeProvider)) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    final icon = Icon(
      dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      key: ValueKey(dark),
      size: 22,
    );
    return IconButton(
      key: const Key('theme_mode_button'),
      tooltip: dark ? 'Use light theme' : 'Use dark theme',
      icon: ExcludeSemantics(
        child: AnimatedSwitcher(
          duration: AppMotion.duration(context, AppMotion.fast),
          switchInCurve: AppMotion.easeOut,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: RotationTransition(
              turns: Tween(begin: -.045, end: 0.0).animate(animation),
              child: child,
            ),
          ),
          child: icon,
        ),
      ),
      onPressed: () => ref
          .read(themeModeProvider.notifier)
          .select(dark ? ThemeMode.light : ThemeMode.dark),
    );
  }
}
