import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'repo/notifications/meal_reminder_delivery.dart';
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

@pragma('vm:entry-point')
Future<void> checkReminders(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fitnep/reminder_delivery');
  await verifyReminderDelivery(
    arguments,
    (ids) => channel.invokeMethod<void>('approved', ids),
  );
  await channel.invokeMethod<void>('checked');
}
