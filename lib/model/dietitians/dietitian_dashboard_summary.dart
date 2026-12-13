/// The dietitian Home figures from `GET /dietitian/dashboard-summary`.
///
/// The server sends counts only: no client IDs, names or plan details.
/// `assignedClients` counts current assignments. Of the assigned clients who
/// share nutrition records, each adds to at most one of the others:
/// `plansAwaitingReview` (latest plan submitted for staff review),
/// `plansToPrepare` (no plan or a draft, and ready for a plan: verified
/// package, complete intake, completed consultation) and `plansReturned`
/// (latest plan returned by staff for changes).
class DietitianDashboardSummary {
  const DietitianDashboardSummary({
    required this.assignedClients,
    required this.plansAwaitingReview,
    required this.plansToPrepare,
    required this.plansReturned,
  });

  final int assignedClients;
  final int plansAwaitingReview;
  final int plansToPrepare;
  final int plansReturned;

  /// Reads the four counts. A missing, non-integer or negative count is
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
      plansToPrepare: count('plans_to_prepare'),
      plansReturned: count('plans_returned'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DietitianDashboardSummary &&
      other.assignedClients == assignedClients &&
      other.plansAwaitingReview == plansAwaitingReview &&
      other.plansToPrepare == plansToPrepare &&
      other.plansReturned == plansReturned;

  @override
  int get hashCode => Object.hash(
    assignedClients,
    plansAwaitingReview,
    plansToPrepare,
    plansReturned,
  );
}
