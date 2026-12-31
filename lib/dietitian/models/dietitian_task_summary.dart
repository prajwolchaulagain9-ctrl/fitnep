/// What the dietitian finished in one period. Counts only.
class CompletedTasks {
  const CompletedTasks({
    required this.intakeReviews,
    required this.consultations,
    required this.followUps,
    required this.plansSubmitted,
  });

  /// A missing or invalid count is rejected, never shown as a number.
  factory CompletedTasks.fromJson(Object? json) {
    int count(String key) {
      final value = json is Map ? json[key] : null;
      if (value is! int || value < 0) {
        throw const FormatException('Invalid task summary.');
      }
      return value;
    }

    return CompletedTasks(
      intakeReviews: count('intake_reviews'),
      consultations: count('consultations'),
      followUps: count('follow_ups'),
      plansSubmitted: count('plans_submitted'),
    );
  }

  final int intakeReviews;
  final int consultations;
  final int followUps;
  final int plansSubmitted;

  /// Everything finished. The four kinds are counted from different records, so
  /// nothing is counted twice.
  int get total => intakeReviews + consultations + followUps + plansSubmitted;
}

/// The dietitian's finished work from `GET /dietitian/task-summary`, for the
/// current Nepal day and the Nepal month so far.
class DietitianTaskSummary {
  const DietitianTaskSummary({required this.today, required this.thisMonth});

  factory DietitianTaskSummary.fromJson(Map<String, dynamic> json) =>
      DietitianTaskSummary(
        today: CompletedTasks.fromJson(json['today']),
        thisMonth: CompletedTasks.fromJson(json['this_month']),
      );

  final CompletedTasks today;
  final CompletedTasks thisMonth;
}
