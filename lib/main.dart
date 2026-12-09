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
Future<void> checkMealReminders(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final allowed = await verifyMealReminderDelivery(arguments);
  await const MethodChannel('fitnep/meal_reminder_delivery')
      .invokeMethod<void>('checked', allowed);
}
