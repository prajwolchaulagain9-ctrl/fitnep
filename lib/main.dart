import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'view/app.dart';
import 'viewmodel/theme/theme_mode_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await prepareApp());
}

Future<Widget> prepareApp() async {
  final mode = await ThemeModeController.readSavedMode().timeout(
    const Duration(seconds: 2),
    onTimeout: () => ThemeMode.system,
  );
  return ProviderScope(
    overrides: [
      themeModeProvider.overrideWith(
        () => ThemeModeController(initialMode: mode),
      ),
    ],
    child: const FitNepApp(),
  );
}
