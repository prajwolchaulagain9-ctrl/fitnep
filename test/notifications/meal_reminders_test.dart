import 'package:fitnep/client/models/client_meals.dart';
import 'package:fitnep/notifications/data/meal_reminder_delivery.dart';
import 'package:fitnep/notifications/data/reminder_preferences_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Reminders are planned in advance, so each is checked again before it shows:
  // the settings, plan or meal may have changed since.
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

  // A reminder from an old schedule, or for a weight already given in this
  // period, must stay silent.
  test("Given weight reminders, when delivery runs for this schedule and period, then it checks opt-in and completion", () {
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
  });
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
