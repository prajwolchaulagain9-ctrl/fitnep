import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'notifications/data/meal_reminder_delivery.dart';
import 'app.dart';
import 'client/data/background_step_sync.dart';
import 'shared/theme/theme_mode_controller.dart';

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
  await verifyReminderDelivery(arguments, channel);
  await channel.invokeMethod<void>('checked');
}

/// Started by `HealthConnectSyncWorker.kt` while the app is closed.
@pragma('vm:entry-point')
Future<void> syncSteps() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runBackgroundStepSync();
}
