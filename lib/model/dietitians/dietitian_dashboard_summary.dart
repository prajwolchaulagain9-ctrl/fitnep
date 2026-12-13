/// The dietitian Home figures from `GET /dietitian/dashboard-summary`.
///
/// The server sends counts only: no client IDs, names or plan details.
/// `assignedClients` counts current assignments; `plansAwaitingReview`
/// counts assigned clients who share nutrition records and whose latest plan
/// is submitted for staff review.
class DietitianDashboardSummary {
  const DietitianDashboardSummary({
    required this.assignedClients,
    required this.plansAwaitingReview,
  });

  final int assignedClients;
  final int plansAwaitingReview;

  /// Reads the two counts. A missing, non-integer or negative count is
  /// rejected with a [FormatException] rather than shown as a number, so a
  /// broken response never appears as a real (for example zero) figure.
  /// Other fields are ignored.
  factory DietitianDashboardSummary.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('Invalid dashboard summary.');
    }
    int count(String key) {
      final value = json[key];
      if (value is! int || value < 0) {
        throw const FormatException('Invalid dashboard summary count.');
      }
      return value;
    }

    return DietitianDashboardSummary(
      assignedClients: count('assigned_clients'),
      plansAwaitingReview: count('plans_awaiting_review'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DietitianDashboardSummary &&
      other.assignedClients == assignedClients &&
      other.plansAwaitingReview == plansAwaitingReview;

  @override
  int get hashCode => Object.hash(assignedClients, plansAwaitingReview);
}
