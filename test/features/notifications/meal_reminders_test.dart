import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/android_meal_reminders.dart';
import 'package:fitnep/repo/notifications/meal_reminder_delivery.dart';
import 'package:fitnep/repo/notifications/reminder_preferences_repository.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:fitnep/viewmodel/notifications/meal_reminder_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    "Given Nepal plan dates and a changed lead, when meal reminders are built, then they use Nepal plan dates and keep a stable identity",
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
      expect(reminders.first.date, '2026-12-10');
      expect(reminders.first.planVersion, 2);
      expect(reminders.first.mealKey, 'meal-0');
      expect(reminders.last.notifyAt, DateTime.utc(2026, 12, 11, 12, 15));
      final refreshed = upcomingMealReminders(plan, now: now, minutesBefore: 5);
      expect(
        refreshed.map((meal) => meal.id),
        reminders.map((meal) => meal.id),
      );
      expect(
        upcomingMealReminders(
          plan,
          now: reminders.first.mealAt,
          minutesBefore: 30,
        ),
        reminders.skip(1).toList(),
      );
    },
  );

  test("Given a meal is removed, when another meal is moved, then the moved meal keeps its ID", () {
    const date = '2026-12-10';
    final original = _plan(date, date, [
      {
        'meals': [
          {'title': 'Breakfast', 'reminder_id': 'meal-a', 'time': '08:00'},
          {'title': 'Lunch', 'reminder_id': 'meal-b', 'time': '12:00'},
          {'title': 'Dinner', 'reminder_id': 'meal-c', 'time': '18:00'},
        ],
      },
    ]);
    final revised = _plan(date, date, [
      {
        'meals': [
          {'title': 'Lunch', 'reminder_id': 'meal-b', 'time': '13:00'},
          {'title': 'Dinner', 'reminder_id': 'meal-c'},
        ],
      },
    ]);
    (revised['plan'] as Map)['version'] = 3;
    List<MealReminder> queue(Map<String, dynamic> plan) =>
        upcomingMealReminders(
          plan,
          now: DateTime.utc(2026, 12, 9),
          minutesBefore: 15,
        );

    final before = queue(original);
    final after = queue(revised).single;
    expect(before.map((meal) => meal.id).toSet(), hasLength(3));
    expect(after.id, before[1].id);
    expect(after.mealKey, 'meal-0');
    expect(after.planVersion, 3);
    expect(after.notifyAt, before[1].notifyAt.add(const Duration(hours: 1)));
    expect(queue(revised), [after]);
  });

  test("Given a meal is logged, when reminders update, then only that meal is removed on the recorded date", () {
    const today = '2026-12-10';
    const tomorrow = '2026-12-11';
    final plan = _plan(today, tomorrow, [
      {
        'meals': [
          {'title': 'Breakfast', 'time': '08:00'},
          {'title': 'Lunch', 'time': '12:00'},
        ],
      },
      {
        'meals': [
          {'title': 'Breakfast', 'time': '08:00'},
        ],
      },
    ]);
    final reminders = upcomingMealReminders(
      {
        ...plan,
        'scheduled_date': today,
        'statuses': {'meal-0': 'logged', 'meal-1': 'skipped'},
      },
      now: DateTime.utc(2026, 12, 9),
      minutesBefore: 15,
    );
    expect(reminders.map((meal) => (meal.name, meal.date)), [
      ('Lunch', today),
      ('Breakfast', tomorrow),
    ]);
  });

  test(
    "Given legacy structured plans, when reminders are built, then they use the saved day number and optional times",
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

  test("Given a meal reminder delivery, when it runs, then it rechecks preferences and the exact occurrence", () async {
    const today = '2026-12-10';
    const tomorrow = '2026-12-11';
    final plan = _plan(today, tomorrow, [
      {
        'meals': [
          {'title': 'Breakfast', 'time': '08:00'},
          {'title': 'Lunch', 'time': '12:00'},
          {'title': 'Snack', 'time': '16:00'},
        ],
      },
      {
        'meals': [
          {'title': 'Breakfast', 'time': '08:00'},
        ],
      },
    ]);
    final reminders = upcomingMealReminders(
      plan,
      now: DateTime.utc(2026, 12, 9),
      minutesBefore: 5,
    );
    final queued = reminders.map(_occurrence).toList();
    final breakfast = queued.first;
    const hour = Duration.millisecondsPerHour;
    final candidates = [
      ...queued,
      {...breakfast, 'id': 'old-version', 'planVersion': 1},
      {...breakfast, 'id': 'old-plan', 'planId': 'another-plan'},
      {...breakfast, 'id': 'removed-meal', 'mealKey': 'meal-3'},
      {
        ...breakfast,
        'id': 'old-time',
        'mealAt': reminders.first.mealAt.millisecondsSinceEpoch + hour,
        'notifyAt': reminders.first.notifyAt.millisecondsSinceEpoch + hour,
      },
      {
        ...breakfast,
        'id': 'old-lead-time',
        'notifyAt': reminders.first.mealAt
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
      },
    ];
    final requestedDates = <String>[];
    final statuses = {'meal-2': 'skipped'};
    Future<Map<String, dynamic>> readDay(String date) async {
      requestedDates.add(date);
      return {
        'plan': plan['plan'],
        'scheduled_date': date,
        'day': date == today ? 1 : 2,
        'statuses': date == today ? statuses : <String, dynamic>{},
      };
    }

    for (final changed in [
      _preferences(enabled: false, minutes: 5, weightEnabled: true),
      _preferences(enabled: true, minutes: 15, weightEnabled: true),
    ]) {
      expect(
        (await mealReminderDecisions(candidates, changed, readDay)).values,
        everyElement(isFalse),
      );
    }
    expect(requestedDates, isEmpty);

    final settings = _preferences(enabled: true, minutes: 5);
    Future<Iterable<String>> eligible() async =>
        _allowed(await mealReminderDecisions(candidates, settings, readDay));
    expect(await eligible(), reminders.map((reminder) => reminder.id));
    expect(requestedDates, [today, tomorrow]);

    statuses['meal-0'] = 'logged';
    final otherMeals = reminders.skip(1).map((reminder) => reminder.id);
    expect(await eligible(), otherMeals);
    expect(await eligible(), otherMeals);

    expect(
      _allowed(
        await mealReminderDecisions(
          candidates,
          settings,
          (_) => readDay(tomorrow),
        ),
      ),
      [reminders.last.id],
    );
    final partial = await mealReminderDecisions(candidates, settings, (
      date,
    ) async {
      if (date == tomorrow) {
        throw StateError('Meal status could not be verified.');
      }
      return readDay(date);
    });
    expect(partial[reminders.first.id], isFalse);
    expect(partial.containsKey(reminders.last.id), isFalse);
    expect(
      _allowed(partial),
      otherMeals.where((id) => id != reminders.last.id),
    );
  });

  test(
    "Given weight reminders, when delivery runs for this schedule and period, then it checks opt-in and completion",
    () {
      final due = DateTime.utc(2026, 12, 10, 2);
      final period = DateTime.utc(2026, 12, 9, 18, 15);
      final schedule = (everyDays: 7, firstDueAt: due);
      final reminder = {
        'firstDueAt': due.millisecondsSinceEpoch,
        'periodAt': period.millisecondsSinceEpoch,
        'everyDays': 7,
      };
      bool allowed({
        bool enabled = true,
        WeightReminderSchedule? plan,
        DateTime? completed,
      }) => shouldDeliverWeightReminder(
        reminder,
        _preferences(
          enabled: false,
          minutes: 15,
          weightEnabled: enabled,
          schedule: plan,
          completedPeriod: completed,
        ),
      );

      expect(allowed(), isFalse);
      expect(allowed(enabled: false, plan: schedule), isFalse);
      expect(allowed(plan: schedule), isTrue);
      expect(allowed(plan: schedule, completed: period), isFalse);
      expect(
        allowed(
          plan: schedule,
          completed: period.subtract(const Duration(days: 7)),
        ),
        isTrue,
      );
      expect(allowed(plan: (everyDays: 30, firstDueAt: due)), isFalse);
    },
  );

  test(
    "Given a snoozed reminder, when it runs, then it keeps the saved lead and is skipped if the meal is logged or out of date",
    () async {
      const date = '2026-12-10';
      const nextDate = '2026-12-11';
      final plan = _plan(date, date, [
        {
          'meals': [
            {'title': 'Breakfast', 'time': '08:00'},
          ],
        },
      ]);
      final now = DateTime.utc(2026, 12, 9);
      final reminder = upcomingMealReminders(
        plan,
        now: now,
        minutesBefore: 15,
      ).single;
      expect(
        upcomingMealReminders(
          {...plan, 'today': nextDate},
          now: now,
          minutesBefore: 15,
        ),
        isEmpty,
      );
      final settings = _preferences(enabled: true, minutes: 15);

      Future<Iterable<String>> check(
        int minutes, {
        bool logged = false,
        String today = date,
      }) async => _allowed(
        await mealReminderDecisions(
          [
            {
              ..._occurrence(reminder),
              'scheduledAt': reminder.notifyAt
                  .add(Duration(minutes: minutes))
                  .millisecondsSinceEpoch,
            },
          ],
          settings,
          (requestedDate) async => {
            'plan': plan['plan'],
            'scheduled_date': requestedDate,
            'today': today,
            'day': 1,
            'statuses': <String, dynamic>{
              if (logged) reminder.mealKey: 'logged',
            },
          },
        ),
      );

      expect(await check(5), [reminder.id]);
      expect(await check(10), [reminder.id]);
      expect(await check(15), isEmpty);
      expect(await check(5, logged: true), isEmpty);
      expect(await check(10, today: nextDate), isEmpty);
    },
  );

  testWidgets(
    "Given refreshed meals, when sync runs, then it replaces refreshed meals and cancels only the opted-out type",
    (tester) async {
      final auth = StreamController<User?>();
      final preferences = StreamController<ReminderPreferences>();
      final alarms = _Alarms();
      final api = _MealsApi();
      var dayLoads = 0;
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
          clientDailyMealsProvider.overrideWith((ref, uid) async {
            dayLoads++;
            return clientMealScheduleFromJson({'plan': null});
          }),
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
      container.listen(weightReminderSyncProvider, (_, _) {});
      Future<MealReminderAccess?> sync() async {
        await tester.pumpAndSettle();
        return container.read(mealReminderSyncProvider.future);
      }

      auth.add(_Client());
      preferences.add(_preferences(enabled: true, minutes: 5));
      expect(await sync(), MealReminderAccess.notifications);
      expect(api.loads, 0);
      expect(alarms.reminders, isEmpty);

      alarms.permission = MealReminderAccess.notificationsBlocked;
      container.invalidate(mealReminderSyncProvider);
      expect(await sync(), MealReminderAccess.notificationsBlocked);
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

      final mealLoads = api.loads;
      preferences.add(
        _preferences(enabled: true, minutes: 30, weightEnabled: true),
      );
      expect(await sync(), MealReminderAccess.ready);
      expect(await container.read(weightReminderSyncProvider.future), isNull);
      expect(alarms.weightSchedule, isNull);

      final period = DateTime.utc(2026, 12, 9, 18, 15);
      final schedule = (
        everyDays: 7,
        firstDueAt: period.add(const Duration(hours: 8)),
      );
      preferences.add(
        _preferences(
          enabled: true,
          minutes: 30,
          weightEnabled: true,
          schedule: schedule,
        ),
      );
      await sync();
      expect(
        await container.read(weightReminderSyncProvider.future),
        MealReminderAccess.ready,
      );
      expect(alarms.weightSchedule, schedule);
      expect(alarms.weightCompletedPeriod, isNull);

      final bothEnabled = _preferences(
        enabled: true,
        minutes: 30,
        weightEnabled: true,
        schedule: schedule,
        completedPeriod: period,
      );
      preferences.add(bothEnabled);
      await sync();
      expect(alarms.weightCompletedPeriod, period);
      expect(api.loads, mealLoads);
      expect(alarms.reminders, hasLength(1));

      expect(dayLoads, 0);
      final dailyMeals = clientDailyMealsProvider('client');
      final dailySubscription = container.listen(dailyMeals, (_, _) {});
      addTearDown(dailySubscription.close);
      await sync();

      api.mealTime = '09:00';
      final weightWrites = alarms.weightWrites;
      container.invalidate(dailyMeals);
      expect(await sync(), MealReminderAccess.ready);
      expect(alarms.reminders.single.id, reminder.id);
      expect(
        alarms.reminders.single.mealAt,
        reminder.mealAt.add(const Duration(hours: 1)),
      );
      expect(alarms.weightWrites, weightWrites);

      api.mealTime = null;
      preferences.add(
        _preferences(
          enabled: true,
          minutes: 30,
          revision: 1,
          weightEnabled: true,
          schedule: schedule,
          completedPeriod: period,
        ),
      );
      expect(await sync(), MealReminderAccess.ready);
      expect(alarms.reminders, isEmpty);
      expect(alarms.weightWrites, weightWrites);
      api.mealTime = '09:00';

      final refreshedMealLoads = api.loads;
      preferences.add(
        _preferences(
          enabled: false,
          minutes: 30,
          weightEnabled: true,
          schedule: schedule,
          completedPeriod: period,
        ),
      );
      expect(await sync(), isNull);
      expect(alarms.reminders, isEmpty);
      expect(alarms.weightSchedule, schedule);
      expect(alarms.weightWrites, weightWrites);
      container.invalidate(dailyMeals);
      expect(await sync(), isNull);
      expect(api.loads, refreshedMealLoads);

      preferences.add(bothEnabled);
      expect(await sync(), MealReminderAccess.ready);
      final restoredReminder = alarms.reminders.single;
      expect(
        restoredReminder.mealAt.difference(restoredReminder.notifyAt),
        const Duration(minutes: 30),
      );
      expect(alarms.weightWrites, weightWrites);

      final mealWrites = alarms.mealWrites;
      preferences.add(
        _preferences(enabled: true, minutes: 30, schedule: schedule),
      );
      await sync();
      expect(await container.read(weightReminderSyncProvider.future), isNull);
      expect(alarms.weightSchedule, isNull);
      expect(alarms.mealWrites, mealWrites);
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
  'plan': {'id': 'plan', 'version': 2, 'days': days},
  'plan_period': {'start': start, 'end': end},
};

Map<String, dynamic> _occurrence(MealReminder reminder) => {
  'id': reminder.id,
  'planId': reminder.planId,
  'planVersion': reminder.planVersion,
  'date': reminder.date,
  'mealKey': reminder.mealKey,
  'mealAt': reminder.mealAt.millisecondsSinceEpoch,
  'notifyAt': reminder.notifyAt.millisecondsSinceEpoch,
};

Iterable<String> _allowed(Map<String, bool> decisions) => [
  for (final entry in decisions.entries)
    if (entry.value) entry.key,
];

ReminderPreferences _preferences({
  required bool enabled,
  required int minutes,
  int revision = 0,
  bool weightEnabled = false,
  WeightReminderSchedule? schedule,
  DateTime? completedPeriod,
}) => (
  mealEnabled: enabled,
  mealMinutesBefore: minutes,
  mealRevision: revision,
  weightEnabled: weightEnabled,
  weightSchedule: schedule,
  weightCompletedPeriod: completedPeriod,
  isSaving: false,
);

class _Client extends Fake implements User {
  @override
  String get uid => 'client';
}

class _MealsApi extends Fake implements AuthorizationRepository {
  int loads = 0;
  String? mealTime = '08:00';

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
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
          {'title': 'Breakfast', 'time': mealTime},
        ],
      },
    ]);
  }
}

class _Alarms extends AndroidMealReminders {
  MealReminderAccess permission = MealReminderAccess.notifications;
  List<MealReminder> reminders = [];
  String? owner;
  WeightReminderSchedule? weightSchedule;
  DateTime? weightCompletedPeriod;
  int mealWrites = 0;
  int weightWrites = 0;

  @override
  Future<MealReminderAccess> access() async => permission;

  @override
  Future<MealReminderAccess> weightAccess() async => MealReminderAccess.ready;

  @override
  Future<void> retainOnly(String? uid) async {
    if (owner != uid) {
      owner = uid;
      reminders = [];
      weightSchedule = null;
      weightCompletedPeriod = null;
    }
  }

  @override
  Future<void> replace(String uid, List<MealReminder> reminders) async {
    if (owner != uid) return;
    mealWrites++;
    this.reminders = reminders;
  }

  @override
  Future<void> replaceWeight(
    String uid,
    WeightReminderSchedule? schedule,
    DateTime? completedPeriod,
  ) async {
    if (owner != uid) return;
    weightWrites++;
    weightSchedule = schedule;
    weightCompletedPeriod = completedPeriod;
  }
}
