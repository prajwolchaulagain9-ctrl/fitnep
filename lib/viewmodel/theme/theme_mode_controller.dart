import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);

class ThemeModeController extends Notifier<ThemeMode>
    with WidgetsBindingObserver {
  static const _key = 'fitnep_theme_mode';
  static const _storage = FlutterSecureStorage();
  static const _launcher = MethodChannel('fitnep/launcher_icon');
  Future<void> _iconUpdates = Future.value();
  Future<void> _preferenceWrites = Future.value();
  bool _selected = false;

  @override
  ThemeMode build() {
    if (_supportsLauncherIcons) {
      final binding = WidgetsBinding.instance;
      binding.addObserver(this);
      ref.onDispose(() => binding.removeObserver(this));
    }
    unawaited(_restore());
    return ThemeMode.system;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _applyIcon(this.state);
  }

  Future<void> _restore() async {
    try {
      final value = await _storage.read(key: _key);
      if (!ref.mounted || _selected) return;
      state = switch (value) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      };
      _applyIcon(state);
    } on Exception {
      if (ref.mounted && !_selected) _applyIcon(ThemeMode.system);
    }
  }

  void select(ThemeMode mode) {
    _selected = true;
    state = mode;
    _preferenceWrites = _preferenceWrites
        .then((_) => _storage.write(key: _key, value: mode.name))
        .catchError((Object _) {});
    _applyIcon(mode);
  }

  bool get _supportsLauncherIcons =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _applyIcon(ThemeMode mode) {
    if (!_supportsLauncherIcons) return;
    _iconUpdates = _iconUpdates.then((_) async {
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      key: const Key('theme_mode_button'),
      tooltip: dark ? 'Use light theme' : 'Use dark theme',
      icon: Icon(
        dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        size: 22,
      ),
      onPressed: () => ref
          .read(themeModeProvider.notifier)
          .select(dark ? ThemeMode.light : ThemeMode.dark),
    );
  }
}
