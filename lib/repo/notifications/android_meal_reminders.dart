import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';

enum MealReminderAccess { ready, notifications, exactAlarms }

final androidMealRemindersProvider = Provider<AndroidMealReminders>(
  (ref) => const AndroidMealReminders(),
);

class AndroidMealReminders {
  const AndroidMealReminders();

  static const _channel = MethodChannel('fitnep/meal_reminders');

  static bool get supported => !kIsWeb && Platform.isAndroid;

  Future<MealReminderAccess> access() async => MealReminderAccess.values.byName(
    (await _channel.invokeMethod<String>('access'))!,
  );

  Future<void> requestAccess() => _channel.invokeMethod<void>('requestAccess');

  Future<void> retainOnly(String? uid) =>
      _channel.invokeMethod<void>('retainOnly', uid);

  Future<void> replace(String uid, List<MealReminder> reminders) =>
      _channel.invokeMethod<void>('replace', {
        'uid': uid,
        'reminders': [
          for (final reminder in reminders)
            {
              'id': reminder.id,
              'name': reminder.name,
              'planId': reminder.planId,
              'planVersion': reminder.planVersion,
              'date': reminder.date,
              'mealKey': reminder.mealKey,
              'mealAt': reminder.mealAt.millisecondsSinceEpoch,
              'notifyAt': reminder.notifyAt.millisecondsSinceEpoch,
            },
        ],
      });
}
