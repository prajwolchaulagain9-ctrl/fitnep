import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../model/shared/nepal_time.dart';
import 'reminder_preferences_repository.dart';

enum MealReminderAccess {
  ready,
  notifications,
  notificationsBlocked,
  exactAlarms,
}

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

  Future<MealReminderAccess> weightAccess() async => MealReminderAccess.values
      .byName((await _channel.invokeMethod<String>('access', true))!);

  Future<void> requestWeightAccess() =>
      _channel.invokeMethod<void>('requestAccess', true);

  Future<void> replaceWeight(
    String uid,
    WeightReminderSchedule? schedule,
    DateTime? completedPeriod,
  ) {
    final due = schedule?.firstDueAt;
    final wall = due == null ? null : nepalWallClock(due);
    return _channel.invokeMethod<void>('replaceWeight', {
      'uid': uid,
      'schedule': schedule == null
          ? null
          : {
              'firstDueAt': due!.millisecondsSinceEpoch,
              'firstPeriodAt': nepalWallClockToUtc(
                DateTime.utc(wall!.year, wall.month, wall.day),
              ).millisecondsSinceEpoch,
              'everyDays': schedule.everyDays,
              'completedPeriodAt': completedPeriod?.millisecondsSinceEpoch,
            },
    });
  }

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
