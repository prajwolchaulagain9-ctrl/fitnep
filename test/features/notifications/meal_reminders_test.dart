import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/android_meal_reminders.dart';
import 'package:fitnep/repo/notifications/reminder_preferences_repository.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/meal_reminder_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'uses Nepal plan dates and keeps a stable identity when the lead changes',
    () {
      final plan = _plan('2026-12-10', '2026-12-11', [
        {
          'meals': [
            {'title': 'Late snack', 'time': '00:10'},
            {'title': 'Breakfast', 'time': '08:30'},
            {'title': 'Untimed meal'},
          ],
        },
        {
          'meals': [
            {'title': 'Dinner', 'time': '18:30'},
          ],
        },
      ]);
      final now = DateTime.utc(2026, 12, 9, 17);
      final reminders = upcomingMealReminders(
        plan,
        now: now,
        minutesBefore: 30,
      );
      expect(reminders.map((meal) => meal.name), [
        'Late snack',
        'Breakfast',
        'Dinner',
      ]);
      expect(reminders.first.mealAt, DateTime.utc(2026, 12, 9, 18, 25));
      expect(reminders.first.notifyAt, DateTime.utc(2026, 12, 9, 17, 55));
      expect(reminders.last.notifyAt, DateTime.utc(2026, 12, 11, 12, 15));
      final refreshed = upcomingMealReminders(plan, now: now, minutesBefore: 5);
      expect(
        refreshed.map((meal) => meal.id),
        reminders.map((meal) => meal.id),
      );
      expect(
        upcomingMealReminders(
          plan,
          now: reminders.first.notifyAt,
          minutesBefore: 30,
        ),
        reminders.skip(1).toList(),
      );
    },
  );

  test(
    'uses the saved day number and optional times in legacy structured plans',
    () {
      final reminders = upcomingMealReminders(
        _plan('2026-12-10', '2026-12-11', [
          {
            'day': 2,
            'meals': [
              {'type': 'lunch', 'time': '12:00', 'foods': []},
              {'type': 'early_morning', 'foods': []},
            ],
          },
        ]),
        now: DateTime.utc(2026, 12, 9),
        minutesBefore: 15,
      );
      expect(reminders.single.name, 'Lunch');
      expect(reminders.single.notifyAt, DateTime.utc(2026, 12, 11, 6));
    },
  );

  testWidgets(
    'sync waits for permissions, replaces alarms, and cancels on opt-out or sign-out',
    (tester) async {
      final auth = StreamController<User?>();
      final preferences = StreamController<ReminderPreferences>();
      final alarms = _Alarms();
      final api = _MealsApi();
      final container = ProviderContainer(
        overrides: [
          authenticationStateProvider.overrideWith((ref) => auth.stream),
          accountSessionProvider.overrideWith(
            (ref) => Stream.value(
              FitNepAccount(
                id: 'client',
                fullName: 'Client',
                email: 'client@example.test',
                role: FitNepRole.client,
                isActive: true,
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
              ),
            ),
          ),
          reminderPreferencesProvider.overrideWith(
            (ref, uid) => preferences.stream,
          ),
          androidMealRemindersProvider.overrideWithValue(alarms),
          authorizationRepositoryProvider.overrideWithValue(api),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await auth.close();
        await preferences.close();
      });
      container.listen(mealReminderSyncProvider, (_, _) {});
      Future<MealReminderAccess?> sync() async {
        await tester.pumpAndSettle();
        return container.read(mealReminderSyncProvider.future);
      }

      auth.add(_Client());
      preferences.add(_preferences(enabled: true, minutes: 5));
      expect(await sync(), MealReminderAccess.notifications);
      expect(api.loads, 0);
      expect(alarms.reminders, isEmpty);

      alarms.permission = MealReminderAccess.exactAlarms;
      container.invalidate(mealReminderSyncProvider);
      expect(await sync(), MealReminderAccess.exactAlarms);
      expect(api.loads, 0);
      expect(alarms.reminders, isEmpty);

      alarms.permission = MealReminderAccess.ready;
      container.invalidate(mealReminderSyncProvider);
      expect(await sync(), MealReminderAccess.ready);
      final reminder = alarms.reminders.single;
      expect(
        reminder.mealAt.difference(reminder.notifyAt),
        const Duration(minutes: 5),
      );

      preferences.add(_preferences(enabled: true, minutes: 30));
      expect(await sync(), MealReminderAccess.ready);
      expect(alarms.reminders.single.id, reminder.id);
      expect(
        alarms.reminders.single.notifyAt,
        reminder.notifyAt.subtract(const Duration(minutes: 25)),
      );

      preferences.add(_preferences(enabled: false, minutes: 30));
      expect(await sync(), isNull);
      expect(alarms.reminders, isEmpty);
      preferences.add(_preferences(enabled: true, minutes: 30));
      expect(await sync(), MealReminderAccess.ready);
      expect(alarms.reminders, hasLength(1));

      auth.add(null);
      expect(await sync(), isNull);
      expect(alarms.owner, isNull);
      expect(alarms.reminders, isEmpty);
    },
  );
}

Map<String, dynamic> _plan(
  String start,
  String end,
  List<Map<String, dynamic>> days,
) => {
  'scope': 'plan',
  'plan': {'id': 'plan', 'days': days},
  'plan_period': {'start': start, 'end': end},
};

ReminderPreferences _preferences({
  required bool enabled,
  required int minutes,
}) => (
  mealEnabled: enabled,
  mealMinutesBefore: minutes,
  weightEnabled: false,
  isSaving: false,
);

class _Client extends Fake implements User {
  @override
  String get uid => 'client';
}

class _MealsApi extends Fake implements AuthorizationRepository {
  int loads = 0;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    loads++;
    expectSync(path, 'clients/client/daily-meals');
    expectSync(query, {'scope': 'plan'});
    final tomorrow = nepalWallClock(DateTime.now())
        .add(const Duration(days: 1));
    final date = tomorrow.toIso8601String().split('T').first;
    return _plan(date, date, [
      {
        'meals': [
          {'title': 'Breakfast', 'time': '08:00'},
        ],
      },
    ]);
  }
}

class _Alarms extends AndroidMealReminders {
  MealReminderAccess permission = MealReminderAccess.notifications;
  List<MealReminder> reminders = [];
  String? owner;

  @override
  Future<MealReminderAccess> access() async => permission;

  @override
  Future<void> retainOnly(String? uid) async {
    if (owner != uid) {
      owner = null;
      reminders = [];
    }
  }

  @override
  Future<void> replace(String uid, List<MealReminder> reminders) async {
    owner = uid;
    this.reminders = reminders;
  }
}
