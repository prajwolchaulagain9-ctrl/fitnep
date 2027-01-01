import 'package:flutter/foundation.dart';

import '../../client/models/client_meal_record.dart';
import '../../client/models/meal_adherence.dart';

/// The published diet plan version selected for a scheduled date.
@immutable
class DietitianMealPlanSummary {
  const DietitianMealPlanSummary({
    required this.id,
    required this.version,
    required this.title,
    this.status,
  });

  factory DietitianMealPlanSummary.fromJson(Object? json) {
    if (json case {'id': final String id, 'version': final int version}
        when id.isNotEmpty && version > 0) {
      return DietitianMealPlanSummary(
        id: id,
        version: version,
        title: json['title'] is String ? json['title'] as String : '',
        status: json['status'] is String ? json['status'] as String : null,
      );
    }
    throw const FormatException('Invalid meal plan summary.');
  }

  final String id;
  final int version;
  final String title;
  final String? status;
}

/// One previous status/note/photo value from the client's meal edit history.
@immutable
class DietitianMealEditHistoryEntry {
  const DietitianMealEditHistoryEntry({
    required this.previousStatus,
    required this.updatedStatus,
    required this.previousNote,
    required this.updatedNote,
    required this.previousPhotoUrl,
    required this.updatedPhotoUrl,
    required this.editedAt,
  });

  factory DietitianMealEditHistoryEntry.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('Invalid meal edit history entry.');
    }
    final rawUpdated = json['updated_status'];
    final updatedStatus = rawUpdated is String
        ? MealAdherenceStatus.readSaved(rawUpdated)
        : null;
    if (updatedStatus == null) {
      throw const FormatException('Invalid meal edit history status.');
    }
    final rawPrevious = json['previous_status'];
    final previousStatus = rawPrevious is String
        ? MealAdherenceStatus.readSaved(rawPrevious)
        : null;
    final editedAt = _readDateTime(json['edited_at']);
    if (editedAt == null) {
      throw const FormatException('Invalid meal edit history time.');
    }
    return DietitianMealEditHistoryEntry(
      previousStatus: previousStatus,
      updatedStatus: updatedStatus,
      previousNote: _readOptionalText(json['previous_note']),
      updatedNote: _readOptionalText(json['updated_note']),
      previousPhotoUrl: _readOptionalText(json['previous_photo_url']),
      updatedPhotoUrl: _readOptionalText(json['updated_photo_url']),
      editedAt: editedAt,
    );
  }

  final MealAdherenceStatus? previousStatus;
  final MealAdherenceStatus updatedStatus;
  final String? previousNote;
  final String? updatedNote;
  final String? previousPhotoUrl;
  final String? updatedPhotoUrl;
  final DateTime editedAt;

  bool get noteChanged => previousNote != updatedNote;
  bool get photoChanged => previousPhotoUrl != updatedPhotoUrl;
}

/// One planned meal on a dietitian's historical adherence read.
@immutable
class DietitianMealAdherenceItem {
  const DietitianMealAdherenceItem({
    required this.key,
    required this.name,
    required this.scheduledTime,
    required this.planId,
    required this.planVersion,
    required this.trackingState,
    required this.adherenceStatus,
    required this.note,
    required this.photoUrl,
    required this.loggedAt,
    required this.updatedAt,
    required this.history,
  });

  factory DietitianMealAdherenceItem.fromJson(Object? json) {
    if (json
        case {
          'key': final String key,
          'name': final String name,
          'plan_id': final String planId,
          'plan_version': final int planVersion,
          'tracking_state': final String rawTrackingState,
        }
        when key.isNotEmpty &&
            name.isNotEmpty &&
            planId.isNotEmpty &&
            planVersion > 0) {
      final trackingState = MealTrackingState.readSaved(rawTrackingState);
      final rawStatus = json['adherence_status'];
      final adherenceStatus = rawStatus is String
          ? MealAdherenceStatus.readSaved(rawStatus)
          : null;
      if (trackingState == MealTrackingState.logged &&
          adherenceStatus == null) {
        throw const FormatException('A logged meal needs an adherence status.');
      }
      if (trackingState == MealTrackingState.pending &&
          adherenceStatus != null) {
        throw const FormatException(
          'A pending meal cannot have an adherence status.',
        );
      }
      final rawHistory = json['history'];
      return DietitianMealAdherenceItem(
        key: key,
        name: name,
        scheduledTime: _readOptionalText(json['scheduled_time']),
        planId: planId,
        planVersion: planVersion,
        trackingState: trackingState,
        adherenceStatus: adherenceStatus,
        note: _readOptionalText(json['note']),
        photoUrl: _readOptionalText(json['photo_url']),
        loggedAt: _readDateTime(json['logged_at']),
        updatedAt: _readDateTime(json['updated_at']),
        history: [
          if (rawHistory is List)
            for (final entry in rawHistory)
              DietitianMealEditHistoryEntry.fromJson(entry),
        ],
      );
    }
    throw const FormatException('Invalid meal adherence item.');
  }

  final String key;
  final String name;
  final String? scheduledTime;
  final String planId;
  final int planVersion;
  final MealTrackingState trackingState;
  final MealAdherenceStatus? adherenceStatus;
  final String? note;
  final String? photoUrl;
  final DateTime? loggedAt;
  final DateTime? updatedAt;
  final List<DietitianMealEditHistoryEntry> history;

  bool get isPending => trackingState == MealTrackingState.pending;
  bool get isReported => trackingState == MealTrackingState.logged;

  String get statusLabel => switch (adherenceStatus) {
    MealAdherenceStatus.followed => MealAdherenceStatus.followed.label,
    MealAdherenceStatus.partlyFollowed =>
      MealAdherenceStatus.partlyFollowed.label,
    MealAdherenceStatus.replaced => MealAdherenceStatus.replaced.label,
    MealAdherenceStatus.skipped => MealAdherenceStatus.skipped.label,
    null => 'Pending',
  };
}

/// One Nepal calendar day of meal adherence for the dietitian client profile.
///
/// The percentage is recalculated with Flutter's shared [MealAdherenceService]
/// from the same scheduled meals and reported records returned by the backend,
/// so the client and dietitian dashboards apply identical scoring.
@immutable
class DietitianMealAdherenceDay {
  const DietitianMealAdherenceDay({
    required this.scheduledDate,
    required this.today,
    required this.planPeriod,
    required this.dayNumber,
    required this.plan,
    required this.adherence,
    required this.meals,
  });

  factory DietitianMealAdherenceDay.fromJson(
    Map<String, dynamic> json, {
    required String clientId,
    MealAdherenceScoring scoring = defaultMealAdherenceScoring,
  }) {
    final scheduledDate = _readDate(json['scheduled_date']);
    if (scheduledDate == null) {
      throw const FormatException('Invalid scheduled meal date.');
    }
    final today = _readDate(json['today']) ?? scheduledDate;
    final rawPlan = json['plan'];
    final plan = rawPlan == null
        ? null
        : DietitianMealPlanSummary.fromJson(rawPlan);
    final rawMeals = json['meals'];
    if (rawMeals is! List) {
      throw const FormatException('Invalid meal adherence list.');
    }
    final meals = [
      for (final raw in rawMeals) DietitianMealAdherenceItem.fromJson(raw),
    ];
    final rawPeriod = json['plan_period'];
    ({String start, String end})? planPeriod;
    if (rawPeriod is Map) {
      final start = _readDate(rawPeriod['start']);
      final end = _readDate(rawPeriod['end']);
      if (start != null && end != null) {
        planPeriod = (start: start, end: end);
      }
    }
    final rawDay = json['day'];
    final dayNumber = rawDay is int && rawDay > 0 ? rawDay : null;

    final adherence = plan == null
        ? DailyAdherence.empty()
        : MealAdherenceService(scoring: scoring).calculateDay(
            clientId: clientId,
            planId: plan.id,
            planVersion: plan.version,
            localDate: scheduledDate,
            scheduledMealIds: [for (final meal in meals) meal.key],
            records: [
              for (final meal in meals)
                ?_recordFor(meal, clientId, scheduledDate),
            ],
          );
    return DietitianMealAdherenceDay(
      scheduledDate: scheduledDate,
      today: today,
      planPeriod: planPeriod,
      dayNumber: dayNumber,
      plan: plan,
      adherence: adherence,
      meals: List.unmodifiable(meals),
    );
  }

  final String scheduledDate;
  final String today;
  final ({String start, String end})? planPeriod;
  final int? dayNumber;
  final DietitianMealPlanSummary? plan;
  final DailyAdherence adherence;
  final List<DietitianMealAdherenceItem> meals;

  bool get hasScheduledMeals => meals.isNotEmpty;
  bool get isToday => scheduledDate == today;
  int get reportedMeals => adherence.reportedMeals;
  int get pendingMeals => adherence.pendingMeals;

  static ClientMealRecord? _recordFor(
    DietitianMealAdherenceItem meal,
    String clientId,
    String localDate,
  ) {
    if (!meal.isReported || meal.adherenceStatus == null) return null;
    final fallback = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final loggedAt = meal.loggedAt ?? fallback;
    return ClientMealRecord(
      clientId: clientId,
      planId: meal.planId,
      planVersion: meal.planVersion,
      mealId: meal.key,
      mealName: meal.name,
      trackingState: MealTrackingState.logged,
      adherenceStatus: meal.adherenceStatus,
      note: meal.note,
      photoUrl: meal.photoUrl,
      localDate: localDate,
      timezone: nepalTimezone,
      loggedAt: loggedAt,
      updatedAt: meal.updatedAt ?? loggedAt,
    );
  }
}

String? _readDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final parsed = DateTime.tryParse('${value}T00:00:00Z');
  return parsed?.toIso8601String().split('T').first == value ? value : null;
}

DateTime? _readDateTime(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value)?.toUtc();
}

String? _readOptionalText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
