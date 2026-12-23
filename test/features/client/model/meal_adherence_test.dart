import 'package:fitnep/model/client/client_meal_record.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_adherence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final baseTime = DateTime.utc(2026, 12, 17, 4);

  ClientMealRecord report(
    String mealId,
    MealAdherenceStatus status, {
    String? photoUrl,
    DateTime? updatedAt,
    String clientId = 'client-1',
    String planId = 'plan-1',
    int planVersion = 2,
    String localDate = '2026-12-17',
  }) => ClientMealRecord(
    clientId: clientId,
    planId: planId,
    planVersion: planVersion,
    mealId: mealId,
    mealName: 'Meal $mealId',
    trackingState: MealTrackingState.logged,
    adherenceStatus: status,
    photoUrl: photoUrl,
    localDate: localDate,
    timezone: nepalTimezone,
    loggedAt: baseTime,
    updatedAt: updatedAt ?? baseTime,
  );

  DailyAdherence calculate({
    List<String> scheduled = const ['meal-0', 'meal-1', 'meal-2', 'meal-3'],
    List<ClientMealRecord> records = const [],
    Map<String, ClientMealStatus> legacyStatuses = const {},
    MealAdherenceScoring scoring = defaultMealAdherenceScoring,
  }) => MealAdherenceService(scoring: scoring).calculateDay(
    clientId: 'client-1',
    planId: 'plan-1',
    planVersion: 2,
    localDate: '2026-12-17',
    scheduledMealIds: scheduled,
    records: records,
    legacyStatuses: legacyStatuses,
  );

  test("Given all four adherence statuses, when they are scored, then the agreed initial points are used", () {
    for (final (status, expectedPoints) in const [
      (MealAdherenceStatus.followed, 100),
      (MealAdherenceStatus.partlyFollowed, 50),
      (MealAdherenceStatus.replaced, 50),
      (MealAdherenceStatus.skipped, 0),
    ]) {
      final adherence = calculate(
        scheduled: const ['meal-0'],
        records: [report('meal-0', status)],
      );
      expect(adherence.earnedPoints, expectedPoints, reason: status.label);
      expect(adherence.eligiblePoints, 100, reason: status.label);
      expect(
        adherence.percentage,
        expectedPoints.toDouble(),
        reason: status.label,
      );
      expect(adherence.reportedMeals, 1, reason: status.label);
      expect(adherence.pendingMeals, 0, reason: status.label);
      expect(adherence.isComplete, isTrue, reason: status.label);
    }
  });

  test("Given both dashboards, when adherence is scored, then they use one configurable scoring object", () {
    const scoring = MealAdherenceScoring(
      followed: 90,
      partlyFollowed: 30,
      replaced: 45,
      skipped: 5,
    );
    final adherence = calculate(
      scheduled: const ['meal-0', 'meal-1', 'meal-2', 'meal-3'],
      records: [
        report('meal-0', MealAdherenceStatus.followed),
        report('meal-1', MealAdherenceStatus.partlyFollowed),
        report('meal-2', MealAdherenceStatus.replaced),
        report('meal-3', MealAdherenceStatus.skipped),
      ],
      scoring: scoring,
    );
    expect(adherence.earnedPoints, 170);
    expect(adherence.eligiblePoints, 400);
    expect(adherence.percentage, 42.5);
    expect(adherence.isComplete, isTrue);
  });

  test("Given an in-progress day, when adherence is scored, then only reported meals count and Pending never scores as Skipped", () {
    final oneReported = calculate(
      scheduled: const ['meal-0', 'meal-1', 'meal-2', 'meal-3'],
      records: [report('meal-0', MealAdherenceStatus.followed)],
    );
    expect(oneReported.reportedMeals, 1);
    expect(oneReported.pendingMeals, 3);
    expect(oneReported.earnedPoints, 100);
    expect(oneReported.eligiblePoints, 100);
    expect(oneReported.percentage, 100);
    expect(oneReported.isComplete, isFalse);

    final twoReported = calculate(
      scheduled: const ['meal-0', 'meal-1', 'meal-2', 'meal-3'],
      records: [
        report('meal-0', MealAdherenceStatus.followed),
        report('meal-1', MealAdherenceStatus.partlyFollowed),
      ],
    );
    expect(twoReported.reportedMeals, 2);
    expect(twoReported.pendingMeals, 2);
    expect(twoReported.earnedPoints, 150);
    expect(twoReported.eligiblePoints, 200);
    expect(twoReported.percentage, 75);
    expect(twoReported.isComplete, isFalse);
  });

  test(
    "Given a completed day, when adherence is scored, then all scheduled meals count once each",
    () {
      final adherence = calculate(
        scheduled: const ['meal-0', 'meal-1', 'meal-2', 'meal-3'],
        records: [
          report('meal-0', MealAdherenceStatus.followed),
          report('meal-1', MealAdherenceStatus.partlyFollowed),
          report('meal-2', MealAdherenceStatus.replaced),
          report('meal-3', MealAdherenceStatus.skipped),
        ],
      );
      expect(adherence.scheduledMeals, 4);
      expect(adherence.reportedMeals, 4);
      expect(adherence.pendingMeals, 0);
      expect(adherence.earnedPoints, 200);
      expect(adherence.eligiblePoints, 400);
      expect(adherence.percentage, 50);
      expect(adherence.isComplete, isTrue);
    },
  );

  test("Given a previously reported status, when it changes, then the score recalculates immediately", () {
    final followed = calculate(
      scheduled: const ['meal-0', 'meal-1'],
      records: [
        report('meal-0', MealAdherenceStatus.followed),
        report('meal-1', MealAdherenceStatus.followed),
      ],
    );
    expect(followed.percentage, 100);

    final replaced = calculate(
      scheduled: const ['meal-0', 'meal-1'],
      records: [
        report(
          'meal-0',
          MealAdherenceStatus.replaced,
          updatedAt: baseTime.add(const Duration(minutes: 1)),
        ),
        report('meal-1', MealAdherenceStatus.followed),
      ],
    );
    expect(replaced.percentage, 75);
    expect(replaced.earnedPoints, 150);

    final skipped = calculate(
      scheduled: const ['meal-0', 'meal-1'],
      records: [
        report(
          'meal-0',
          MealAdherenceStatus.skipped,
          updatedAt: baseTime.add(const Duration(minutes: 2)),
        ),
        report('meal-1', MealAdherenceStatus.followed),
      ],
    );
    expect(skipped.percentage, 50);
    expect(skipped.earnedPoints, 100);
  });

  test("Given a day with no scheduled meals, when adherence is scored, then no division by zero occurs", () {
    final adherence = calculate(
      scheduled: const [],
      records: [report('meal-0', MealAdherenceStatus.followed)],
    );
    expect(adherence.scheduledMeals, 0);
    expect(adherence.reportedMeals, 0);
    expect(adherence.pendingMeals, 0);
    expect(adherence.earnedPoints, 0);
    expect(adherence.eligiblePoints, 0);
    expect(adherence.percentage, 0);
    expect(adherence.fraction, 0);
    expect(adherence.isComplete, isFalse);
  });

  test("Given duplicate meal records and scheduled ids, when adherence is scored, then the score is never inflated", () {
    final adherence = calculate(
      scheduled: const ['meal-0', 'meal-0', 'meal-1'],
      records: [
        report('meal-0', MealAdherenceStatus.followed),
        report(
          'meal-0',
          MealAdherenceStatus.replaced,
          updatedAt: baseTime.add(const Duration(minutes: 1)),
        ),
        report('meal-1', MealAdherenceStatus.partlyFollowed),
        report('meal-9', MealAdherenceStatus.followed),
      ],
    );
    expect(adherence.scheduledMeals, 2);
    expect(adherence.reportedMeals, 2);
    expect(adherence.pendingMeals, 0);
    expect(adherence.earnedPoints, 100);
    expect(adherence.eligiblePoints, 200);
    expect(adherence.percentage, 50);
  });

  test("Given meal records, when they are filtered, then they are filtered by client, plan, plan version, and local date", () {
    final adherence = calculate(
      records: [
        report('meal-0', MealAdherenceStatus.followed, clientId: 'other'),
        report('meal-1', MealAdherenceStatus.followed, planId: 'other-plan'),
        report('meal-2', MealAdherenceStatus.followed, planVersion: 3),
        report('meal-3', MealAdherenceStatus.followed, localDate: '2026-12-18'),
      ],
    );
    expect(adherence.reportedMeals, 0);
    expect(adherence.pendingMeals, 4);
    expect(adherence.percentage, 0);

    final matched = calculate(
      records: [
        report('meal-0', MealAdherenceStatus.partlyFollowed),
        report('meal-1', MealAdherenceStatus.followed, localDate: '2026-12-18'),
      ],
    );
    expect(matched.reportedMeals, 1);
    expect(matched.pendingMeals, 3);
    expect(matched.earnedPoints, 50);
    expect(matched.percentage, 50);
  });

  test("Given a meal record with a photo, when adherence is scored, then the photo does not add or remove points", () {
    final withoutPhoto = calculate(
      scheduled: const ['meal-0'],
      records: [report('meal-0', MealAdherenceStatus.followed)],
    );
    final withPhoto = calculate(
      scheduled: const ['meal-0'],
      records: [
        report(
          'meal-0',
          MealAdherenceStatus.followed,
          photoUrl: 'https://example.test/meal.jpg',
        ),
      ],
    );
    expect(withPhoto.toJson(), withoutPhoto.toJson());
  });

  test("Given pending records and photos, when reported meals are counted, then they do not count as reported meals", () {
    final pending = ClientMealRecord(
      clientId: 'client-1',
      planId: 'plan-1',
      planVersion: 2,
      mealId: 'meal-0',
      mealName: 'Breakfast',
      trackingState: MealTrackingState.pending,
      photoUrl: 'https://example.test/meal.jpg',
      localDate: '2026-12-17',
      timezone: nepalTimezone,
      updatedAt: baseTime,
    );
    final adherence = calculate(
      scheduled: const ['meal-0', 'meal-1'],
      records: [pending],
    );
    expect(adherence.reportedMeals, 0);
    expect(adherence.pendingMeals, 2);
    expect(adherence.percentage, 0);
  });

  test(
    "Given legacy statuses and detailed records, when adherence is combined, then legacy statuses fill missing records and detailed records win",
    () {
      final adherence = calculate(
        scheduled: const ['meal-0', 'meal-1'],
        records: [report('meal-0', MealAdherenceStatus.followed)],
        legacyStatuses: const {
          'meal-0': ClientMealStatus.skipped,
          'meal-1': ClientMealStatus.skipped,
        },
      );
      expect(adherence.reportedMeals, 2);
      expect(adherence.pendingMeals, 0);
      expect(adherence.earnedPoints, 100);
      expect(adherence.percentage, 50);
    },
  );

  test("Given confirmed overrides, when calculateForDay runs before a refetch, then it applies the overrides", () {
    const day = (
      planId: 'plan-1',
      version: 2,
      date: '2026-12-17',
      meals: <ClientMeal>[
        (
          key: 'meal-0',
          reminderKey: null,
          name: 'Breakfast',
          time: null,
          foods: [],
        ),
        (
          key: 'meal-1',
          reminderKey: null,
          name: 'Lunch',
          time: null,
          foods: [],
        ),
        (
          key: 'meal-2',
          reminderKey: null,
          name: 'Dinner',
          time: null,
          foods: [],
        ),
      ],
      statuses: <String, ClientMealStatus>{},
      records: <String, ClientMealRecord>{},
    );
    const service = MealAdherenceService();
    final first = service.calculateForDay(
      clientId: 'client-1',
      day: day,
      overrides: [report('meal-0', MealAdherenceStatus.followed)],
    );
    expect(first.percentage, 100);
    expect(first.reportedMeals, 1);
    expect(first.pendingMeals, 2);

    final edited = service.calculateForDay(
      clientId: 'client-1',
      day: day,
      overrides: [report('meal-0', MealAdherenceStatus.replaced)],
    );
    expect(edited.percentage, 50);
    expect(edited.reportedMeals, 1);
    expect(edited.pendingMeals, 2);
  });

  test("Given server summaries, when DailyAdherence is built, then it serializes and validates them", () {
    const summary = DailyAdherence(
      scheduledMeals: 3,
      reportedMeals: 1,
      pendingMeals: 2,
      earnedPoints: 50,
      eligiblePoints: 100,
      percentage: 50,
    );
    expect(DailyAdherence.fromJson(summary.toJson()), summary);
    expect(
      () => DailyAdherence.fromJson({'percentage': 101}),
      throwsFormatException,
    );
  });
}
