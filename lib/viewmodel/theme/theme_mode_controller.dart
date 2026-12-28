import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../view/theme/app_tokens.dart';

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);

class ThemeModeController extends Notifier<ThemeMode>
    with WidgetsBindingObserver {
  ThemeModeController({this.initialMode});

  final ThemeMode? initialMode;
  static const _key = 'fitnep_theme_mode';
  static const _storage = FlutterSecureStorage();
  static const _launcher = MethodChannel('fitnep/launcher_icon');
  Future<void> _nativeUpdates = Future.value();
  Future<void> _preferenceWrites = Future.value();
  bool _selected = false;

  @override
  ThemeMode build() {
    if (_supportsNativeAppearance) {
      final binding = WidgetsBinding.instance;
      binding.addObserver(this);
      ref.onDispose(() => binding.removeObserver(this));
    }
    if (initialMode case final mode?) {
      _applyNativeAppearance(mode);
      return mode;
    }
    unawaited(_restore());
    return ThemeMode.system;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _applyNativeAppearance(this.state);
  }

  static Future<ThemeMode> readSavedMode() async {
    try {
      return switch (await _storage.read(key: _key)) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      };
    } on Exception {
      return ThemeMode.system;
    }
  }

  Future<void> _restore() async {
    final mode = await readSavedMode();
    if (!ref.mounted || _selected) return;
    state = mode;
    _applyNativeAppearance(mode);
  }

  void select(ThemeMode mode) {
    _selected = true;
    state = mode;
    _preferenceWrites = _preferenceWrites
        .then((_) => _storage.write(key: _key, value: mode.name))
        .catchError((Object _) {});
    _applyNativeAppearance(mode);
  }

  bool get _supportsNativeAppearance =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _applyNativeAppearance(ThemeMode mode) {
    if (!_supportsNativeAppearance) return;
    _nativeUpdates = _nativeUpdates.then((_) async {
      if (!ref.mounted || state != mode) return;
      try {
        await _launcher.invokeMethod<void>('setMode', mode.name);
      } on MissingPluginException {
        // The Flutter theme still works on builds without a native icon handler.
      } on PlatformException {
        // Some launches restore preferences before the app is active.
        // Retry with the latest mode when it resumes.
      }
    });
  }
}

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
