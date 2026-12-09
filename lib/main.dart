import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'repo/notifications/meal_reminder_delivery.dart';
import 'view/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: FitNepApp()));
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
