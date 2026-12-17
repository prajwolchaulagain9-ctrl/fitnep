import 'package:flutter/foundation.dart';

import 'client_meal_record.dart';
import 'client_meals.dart';

/// Points awarded for each reported meal status.
///
/// The team can adjust these values in one place without touching the
/// calculation or either dashboard. [maxPointsPerMeal] is the denominator used
/// for each eligible (reported or scheduled) meal.
@immutable
class MealAdherenceScoring {
  const MealAdherenceScoring({
    this.followed = 100,
    this.partlyFollowed = 50,
    this.replaced = 50,
    this.skipped = 0,
    this.maxPointsPerMeal = 100,
  }) : assert(followed >= 0),
       assert(partlyFollowed >= 0),
       assert(replaced >= 0),
       assert(skipped >= 0),
       assert(maxPointsPerMeal > 0),
       assert(followed <= maxPointsPerMeal),
       assert(partlyFollowed <= maxPointsPerMeal),
       assert(replaced <= maxPointsPerMeal),
       assert(skipped <= maxPointsPerMeal);

  final int followed;
  final int partlyFollowed;
  final int replaced;
  final int skipped;
  final int maxPointsPerMeal;

  int pointsFor(MealAdherenceStatus status) => switch (status) {
    MealAdherenceStatus.followed => followed,
    MealAdherenceStatus.partlyFollowed => partlyFollowed,
    MealAdherenceStatus.replaced => replaced,
    MealAdherenceStatus.skipped => skipped,
  };
}

/// Initial scoring agreed for daily meal adherence.
const defaultMealAdherenceScoring = MealAdherenceScoring();

/// Calculated adherence for one client, plan version and Nepal calendar day.
@immutable
class DailyAdherence {
  const DailyAdherence({
    required this.scheduledMeals,
    required this.reportedMeals,
    required this.pendingMeals,
    required this.earnedPoints,
    required this.eligiblePoints,
    required this.percentage,
  }) : assert(scheduledMeals >= 0),
       assert(reportedMeals >= 0),
       assert(pendingMeals >= 0),
       assert(earnedPoints >= 0),
       assert(eligiblePoints >= 0),
       assert(percentage >= 0 && percentage <= 100);

  factory DailyAdherence.empty() => const DailyAdherence(
    scheduledMeals: 0,
    reportedMeals: 0,
    pendingMeals: 0,
    earnedPoints: 0,
    eligiblePoints: 0,
    percentage: 0,
  );

  /// Unique meals planned for the day.
  final int scheduledMeals;

  /// Meals with an explicit report (including an explicit Skipped report).
  final int reportedMeals;

  /// Scheduled meals with no report yet. Pending is never scored as Skipped.
  final int pendingMeals;

  final int earnedPoints;

  /// Points available from reported meals. When every scheduled meal has been
  /// reported this is the same as every scheduled meal (each once).
  final int eligiblePoints;

  /// `earnedPoints / eligiblePoints * 100`, or 0 when there is no denominator.
  final double percentage;

  bool get hasScheduledMeals => scheduledMeals > 0;
  bool get hasReportedMeals => reportedMeals > 0;
  bool get isComplete => hasScheduledMeals && pendingMeals == 0;
  int get roundedPercentage => percentage.round();

  /// Value for a 0..1 progress indicator.
  double get fraction => (percentage / 100).clamp(0.0, 1.0).toDouble();

  @override
  bool operator ==(Object other) =>
      other is DailyAdherence &&
      other.scheduledMeals == scheduledMeals &&
      other.reportedMeals == reportedMeals &&
      other.pendingMeals == pendingMeals &&
      other.earnedPoints == earnedPoints &&
      other.eligiblePoints == eligiblePoints &&
      other.percentage == percentage;

  @override
  int get hashCode => Object.hash(
    scheduledMeals,
    reportedMeals,
    pendingMeals,
    earnedPoints,
    eligiblePoints,
    percentage,
  );

  Map<String, Object> toJson() => {
    'scheduled_meals': scheduledMeals,
    'reported_meals': reportedMeals,
    'pending_meals': pendingMeals,
    'earned_points': earnedPoints,
    'eligible_points': eligiblePoints,
    'percentage': percentage,
    'is_complete': isComplete,
  };

  factory DailyAdherence.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('Invalid daily adherence summary.');
    }
    int count(String key) {
      final value = json[key];
      if (value is! int || value < 0) {
        throw const FormatException('Invalid daily adherence count.');
      }
      return value;
    }

    final percentage = json['percentage'];
    if (percentage is! num || percentage < 0 || percentage > 100) {
      throw const FormatException('Invalid daily adherence percentage.');
    }
    return DailyAdherence(
      scheduledMeals: count('scheduled_meals'),
      reportedMeals: count('reported_meals'),
      pendingMeals: count('pending_meals'),
      earnedPoints: count('earned_points'),
      eligiblePoints: count('eligible_points'),
      percentage: percentage.toDouble(),
    );
  }
}

/// Single source of truth for daily meal adherence scoring in Flutter.
///
/// Both client and dietitian dashboards should use this service so a status is
/// always worth the same points. Photos are deliberately not an input.
@immutable
class MealAdherenceService {
  const MealAdherenceService({this.scoring = defaultMealAdherenceScoring});

  final MealAdherenceScoring scoring;

  /// Calculates one day from the scheduled meal keys and saved meal records.
  ///
  /// Only records matching [clientId], [planId], [planVersion] and [localDate]
  /// are used. Each scheduled meal is counted at most once, duplicate records
  /// for the same meal resolve to the newest record, and Pending meals never
  /// enter the denominator.
  DailyAdherence calculateDay({
    required String clientId,
    required String planId,
    required int planVersion,
    required String localDate,
    required Iterable<String> scheduledMealIds,
    required Iterable<ClientMealRecord> records,
    Map<String, ClientMealStatus> legacyStatuses = const {},
  }) {
    final scheduled = <String>{
      for (final id in scheduledMealIds)
        if (id.trim().isNotEmpty) id,
    };
    final effective = <String, ClientMealRecord>{};

    void addRecord(ClientMealRecord record) {
      if (record.clientId != clientId ||
          record.planId != planId ||
          record.planVersion != planVersion ||
          record.localDate != localDate ||
          !scheduled.contains(record.mealId)) {
        return;
      }
      final existing = effective[record.mealId];
      if (existing == null || !record.updatedAt.isBefore(existing.updatedAt)) {
        effective[record.mealId] = record;
      }
    }

    for (final record in records) {
      addRecord(record);
    }

    final legacyTime = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    for (final entry in legacyStatuses.entries) {
      if (entry.value == ClientMealStatus.pending ||
          effective.containsKey(entry.key) ||
          !scheduled.contains(entry.key)) {
        continue;
      }
      effective[entry.key] = ClientMealRecord(
        clientId: clientId,
        planId: planId,
        planVersion: planVersion,
        mealId: entry.key,
        mealName: entry.key,
        trackingState: MealTrackingState.logged,
        adherenceStatus: entry.value == ClientMealStatus.skipped
            ? MealAdherenceStatus.skipped
            : MealAdherenceStatus.followed,
        localDate: localDate,
        timezone: nepalTimezone,
        loggedAt: legacyTime,
        updatedAt: legacyTime,
      );
    }

    var reported = 0;
    var earnedPoints = 0;
    for (final record in effective.values) {
      final status = record.adherenceStatus;
      if (record.trackingState != MealTrackingState.logged || status == null) {
        continue;
      }
      reported++;
      earnedPoints += scoring.pointsFor(status);
    }

    final eligiblePoints = reported * scoring.maxPointsPerMeal;
    final percentage = eligiblePoints == 0
        ? 0.0
        : (earnedPoints / eligiblePoints * 100).clamp(0.0, 100.0).toDouble();
    return DailyAdherence(
      scheduledMeals: scheduled.length,
      reportedMeals: reported,
      pendingMeals: scheduled.length - reported,
      earnedPoints: earnedPoints,
      eligiblePoints: eligiblePoints,
      percentage: percentage,
    );
  }

  /// Calculates a [ClientMealDay] using its schedule, saved records and legacy
  /// statuses. [overrides] are applied after saved records, so a confirmed save
  /// updates the dashboard immediately before the refreshed schedule arrives.
  DailyAdherence calculateForDay({
    required String clientId,
    required ClientMealDay day,
    Iterable<ClientMealRecord> overrides = const [],
  }) => calculateDay(
    clientId: clientId,
    planId: day.planId,
    planVersion: day.version,
    localDate: day.date,
    scheduledMealIds: [for (final meal in day.meals) meal.key],
    records: [...day.records.values, ...overrides],
    legacyStatuses: day.statuses,
  );
}
